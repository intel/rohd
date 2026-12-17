// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// devtools_web.dart
// Builds and serves the standalone JavaScript and Wasm debugger web apps.
//
// 2026 December 17
// Author: Desmond A. Kirkpatrick and Copilot

import 'dart:convert';
import 'dart:io';

import 'package:yaml/yaml.dart';

final repository = File.fromUri(Platform.script).parent.parent.parent.absolute;
final application =
    Directory.fromUri(repository.uri.resolve('rohd_devtools_extension/'));
final staging =
    Directory.fromUri(repository.uri.resolve('build/devtools_web/'));
final project = Directory.fromUri(staging.uri.resolve('app/'));

Map<String, dynamic> readManifest(Directory directory) =>
    jsonDecode(jsonEncode(loadYaml(
      File.fromUri(directory.uri.resolve('pubspec.yaml')).readAsStringSync(),
    ))) as Map<String, dynamic>;

void linkDirectory(Directory source, Directory destination) {
  if (!source.existsSync()) {
    return;
  }
  final type = FileSystemEntity.typeSync(destination.path, followLinks: false);
  if (type != FileSystemEntityType.notFound) {
    final sourcePath = source.resolveSymbolicLinksSync();
    final destinationPath = destination.resolveSymbolicLinksSync();
    if (Platform.isWindows
        ? sourcePath.toLowerCase() == destinationPath.toLowerCase()
        : sourcePath == destinationPath) {
      return;
    }
    throw FileSystemException(
        'Refusing to replace an existing path', destination.path);
  }
  if (Platform.isWindows) {
    final result = Process.runSync('cmd.exe', [
      '/d',
      '/v:off',
      '/c',
      'mklink',
      '/J',
      '%ROHD_LINK%',
      '%ROHD_TARGET%',
    ], environment: {
      'ROHD_LINK': '"${destination.path}"',
      'ROHD_TARGET': '"${source.path}"',
    });
    if (result.exitCode != 0) {
      throw FileSystemException(
          '${result.stdout}${result.stderr}', destination.path);
    }
  } else {
    Link(destination.path).createSync(source.path);
  }
}

void copyDirectory(Directory source, Directory destination) {
  destination.createSync(recursive: true);
  for (final entity in source.listSync()) {
    final name = entity.uri.pathSegments.where((part) => part.isNotEmpty).last;
    final target = destination.uri.resolve(name);
    if (entity is Directory) {
      copyDirectory(entity, Directory.fromUri(target));
    } else if (entity is File) {
      entity.copySync(target.toFilePath());
    }
  }
}

void rebaseDependencies(Map<String, dynamic> manifest, Directory source) {
  for (final key in [
    'dependencies',
    'dev_dependencies',
    'dependency_overrides'
  ]) {
    final dependencies = manifest[key] as Map<String, dynamic>?;
    if (dependencies == null) {
      continue;
    }
    for (final dependency in dependencies.values) {
      if (dependency is Map<String, dynamic> && dependency['path'] is String) {
        dependency['path'] = source.uri
            .resolveUri(
              Uri.directory(dependency['path'] as String),
            )
            .toFilePath();
      }
    }
  }
}

void generateProjects() {
  final marker = File.fromUri(staging.uri.resolve('.rohd_generated'));
  if (staging.existsSync() &&
      !marker.existsSync() &&
      staging.listSync().isNotEmpty) {
    final generated = File.fromUri(project.uri.resolve('pubspec.yaml'));
    if (!generated.existsSync() ||
        !generated.readAsStringSync().trimLeft().startsWith('{')) {
      throw FileSystemException(
          'Refusing to overwrite a non-generated project', staging.path);
    }
  }
  staging.createSync(recursive: true);
  marker.createSync();
  final sources = <String, Directory>{
    'rohd': repository,
    for (final name in [
      'rohd_hierarchy',
      'rohd_waveform',
      'rohd_devtools_widgets',
      'rohd_source_navigator',
    ])
      name: Directory.fromUri(repository.uri.resolve('packages/$name/')),
  };
  final localPaths = <String, dynamic>{
    for (final name in sources.keys)
      name: {
        'path': Directory.fromUri(staging.uri.resolve('packages/$name/')).path
      },
  };
  for (final entry in {...sources, 'app': application}.entries) {
    final destination = (entry.key == 'app'
        ? project
        : Directory.fromUri(staging.uri.resolve('packages/${entry.key}/')))
      ..createSync(recursive: true);
    final manifest = readManifest(entry.value)
      ..remove('resolution')
      ..remove('workspace');
    rebaseDependencies(manifest, entry.value);
    final overrideFile =
        File.fromUri(entry.value.uri.resolve('pubspec_overrides.yaml'));
    if (overrideFile.existsSync()) {
      final overrides =
          jsonDecode(jsonEncode(loadYaml(overrideFile.readAsStringSync())))
              as Map<String, dynamic>;
      rebaseDependencies(overrides, entry.value);
      if (overrides.containsKey('dependency_overrides')) {
        manifest['dependency_overrides'] = overrides['dependency_overrides'];
      }
    }
    if (entry.key == 'app') {
      manifest['dependency_overrides'] = {
        ...?manifest['dependency_overrides'] as Map<String, dynamic>?,
        ...localPaths,
      };
    }
    File.fromUri(destination.uri.resolve('pubspec.yaml')).writeAsStringSync(
      '${const JsonEncoder.withIndent('  ').convert(manifest)}\n',
    );
    for (final name in ['lib', 'shared', 'test', 'assets']) {
      if (entry.key == 'app' && name == 'assets') {
        continue;
      }
      linkDirectory(Directory.fromUri(entry.value.uri.resolve('$name/')),
          Directory.fromUri(destination.uri.resolve('$name/')));
    }
  }
  copyDirectory(Directory.fromUri(application.uri.resolve('assets/')),
      Directory.fromUri(project.uri.resolve('assets/')));
  copyDirectory(Directory.fromUri(application.uri.resolve('web/')),
      Directory.fromUri(project.uri.resolve('web/')));
}

Future<void> runFlutter(String flutter, List<String> arguments) async {
  stdout.writeln('flutter ${arguments.join(' ')}');
  final process = await Process.start(flutter, arguments,
      workingDirectory: project.path, mode: ProcessStartMode.inheritStdio);
  final status = await process.exitCode;
  if (status != 0) {
    throw ProcessException(flutter, arguments, 'Flutter failed', status);
  }
}

void stageRuntime() {
  final config =
      File.fromUri(project.uri.resolve('.dart_tool/package_config.json'));
  final decoded = jsonDecode(config.readAsStringSync()) as Map<String, dynamic>;
  final packages = {
    for (final package
        in (decoded['packages'] as List<dynamic>).cast<Map<String, dynamic>>())
      package['name'] as String:
          Directory.fromUri(config.uri.resolve(package['rootUri'] as String)),
  };
  final wellen = packages['dart_wellen']!;
  final bindings =
      File.fromUri(wellen.uri.resolve('lib/src/rust/frb_generated.web.dart'));
  if (!bindings.existsSync()) {
    throw FileSystemException(
        'Selected dart_wellen is missing prebuilt Dart bindings',
        bindings.path);
  }
  final schematic = packages['rohd_schematic_viewer']!;
  final files = <String, File>{
    for (final name in [
      'wellen_bridge.js',
      'wellen_bridge_bg.wasm',
      'LICENSE',
      'wellen_bridge_LICENSES.txt'
    ])
      'web/dart_wellen/$name':
          File.fromUri(wellen.uri.resolve('web/pkg/$name')),
    'assets/third_party/elkjs/elk.bundled.js':
        File.fromUri(schematic.uri.resolve('assets/js/elk.bundled.js')),
    'assets/third_party/elkjs/LICENSES/elkjs_LICENSES.txt': File.fromUri(
        schematic.uri.resolve('assets/licenses/elkjs_LICENSES.txt')),
    'assets/layout_bridge/elk_layout_only.js':
        File.fromUri(schematic.uri.resolve('js_bridge/elk_layout_only.js')),
  };
  for (final entry in files.entries) {
    if (!entry.value.existsSync()) {
      throw FileSystemException(
          'Missing prebuilt browser asset', entry.value.path);
    }
    final destination = File.fromUri(project.uri.resolve(entry.key));
    destination.parent.createSync(recursive: true);
    entry.value.copySync(destination.path);
  }
}

Future<void> serve(Directory output, int port) async {
  HttpServer server;
  try {
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, port);
  } on SocketException catch (error) {
    if (error.osError?.errorCode != 10048 && error.osError?.errorCode != 98) {
      rethrow;
    }
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  }
  stdout.writeln('ROHD Live Debugger: http://127.0.0.1:${server.port}');
  await for (final request in server) {
    try {
      request.response.headers
        ..set('Cross-Origin-Opener-Policy', 'same-origin')
        ..set('Cross-Origin-Embedder-Policy', 'credentialless');
      final segments = request.uri.pathSegments;
      if (segments.any((segment) =>
          segment == '..' || segment.contains(r'\') || segment.contains('/'))) {
        request.response.statusCode = HttpStatus.forbidden;
      } else {
        final path = segments.isEmpty || segments.last.isEmpty
            ? [...segments.where((part) => part.isNotEmpty), 'index.html']
            : segments;
        final file =
            File.fromUri(output.uri.resolveUri(Uri(pathSegments: path)));
        if (file.existsSync()) {
          final extension = file.path.split('.').last;
          const types = {
            'html': 'text/html',
            'js': 'application/javascript',
            'mjs': 'application/javascript',
            'wasm': 'application/wasm',
            'json': 'application/json',
            'css': 'text/css',
            'png': 'image/png',
            'svg': 'image/svg+xml',
            'otf': 'font/otf',
            'ttf': 'font/ttf',
            'woff2': 'font/woff2',
          };
          request.response.headers.set(
              'Content-Type', types[extension] ?? 'application/octet-stream');
          await request.response.addStream(file.openRead());
        } else {
          request.response.statusCode = HttpStatus.notFound;
        }
      }
    } on Exception catch (error) {
      stderr.writeln(error);
    } finally {
      await request.response.close();
    }
  }
}

Future<void> main(List<String> arguments) async {
  const usage = 'Usage: dart rohd_devtools_extension/tool/devtools_web.dart '
      '[prepare|build-js|build-wasm|js|wasm|serve-js|serve-wasm]';
  if (arguments.length > 1) {
    stderr.writeln(usage);
    exitCode = 2;
    return;
  }
  final mode = arguments.isEmpty ? 'js' : arguments.single;
  if (mode == '--help' || mode == '-h') {
    stdout.writeln(
        '$usage\nSet ROHD_FLUTTER_BIN to a Flutter >=3.44 executable.\n'
        'Set ROHD_WEB_PORT to override port 9099 (JavaScript) or 9100 (Wasm).');
    return;
  }
  if (![
    'prepare',
    'build-js',
    'build-wasm',
    'js',
    'wasm',
    'serve-js',
    'serve-wasm'
  ].contains(mode)) {
    stderr.writeln(usage);
    exitCode = 2;
    return;
  }
  final wasm = mode.contains('wasm');
  final output = Directory.fromUri(staging.uri.resolve(wasm ? 'wasm/' : 'js/'));
  final port = int.tryParse(
      Platform.environment['ROHD_WEB_PORT'] ?? (wasm ? '9100' : '9099'));
  if (port == null || port < 0 || port > 65535) {
    stderr.writeln('ROHD_WEB_PORT must be an integer from 0 to 65535.');
    exitCode = 2;
    return;
  }
  try {
    if (!mode.startsWith('serve-')) {
      final flutter = Platform.environment['ROHD_FLUTTER_BIN'] ??
          (Platform.isWindows ? 'flutter.bat' : 'flutter');
      generateProjects();
      await runFlutter(flutter, ['pub', 'get']);
      stageRuntime();
      if (mode == 'prepare') {
        return;
      }
      await runFlutter(flutter, [
        'build',
        'web',
        '--release',
        '--no-pub',
        '--target=lib/main_standalone.dart',
        if (wasm) '--wasm',
        '--output=${output.path}',
      ]);
    }
    if (!mode.startsWith('build-')) {
      if (!File.fromUri(output.uri.resolve('index.html')).existsSync()) {
        throw FileSystemException(
            'Build this web target before serving it', output.path);
      }
      await serve(output, port);
    }
  } on ProcessException catch (error) {
    stderr.writeln(error);
    exitCode = error.errorCode > 0 ? error.errorCode : 1;
  } on FileSystemException catch (error) {
    stderr.writeln(error);
    exitCode = 1;
  }
}
