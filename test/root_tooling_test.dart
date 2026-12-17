// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// root_tooling_test.dart
// Tests cross-platform root test and artifact-checking tools.
//
// 2026 December 16
// Author: Desmond A. Kirkpatrick and Copilot

@TestOn('vm')
library;

import 'dart:io';

import 'package:rohd/src/utilities/executable.dart';
import 'package:test/test.dart';

import '../tool/gh_actions/check_tmp_test.dart';
import '../tool/gh_actions/write_local_package_overrides.dart';
import '../tool/run_tests.dart';

void main() {
  test('test runner selects platforms and forwards Node configuration',
      () async {
    final calls = <(List<String>, Map<String, String>)>[];
    Future<int> run(List<String> args, Map<String, String> environment) async {
      calls.add((args, environment));
      return 0;
    }

    expect(await runTests([], run: run), 0);
    expect(calls.map((call) => call.$1), [
      ['test', '--preset', 'no-ffi'],
      ['test', 'test/systemc_ffi_cosim_test.dart'],
      ['test', '--platform', 'node', '--preset', 'no-ffi'],
    ]);
    expect(calls.map((call) => call.$2), [
      <String, String>{},
      <String, String>{},
      {'NODE_OPTIONS': '--max-old-space-size=8192'},
    ]);
    calls.clear();
    expect(await runTests(['vm'], run: run), 0);
    expect(calls, hasLength(2));
    calls.clear();
    expect(await runTests(['node'], run: run), 0);
    expect(calls, hasLength(1));
    calls.clear();
    final errors = <String>[];
    expect(await runTests(['unknown'], run: run, onError: errors.add), 2);
    expect(calls, isEmpty);
    expect(errors.single, contains('Usage:'));
  });

  test('test runner stops at the first failed command', () async {
    var calls = 0;
    expect(
        await runTests([], run: (_, __) async {
          calls++;
          return 42;
        }),
        42);
    expect(calls, 1);
  });

  test('temporary file check allows only the cached PCH', () async {
    final root = await Directory.systemTemp.createTemp('rohd_tooling_');
    addTearDown(() => root.delete(recursive: true));
    final errors = <String>[];
    bool check() =>
        checkTemporaryTestFiles(root, onError: errors.add, onSuccess: (_) {});
    expect(check(), isTrue);
    final temporary = Directory.fromUri(root.uri.resolve('tmp_test/'));
    await Directory.fromUri(temporary.uri.resolve('pch/'))
        .create(recursive: true);
    expect(check(), isTrue);
    final unexpected = File.fromUri(temporary.uri.resolve('leftover.txt'));
    await unexpected.writeAsString('leftover');
    expect(check(), isFalse);
    expect(errors.removeLast(), contains('leftover.txt'));
    await unexpected.delete();
    await File.fromUri(root.uri.resolve('leftover.vcd')).writeAsString('');
    expect(check(), isFalse);
    expect(errors.removeLast(), contains('VCD files'));
  });

  test('executable discovery handles explicit paths and missing commands', () {
    expect(executableExists(Platform.resolvedExecutable), isTrue);
    expect(executableExists('rohd-nonexistent-executable-72d9'), isFalse);
  });

  test('workspace overrides preserve existing local configuration', () async {
    final root = await Directory.systemTemp.createTemp('rohd_overrides_');
    addTearDown(() => root.delete(recursive: true));
    final tutorial = File.fromUri(root.uri.resolve(
        'doc/tutorials/chapter_9/rohd_vf_example/pubspec_overrides.yaml'));
    final devtools = File.fromUri(
        root.uri.resolve('rohd_devtools_extension/pubspec_overrides.yaml'));
    await tutorial.parent.create(recursive: true);
    await devtools.parent.create(recursive: true);
    await devtools.writeAsString('existing settings\n');
    writeLocalPackageOverrides(root);
    expect(await tutorial.readAsString(),
        contains('path: ../../../../packages/rohd_hierarchy'));
    expect(await devtools.readAsString(), 'existing settings\n');
  });
}
