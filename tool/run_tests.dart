// Copyright (C) 2022-2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// run_tests.dart
// Runs root tests on the VM, Node, or both.
//
// 2022 October 10
// Author: Chykon and Copilot

import 'dart:io';

/// Runs the root test commands for the selected platform.
Future<int> runTests(
  List<String> args, {
  required Future<int> Function(List<String>, Map<String, String>) run,
  void Function(String)? onError,
}) async {
  final platform = args.isEmpty || args.first.isEmpty ? 'all' : args.first;
  if (args.length > 1 || !['all', 'vm', 'node'].contains(platform)) {
    const message = 'Usage: dart tool/run_tests.dart [all|vm|node]';
    if (onError == null) {
      stderr.writeln(message);
    } else {
      onError(message);
    }
    return 2;
  }
  if (platform != 'node') {
    for (final arguments in [
      ['test', '--preset', 'no-ffi'],
      ['test', 'test/systemc_ffi_cosim_test.dart'],
    ]) {
      final status = await run(arguments, {});
      if (status != 0) {
        return status;
      }
    }
  }
  if (platform != 'vm') {
    final status = await run(
      ['test', '--platform', 'node', '--preset', 'no-ffi'],
      {'NODE_OPTIONS': '--max-old-space-size=8192'},
    );
    return status;
  }
  return 0;
}

Future<void> main(List<String> args) async {
  exitCode = await runTests(args, run: (arguments, environment) async {
    final process = await Process.start(
      Platform.resolvedExecutable,
      arguments,
      environment: environment,
      mode: ProcessStartMode.inheritStdio,
    );
    final status = await process.exitCode;
    return status;
  });
}
