// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// devtools_web_tool_test.dart
// Tests local source linking, asset staging, and web build runner arguments.
//
// 2026 December 17
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

@TestOn('vm')
library;

import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import '../rohd_devtools_extension/tool/devtools_web.dart' as web;

void main() {
  late Directory temporary;

  Directory createWebBuild() {
    final output = Directory.fromUri(temporary.uri.resolve('web output/'));
    for (final name in [
      'index.html',
      'flutter_bootstrap.js',
      'flutter.js',
      'main.dart.js',
      'assets/AssetManifest.bin',
      'assets/packages/rohd_schematic_viewer/assets/js/elk.bundled.js',
      'assets/packages/rohd_schematic_viewer/assets/licenses/elkjs_LICENSES.txt',
      'assets/packages/rohd_schematic_viewer/js_bridge/elk_layout_only.js',
      'canvaskit/canvaskit.js',
      'canvaskit/canvaskit.wasm',
      'dart_wellen/wellen_bridge.js',
    ]) {
      final file = File.fromUri(output.uri.resolve(name));
      file.parent.createSync(recursive: true);
      file.writeAsStringSync(name == 'index.html'
          ? '<html><head><script src="original.js"></script></head></html>'
          : 'fixture');
    }
    File.fromUri(output.uri.resolve('dart_wellen/wellen_bridge_bg.wasm'))
        .writeAsBytesSync([0, 97, 115, 109]);
    return output;
  }

  setUp(() {
    temporary = Directory.systemTemp.createTempSync('rohd-web-test-');
  });

  tearDown(() {
    temporary.deleteSync(recursive: true);
  });

  test('Windows Flutter lookup avoids the extensionless Unix launcher', () {
    File.fromUri(temporary.uri.resolve('flutter'))
        .writeAsStringSync('#!/bin/sh');
    final batch = File.fromUri(temporary.uri.resolve('flutter.bat'))
      ..writeAsStringSync('@echo off');

    expect(web.findFlutter(executable: 'flutter', searchPath: temporary.path),
        batch.resolveSymbolicLinksSync());
    expect(
        web.findFlutter(
            executable: File.fromUri(temporary.uri.resolve('flutter')).path,
            searchPath: temporary.path),
        batch.resolveSymbolicLinksSync());
    expect(web.findFlutter(executable: batch.path, searchPath: temporary.path),
        batch.resolveSymbolicLinksSync());

    batch.deleteSync();
    expect(
        () =>
            web.findFlutter(executable: 'flutter', searchPath: temporary.path),
        throwsA(isA<ProcessException>()));
  }, skip: !Platform.isWindows);

  test('Unix Flutter lookup retains the extensionless launcher', () {
    final launcher = File.fromUri(temporary.uri.resolve('flutter'))
      ..writeAsStringSync('#!/bin/sh');
    expect(web.findFlutter(executable: 'flutter', searchPath: temporary.path),
        launcher.resolveSymbolicLinksSync());
  }, skip: Platform.isWindows);

  test('rebases path dependencies and preserves hosted constraints', () {
    final manifest = <String, dynamic>{
      'dependencies': <String, dynamic>{
        'local': <String, dynamic>{'path': '../local package'},
        'hosted': '^1.0.0',
      },
      'dependency_overrides': <String, dynamic>{
        'other': <String, dynamic>{'path': 'other'},
      },
    };

    web.rebaseDependencies(manifest, temporary);

    final dependencies = manifest['dependencies'] as Map<String, dynamic>;
    final local = dependencies['local'] as Map<String, dynamic>;
    final overrides = manifest['dependency_overrides'] as Map<String, dynamic>;
    final other = overrides['other'] as Map<String, dynamic>;
    expect(local['path'],
        temporary.uri.resolve('../local%20package/').toFilePath());
    expect(dependencies['hosted'], '^1.0.0');
    expect(other['path'], temporary.uri.resolve('other/').toFilePath());
  });

  test('editor configuration refreshes packages and rebases relative URIs', () {
    final generated =
        Directory.fromUri(temporary.uri.resolve('generated app/'));
    final source = Directory.fromUri(temporary.uri.resolve('source app/'));
    final configuration =
        File.fromUri(generated.uri.resolve('.dart_tool/package_config.json'));
    configuration.parent.createSync(recursive: true);
    final original = jsonEncode({
      'configVersion': 2,
      'packages': [
        {
          'name': 'rohd_devtools_extension',
          'rootUri': '../',
          'packageUri': 'lib/',
        },
        {
          'name': 'archive',
          'rootUri': '../../cache/archive/',
          'packageUri': 'lib/',
        },
        {'name': 'absolute', 'rootUri': temporary.uri.toString()},
      ],
    });
    configuration.writeAsStringSync(original);

    web.syncEditorPackageConfiguration(generated, source);
    web.syncEditorPackageConfiguration(generated, source);

    final editor = jsonDecode(
        File.fromUri(source.uri.resolve('.dart_tool/package_config.json'))
            .readAsStringSync()) as Map<String, dynamic>;
    final packages =
        (editor['packages'] as List<dynamic>).cast<Map<String, dynamic>>();
    expect(editor['configVersion'], 2);
    expect(packages[0]['rootUri'], source.uri.toString());
    expect(packages[1]['rootUri'],
        configuration.uri.resolve('../../cache/archive/').toString());
    expect(packages[1]['packageUri'], 'lib/');
    expect(packages[2]['rootUri'], temporary.uri.toString());
    expect(configuration.readAsStringSync(), original);
  });

  test('directory links are repeatable and expose live source changes', () {
    final source =
        Directory.fromUri(temporary.uri.resolve('source with spaces/'))
          ..createSync();
    final destination =
        Directory.fromUri(temporary.uri.resolve('linked source/'));
    final sourceFile = File.fromUri(source.uri.resolve('value.txt'))
      ..writeAsStringSync('before');

    web.linkDirectory(source, destination);
    web.linkDirectory(source, destination);
    sourceFile.writeAsStringSync('after');

    expect(
        File.fromUri(destination.uri.resolve('value.txt')).readAsStringSync(),
        'after');
    Link(p.normalize(destination.path)).deleteSync();
    expect(sourceFile.existsSync(), isTrue);
  });

  test('directory links do not replace unrelated directories', () {
    final source = Directory.fromUri(temporary.uri.resolve('source/'))
      ..createSync();
    final destination = Directory.fromUri(temporary.uri.resolve('existing/'))
      ..createSync();

    expect(() => web.linkDirectory(source, destination),
        throwsA(isA<FileSystemException>()));
    expect(destination.existsSync(), isTrue);
  });

  test('copies nested browser assets including binary data', () {
    final source = Directory.fromUri(temporary.uri.resolve('source/'));
    final asset = File.fromUri(source.uri.resolve('nested/runtime.wasm'));
    asset.parent.createSync(recursive: true);
    asset.writeAsBytesSync([0, 97, 115, 109]);
    final destination =
        Directory.fromUri(temporary.uri.resolve('destination/'));

    web.copyDirectory(source, destination);

    expect(
        File.fromUri(destination.uri.resolve('nested/runtime.wasm'))
            .readAsBytesSync(),
        [0, 97, 115, 109]);
  });

  test('rejects excess CLI arguments without a stack trace', () async {
    final result = await Process.run(Platform.resolvedExecutable, [
      'rohd_devtools_extension/tool/devtools_web.dart',
      'js',
      'unexpected',
    ]);

    expect(result.exitCode, 2);
    expect(result.stderr, contains('Usage:'));
    expect(result.stderr, isNot(contains('Unhandled exception')));
  });

  test('web targets share release options but select different entry points',
      () {
    final output = Directory.fromUri(temporary.uri.resolve('web output/'));
    final standalone =
        web.webBuildArguments(output: output, baseHref: '/rohd/');
    final embedded =
        web.webBuildArguments(output: output, embedded: true, wasm: true);
    expect(
        standalone,
        containsAll([
          '--release',
          '--no-pub',
          '--pwa-strategy=none',
          '--target=lib/main_standalone.dart',
          '--base-href=/rohd/'
        ]));
    expect(
        embedded,
        containsAll(
            ['--target=lib/main.dart', '--wasm', '--no-tree-shake-icons']));
    expect(() => web.webBuildArguments(output: output, baseHref: 'relative/'),
        throwsFormatException);
  });

  test('package validation preserves an installed build on failure', () {
    final output = Directory.fromUri(temporary.uri.resolve('incomplete/'))
      ..createSync();
    final destination =
        Directory.fromUri(temporary.uri.resolve('extension/devtools/'));
    final installed =
        File.fromUri(destination.uri.resolve('build/existing.txt'));
    installed.parent.createSync(recursive: true);
    installed.writeAsStringSync('keep');
    expect(() => web.installDevToolsPackage(output, destination),
        throwsA(isA<FileSystemException>()));
    expect(installed.readAsStringSync(), 'keep');
  });

  test('package installation redirects first and preserves package config', () {
    final output = createWebBuild();
    File.fromUri(output.uri.resolve('manifest.json')).writeAsStringSync('{}');
    File.fromUri(output.uri.resolve('flutter_service_worker.js'))
        .writeAsStringSync('stale');
    final destination = Directory.fromUri(
        temporary.uri.resolve('package with spaces/extension/devtools/'))
      ..createSync(recursive: true);
    final config = File.fromUri(destination.uri.resolve('config.yaml'))
      ..writeAsStringSync('name: custom\n');
    final stale = File.fromUri(destination.uri.resolve('build/stale.txt'));
    stale.parent.createSync(recursive: true);
    stale.writeAsStringSync('stale');

    web.installDevToolsPackage(output, destination);

    expect(config.readAsStringSync(), 'name: custom\n');
    expect(stale.existsSync(), isFalse);
    expect(
        File.fromUri(destination.uri.resolve('build/manifest.json'))
            .existsSync(),
        isFalse);
    expect(
        File.fromUri(destination.uri.resolve('build/flutter_service_worker.js'))
            .existsSync(),
        isFalse);
    expect(
        File.fromUri(destination.uri.resolve('build/index.html'))
            .readAsStringSync(),
        contains(
            '<head><script>if(window.parent===window){window.location.replace('
            '"https://intel.github.io/rohd/rohd-live-debugger/")}</script><script src="original.js">'));
  });

  test('Wasm package requires both Wasm output and JavaScript fallback', () {
    final output = createWebBuild();
    expect(() => web.verifyWebBuild(output, wasm: true),
        throwsA(isA<FileSystemException>()));
    File.fromUri(output.uri.resolve('main.dart.wasm'))
        .writeAsBytesSync([0, 97, 115, 109]);
    web.verifyWebBuild(output, wasm: true);
    File.fromUri(output.uri.resolve('main.dart.js')).deleteSync();
    expect(() => web.verifyWebBuild(output, wasm: true),
        throwsA(isA<FileSystemException>()));
  });

  test('missing head and invalid runtime do not replace an installed package',
      () {
    final output = createWebBuild();
    final destination =
        Directory.fromUri(temporary.uri.resolve('extension/devtools/'));
    File.fromUri(output.uri.resolve('index.html'))
        .writeAsStringSync('<html></html>');
    expect(() => web.installDevToolsPackage(output, destination),
        throwsFormatException);
    expect(destination.existsSync(), isFalse);
    File.fromUri(output.uri.resolve('dart_wellen/wellen_bridge_bg.wasm'))
        .writeAsBytesSync([0]);
    expect(
        () => web.verifyWebBuild(output), throwsA(isA<FileSystemException>()));
  });

  test('static deployment base paths retain CI and local defaults', () {
    expect(web.deploymentBaseHref({}), '/rohd_devtools_extension/');
    expect(
        web.deploymentBaseHref({'GITHUB_REPOSITORY': 'intel/rohd'}), '/rohd/');
    expect(
        web.deploymentBaseHref({'GITHUB_REPOSITORY': 'intel/intel.github.io'}),
        '/');
  });

  test('static build checks its generated base href', () {
    final output = createWebBuild();
    expect(() => web.verifyWebBuild(output, baseHref: '/rohd/'),
        throwsA(isA<FileSystemException>()));
    File.fromUri(output.uri.resolve('index.html'))
        .writeAsStringSync('<head><base href="/rohd/"></head>');
    web.verifyWebBuild(output, baseHref: '/rohd/');
  });
}
