// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// devtools_web.dart
// Builds, packages, and serves the JavaScript and Wasm debugger web apps.
//
// 2026 December 17
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;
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
  final link = Link(p.normalize(destination.path));
  final type = FileSystemEntity.typeSync(link.path, followLinks: false);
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
      'ROHD_LINK': '"${link.path}"',
      'ROHD_TARGET': '"${source.path}"',
    });
    if (result.exitCode != 0) {
      throw FileSystemException(
          '${result.stdout}${result.stderr}', destination.path);
    }
  } else {
    link.createSync(source.path);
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

void syncEditorPackageConfiguration(
    Directory generatedProject, Directory sourceProject) {
  final generated = File.fromUri(
      generatedProject.uri.resolve('.dart_tool/package_config.json'));
  final configuration =
      jsonDecode(generated.readAsStringSync()) as Map<String, dynamic>;
  for (final package in configuration['packages'] as List<dynamic>) {
    final entry = package as Map<String, dynamic>;
    entry['rootUri'] = entry['name'] == 'rohd_devtools_extension'
        ? sourceProject.uri.toString()
        : generated.uri.resolve(entry['rootUri'] as String).toString();
  }
  final destination =
      File.fromUri(sourceProject.uri.resolve('.dart_tool/package_config.json'));
  destination.parent.createSync(recursive: true);
  destination.writeAsStringSync(
      '${const JsonEncoder.withIndent('  ').convert(configuration)}\n');
}

Future<void> runTool(String executable, List<String> arguments) async {
  stdout.writeln('$executable ${arguments.join(' ')}');
  final process = await Process.start(executable, arguments,
      workingDirectory: project.path, mode: ProcessStartMode.inheritStdio);
  final status = await process.exitCode;
  if (status != 0) {
    throw ProcessException(
        executable, arguments, 'Build command failed', status);
  }
}

String findFlutter({String? executable, String? searchPath}) {
  final command = executable ??
      Platform.environment['ROHD_FLUTTER_BIN'] ??
      (Platform.isWindows ? 'flutter.bat' : 'flutter');
  final suffixes = Platform.isWindows &&
          !RegExp(r'\.(bat|cmd|exe)$', caseSensitive: false).hasMatch(command)
      ? ['.bat', '.cmd', '.exe']
      : [''];
  for (final directory in [
    '',
    ...(searchPath ?? Platform.environment['PATH'] ?? '')
        .split(Platform.isWindows ? ';' : ':'),
  ]) {
    for (final suffix in suffixes) {
      final candidate = directory.isEmpty
          ? File('$command$suffix')
          : File.fromUri(
              Directory(directory).absolute.uri.resolve('$command$suffix'));
      if (candidate.existsSync()) {
        return candidate.resolveSymbolicLinksSync();
      }
    }
  }
  throw ProcessException(
      command,
      const [],
      'Flutter executable not found. '
      'Set ROHD_FLUTTER_BIN to a Flutter >=3.44 executable.');
}

List<String> webBuildArguments({
  required Directory output,
  bool wasm = false,
  bool embedded = false,
  String baseHref = '/',
  List<String> extra = const [],
}) {
  if (!baseHref.startsWith('/') ||
      !baseHref.endsWith('/') ||
      baseHref.contains('..') ||
      Uri.parse(baseHref).hasQuery ||
      Uri.parse(baseHref).hasFragment) {
    throw const FormatException(
        'Base href must be an absolute path ending in /.');
  }
  return [
    'build',
    'web',
    '--release',
    '--no-pub',
    '--pwa-strategy=none',
    '--target=lib/${embedded ? 'main' : 'main_standalone'}.dart',
    if (embedded) '--no-tree-shake-icons',
    if (wasm) '--wasm',
    '--base-href=$baseHref',
    '--output=${output.path}',
    ...extra,
  ];
}

void verifyWebBuild(Directory output, {bool wasm = false, String? baseHref}) {
  for (final name in [
    'index.html',
    'flutter_bootstrap.js',
    'flutter.js',
    'main.dart.js',
    if (wasm) 'main.dart.wasm',
    'assets/AssetManifest.bin',
    'assets/packages/rohd_schematic_viewer/assets/js/elk.bundled.js',
    'assets/packages/rohd_schematic_viewer/assets/licenses/elkjs_LICENSES.txt',
    'assets/packages/rohd_schematic_viewer/js_bridge/elk_layout_only.js',
    'canvaskit/canvaskit.js',
    'canvaskit/canvaskit.wasm',
    'dart_wellen/wellen_bridge.js',
    'dart_wellen/wellen_bridge_bg.wasm',
  ]) {
    final artifact = File.fromUri(output.uri.resolve(name));
    if (!artifact.existsSync()) {
      throw FileSystemException('Missing web build artifact', artifact.path);
    }
  }
  final runtime =
      File.fromUri(output.uri.resolve('dart_wellen/wellen_bridge_bg.wasm'))
          .openSync();
  try {
    final magic = runtime.readSync(4);
    if (magic.length != 4 ||
        magic[0] != 0 ||
        magic[1] != 97 ||
        magic[2] != 115 ||
        magic[3] != 109) {
      throw FileSystemException(
          'Invalid Wellen WebAssembly runtime', output.path);
    }
  } finally {
    runtime.closeSync();
  }
  final bootstrap = File.fromUri(output.uri.resolve('flutter_bootstrap.js'));
  if (bootstrap.readAsStringSync().contains('serviceWorkerSettings: {')) {
    throw FileSystemException(
        'Web build unexpectedly registers a service worker', bootstrap.path);
  }
  if (baseHref != null &&
      !File.fromUri(output.uri.resolve('index.html'))
          .readAsStringSync()
          .contains('<base href="$baseHref">')) {
    throw FileSystemException(
        'Generated index does not use base href $baseHref', output.path);
  }
}

void verifyElkDistribution(Directory output) {
  final file = File.fromUri(output.uri.resolve(
    'assets/packages/rohd_schematic_viewer/assets/js/elk.bundled.js',
  ));
  final digest = sha256.convert(file.readAsBytesSync()).toString();
  if (digest !=
      'cd56bf0ddb7ad2587583461d523fdd974dc56b59efd20cdfee954e1112ff1a49') {
    throw FileSystemException('Staged ELK hash mismatch: $digest', file.path);
  }
}

String deploymentBaseHref(Map<String, String> environment) {
  final repository = environment['GITHUB_REPOSITORY'];
  if (repository == null || repository.isEmpty) {
    return '/rohd_devtools_extension/';
  }
  final parts = repository.split('/');
  return parts.last == '${parts.first}.github.io' ? '/' : '/${parts.last}/';
}

void installDevToolsPackage(
  Directory output,
  Directory destination, {
  bool wasm = false,
}) {
  verifyWebBuild(output, wasm: wasm);
  final index =
      File.fromUri(output.uri.resolve('index.html')).readAsStringSync();
  if (!index.contains('<head>')) {
    throw const FormatException('Expected <head> in the extension index.html.');
  }
  final build = Directory.fromUri(destination.uri.resolve('build/'));
  if (build.existsSync()) {
    build.deleteSync(recursive: true);
  }
  copyDirectory(output, build);
  for (final name in ['manifest.json', 'flutter_service_worker.js']) {
    final file = File.fromUri(build.uri.resolve(name));
    if (file.existsSync()) {
      file.deleteSync();
    }
  }
  final config = File.fromUri(destination.uri.resolve('config.yaml'));
  if (!config.existsSync()) {
    config.writeAsStringSync('name: rohd_live_debugger\n'
        'issueTracker: https://github.com/intel/rohd/issues\n'
        'version: 0.1.2\n'
        "materialIconCodePoint: '0xe1c5'\n"
        'requiresConnection: false\n');
  }
  File.fromUri(build.uri.resolve('index.html'))
      .writeAsStringSync(index.replaceFirst(
    '<head>',
    '<head><script>if(window.parent===window){window.location.replace('
        '"https://intel.github.io/rohd/rohd-live-debugger/")}</script>',
  ));
  stdout.writeln('DevTools extension installed at ${destination.path}');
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
      '[prepare|build-js|build-wasm|js|wasm|serve-js|serve-wasm|'
      'web-debug|web-profile|deploy-web|devtools-package|'
      'devtools-package-check|clean-web] '
      '[--wasm] [--base-href=/] [--output=directory] [--target=package]';
  if (arguments.skip(1).any((argument) => !argument.startsWith('--'))) {
    stderr.writeln(usage);
    exitCode = 2;
    return;
  }
  final mode = arguments.isEmpty ? 'js' : arguments.first;
  var baseHref =
      mode == 'deploy-web' ? deploymentBaseHref(Platform.environment) : '/';
  String? outputPath;
  String? target;
  var expectAbsent = false;
  var explicitWasm = false;
  final extra = <String>[];
  for (final argument in arguments.skip(1)) {
    if (argument.startsWith('--base-href=')) {
      baseHref = argument.substring('--base-href='.length);
    } else if (argument.startsWith('--output=')) {
      outputPath = argument.substring('--output='.length);
    } else if (argument.startsWith('--target=')) {
      target = argument.substring('--target='.length);
    } else if (argument == '--wasm') {
      explicitWasm = true;
    } else if (argument == '--expect-absent') {
      expectAbsent = true;
    } else if (argument == '--pwa-strategy=none' || argument == '--release') {
      continue;
    } else if (argument.startsWith('--dart-define=') ||
        argument == '--no-tree-shake-icons' ||
        argument == '--no-wasm-dry-run') {
      extra.add(argument);
    } else {
      stderr.writeln('Unknown option: $argument\n$usage');
      exitCode = 2;
      return;
    }
  }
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
    'serve-wasm',
    'web-debug',
    'web-profile',
    'devtools-package',
    'devtools-package-check',
    'clean-web',
    'deploy-web',
  ].contains(mode)) {
    stderr.writeln(usage);
    exitCode = 2;
    return;
  }
  final embedded = mode == 'devtools-package';
  final wasmSetting = Platform.environment['DEVTOOLS_EXTENSION_WASM'] ?? '0';
  if (embedded && wasmSetting != '0' && wasmSetting != '1') {
    stderr.writeln('DEVTOOLS_EXTENSION_WASM must be 0 or 1.');
    exitCode = 2;
    return;
  }
  final wasm =
      mode.contains('wasm') || explicitWasm || (embedded && wasmSetting == '1');
  final output = outputPath == null
      ? (mode == 'deploy-web'
          ? Directory.fromUri(application.uri.resolve('build/web/'))
          : Directory.fromUri(staging.uri
              .resolve(embedded ? 'embedded/' : (wasm ? 'wasm/' : 'js/'))))
      : Directory(outputPath).absolute;
  if (mode == 'clean-web') {
    for (final directory in [
      Directory.fromUri(application.uri.resolve('build/web/')),
      Directory.fromUri(application.uri.resolve('build/flutter_assets/')),
      Directory.fromUri(application.uri.resolve('build/extension/')),
      Directory.fromUri(application.uri.resolve('web/assets/js/')),
      for (final name in ['js', 'wasm', 'embedded'])
        Directory.fromUri(staging.uri.resolve('$name/')),
    ]) {
      if (directory.existsSync()) {
        directory.deleteSync(recursive: true);
      }
    }
    final stale =
        File.fromUri(application.uri.resolve('web/schematic_layout_bridge.js'));
    if (stale.existsSync()) {
      stale.deleteSync();
    }
    return;
  }
  final port = int.tryParse(
      Platform.environment['ROHD_WEB_PORT'] ?? (wasm ? '9100' : '9099'));
  if (port == null || port < 0 || port > 65535) {
    stderr.writeln('ROHD_WEB_PORT must be an integer from 0 to 65535.');
    exitCode = 2;
    return;
  }
  try {
    if (!mode.startsWith('serve-')) {
      final flutter = findFlutter();
      generateProjects();
      await runTool(flutter, ['pub', 'get']);
      syncEditorPackageConfiguration(project, application);
      if (mode == 'devtools-package-check') {
        final dart = File.fromUri(File(flutter).parent.uri.resolve(
            'cache/dart-sdk/bin/${Platform.isWindows ? 'dart.exe' : 'dart'}'));
        final configuration =
            File.fromUri(project.uri.resolve('.dart_tool/package_config.json'));
        await runTool(dart.path, [
          '--packages=${configuration.path}',
          File.fromUri(
                  application.uri.resolve('tool/test_devtools_install.dart'))
              .path,
          if (expectAbsent) '--expect-absent',
          target ??
              Directory.fromUri(
                      repository.uri.resolve('packages/rohd_live_debugger/'))
                  .path,
        ]);
        return;
      }
      stageRuntime();
      if (mode == 'prepare') {
        return;
      }
      if (mode == 'web-debug' || mode == 'web-profile') {
        await runTool(flutter, [
          'run',
          '--no-pub',
          '-d',
          'web-server',
          '--web-hostname=127.0.0.1',
          '--web-port=$port',
          if (mode == 'web-profile') '--profile',
          '--target=lib/main_standalone.dart',
        ]);
        return;
      }
      await runTool(
          flutter,
          webBuildArguments(
            output: output,
            wasm: wasm,
            embedded: embedded,
            baseHref: baseHref,
            extra: extra,
          ));
      verifyWebBuild(output, wasm: wasm, baseHref: baseHref);
      verifyElkDistribution(output);
      final serviceWorker =
          File.fromUri(output.uri.resolve('flutter_service_worker.js'));
      if (serviceWorker.existsSync()) {
        serviceWorker.deleteSync();
      }
      File.fromUri(output.uri.resolve('.nojekyll')).createSync();
      if (embedded) {
        installDevToolsPackage(
            output,
            Directory.fromUri(repository.uri.resolve(
              'packages/rohd_live_debugger/extension/devtools/',
            )),
            wasm: wasm);
        return;
      }
    }
    if (!mode.startsWith('build-') && mode != 'deploy-web') {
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
  } on FormatException catch (error) {
    stderr.writeln(error.message);
    exitCode = 2;
  }
}
