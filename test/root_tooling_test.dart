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
import 'package:yaml/yaml.dart';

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

    final vmCalls = [
      (['test', '--preset', 'no-ffi'], <String, String>{}),
      (['test', 'test/systemc_ffi_cosim_test.dart'], <String, String>{}),
    ];
    final nodeCalls = [
      (
        ['test', '--platform', 'node', '--preset', 'no-ffi'],
        {'NODE_OPTIONS': '--max-old-space-size=8192'},
      ),
    ];
    final allCalls = [...vmCalls, ...nodeCalls];
    for (final (args, expected) in [
      (<String>[], allCalls),
      ([''], allCalls),
      (['all'], allCalls),
      (['vm'], vmCalls),
      (['node'], nodeCalls),
    ]) {
      calls.clear();
      expect(await runTests(args, run: run), 0);
      expect(calls.map((call) => call.$1), expected.map((call) => call.$1));
      expect(calls.map((call) => call.$2), expected.map((call) => call.$2));
    }

    for (final args in [
      ['unknown'],
      ['vm', 'node'],
    ]) {
      calls.clear();
      final errors = <String>[];
      expect(await runTests(args, run: run, onError: errors.add), 2);
      expect(calls, isEmpty);
      expect(errors.single, contains('Usage:'));
    }
  });

  test('test runner stops at the first failed command', () async {
    for (final (failedCall, status) in [(1, 71), (2, 73), (3, 72)]) {
      var calls = 0;
      expect(
          await runTests([], run: (_, __) async {
            calls++;
            return calls == failedCall ? status : 0;
          }),
          status);
      expect(calls, failedCall);
    }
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

  test('temporary file check rejects a file named tmp_test', () async {
    final root = await Directory.systemTemp.createTemp('rohd_tooling_');
    addTearDown(() => root.delete(recursive: true));
    await File.fromUri(root.uri.resolve('tmp_test')).create();
    final errors = <String>[];
    expect(checkTemporaryTestFiles(root, onError: errors.add), isFalse);
    expect(errors.single, contains('is not a directory'));
  });

  test('executable discovery handles explicit paths and missing commands', () {
    expect(executableExists(Platform.resolvedExecutable), isTrue);
    expect(executableExists('rohd-nonexistent-executable-72d9'), isFalse);
  });

  test('workspace preparation CLI finds its root from a package directory',
      () async {
    final root = await Directory.systemTemp.createTemp('rohd_workspace_cli_');
    addTearDown(() => root.delete(recursive: true));
    final script = File.fromUri(
        root.uri.resolve('tool/gh_actions/write_local_package_overrides.dart'));
    await script.parent.create(recursive: true);
    await File('tool/gh_actions/write_local_package_overrides.dart')
        .copy(script.path);
    final package =
        Directory.fromUri(root.uri.resolve('packages/rohd_devtools_widgets/'));
    await package.create(recursive: true);
    await Directory.fromUri(root.uri.resolve('rohd_devtools_extension/'))
        .create(recursive: true);
    await Directory.fromUri(
            root.uri.resolve('doc/tutorials/chapter_9/rohd_vf_example/'))
        .create(recursive: true);

    final result = await Process.run(
        Platform.resolvedExecutable,
        [
          '--packages=${File('.dart_tool/package_config.json').absolute.path}',
          script.path,
          '--full-workspace',
        ],
        workingDirectory: package.path);

    expect(result.exitCode, 0, reason: '${result.stdout}${result.stderr}');
    final configuration = loadYaml(
        await File.fromUri(root.uri.resolve('pubspec_overrides.yaml'))
            .readAsString()) as YamlMap;
    expect(
        configuration['workspace'], contains('packages/rohd_devtools_widgets'));
    expect(configuration['workspace'], contains('rohd_devtools_extension'));
    expect(
        File.fromUri(package.uri.resolve('pubspec_overrides.yaml'))
            .existsSync(),
        isFalse);
  });

  test('workspace overrides preserve existing local configuration', () async {
    final root = await Directory.systemTemp.createTemp('rohd_overrides_');
    addTearDown(() => root.delete(recursive: true));
    final tutorial = File.fromUri(root.uri.resolve(
        'doc/tutorials/chapter_9/rohd_vf_example/pubspec_overrides.yaml'));
    final devtools = File.fromUri(
        root.uri.resolve('rohd_devtools_extension/pubspec_overrides.yaml'));
    final workspace = File.fromUri(root.uri.resolve('pubspec_overrides.yaml'));
    const original = 'workspace: [packages/rohd_hierarchy]\n'
        'dependency_overrides:\n'
        '  custom_package:\n'
        '    path: ../local-package\n';
    await workspace.writeAsString(original);
    await tutorial.parent.create(recursive: true);
    await devtools.parent.create(recursive: true);
    await devtools.writeAsString('existing settings\n');
    writeLocalPackageOverrides(root);
    expect(await tutorial.readAsString(),
        contains('path: ../../../../packages/rohd_hierarchy'));
    expect(await devtools.readAsString(), 'existing settings\n');
    expect(await workspace.readAsString(), original);

    writeLocalPackageOverrides(root, fullWorkspace: true);
    final configuration = loadYaml(await workspace.readAsString()) as YamlMap;
    expect(configuration['workspace'], [
      'packages/rohd_hierarchy',
      'packages/rohd_waveform',
      'packages/rohd_devtools_widgets',
      'packages/rohd_source_navigator',
      'packages/rohd_live_debugger',
      'rohd_devtools_extension',
    ]);
    expect(configuration['dependency_overrides'], {
      'custom_package': {'path': '../local-package'},
    });
    final prepared = await workspace.readAsString();
    writeLocalPackageOverrides(root, fullWorkspace: true);
    expect(await workspace.readAsString(), prepared);
    expect(await devtools.readAsString(), 'existing settings\n');
  });
}
