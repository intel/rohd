// Copyright (C) 2022-2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// run_checks.dart
// Runs root developer checks on Windows, Linux, and macOS.
//
// 2022 October 11
// Author: Chykon and Copilot

import 'dart:io';

import 'gh_actions/check_tmp_test.dart';
import 'gh_actions/write_local_package_overrides.dart';

Future<void> main(List<String> args) async {
  if (args.length > 1 || (args.isNotEmpty && args.single != '--skip-tests')) {
    stderr.writeln('Usage: dart tool/run_checks.dart [--skip-tests]');
    exitCode = 2;
    return;
  }
  final workspace = File('pubspec_overrides.yaml').existsSync();
  if (workspace) {
    writeLocalPackageOverrides(Directory.current);
  }
  final steps = <(String, String, List<String>)>[
    (
      'Install project dependencies',
      workspace ? 'flutter' : Platform.resolvedExecutable,
      ['pub', 'get']
    ),
    if (workspace)
      (
        'Install tutorial dependencies',
        Platform.resolvedExecutable,
        ['pub', 'get', '--directory=doc/tutorials/chapter_9/rohd_vf_example']
      ),
    (
      'Verify project formatting',
      Platform.resolvedExecutable,
      ['format', '--output=none', '--set-exit-if-changed', '.']
    ),
    if (workspace)
      (
        'Analyze project source',
        Platform.resolvedExecutable,
        ['analyze', '--fatal-infos']
      )
    else
      for (final directory in ['lib', 'test', 'tool', 'example', 'benchmark'])
        (
          'Analyze $directory',
          Platform.resolvedExecutable,
          ['analyze', '--fatal-infos', directory]
        ),
    if (args.isEmpty)
      (
        'Run project tests',
        Platform.resolvedExecutable,
        ['tool/run_tests.dart']
      ),
  ];
  for (final (label, executable, arguments) in steps) {
    stdout.writeln('\nStep: $label');
    final process = await Process.start(
      executable,
      arguments,
      runInShell: Platform.isWindows && executable == 'flutter',
      mode: ProcessStartMode.inheritStdio,
    );
    final status = await process.exitCode;
    if (status != 0) {
      stderr.writeln('Result: FAILURE ($label, exit code $status)');
      exitCode = status;
      return;
    }
  }

  stdout.writeln('\nStep: Check project documentation');
  final documentation = await Process.run(Platform.resolvedExecutable, ['doc']);
  stdout.write(documentation.stdout);
  stderr.write(documentation.stderr);
  final output = '${documentation.stdout}\n${documentation.stderr}';
  if (documentation.exitCode != 0 ||
      (!output.contains('no issues found') && !output.contains('Success!'))) {
    stderr.writeln('Result: FAILURE (project documentation)');
    exitCode = documentation.exitCode == 0 ? 1 : documentation.exitCode;
    return;
  }
  if (!checkTemporaryTestFiles(Directory.current)) {
    exitCode = 1;
    return;
  }
  stdout.writeln('\nResult: SUCCESS');
}
