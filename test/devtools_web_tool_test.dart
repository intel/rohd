// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// devtools_web_tool_test.dart
// Tests local source linking, asset staging, and web build runner arguments.
//
// 2026 December 17
// Author: Desmond A. Kirkpatrick and Copilot

import 'dart:io';

import 'package:test/test.dart';

import '../rohd_devtools_extension/tool/devtools_web.dart' as web;

void main() {
  late Directory temporary;

  setUp(() {
    temporary = Directory.systemTemp.createTempSync('rohd-web-test-');
  });

  tearDown(() {
    temporary.deleteSync(recursive: true);
  });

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
    Link(destination.path).deleteSync();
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
}
