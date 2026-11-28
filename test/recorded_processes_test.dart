// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// recorded_processes_test.dart
// Tests that commands on generated files are run again only when the files
// or the commands have changed.
//
// 2026 November 27
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

@TestOn('vm && (linux || mac-os)')
library;

import 'dart:io';

import 'package:rohd/src/utilities/recorded_processes.dart';
import 'package:rohd/src/utilities/result_store.dart';
import 'package:test/test.dart';

void main() {
  late Directory root;
  late Directory scratch;

  /// A stand-in for a compiler: copies `source` to `built`, and counts in
  /// `count`, outside the scratch directory, how many times it really ran.
  late File counter;
  int runs() => counter.existsSync() ? counter.readAsLinesSync().length : 0;

  RecordedProcesses processes(Directory directory) =>
      RecordedProcesses(directory, kind: 'unit', root: root);

  List<String> build(Directory directory) {
    final script = 'echo ran >> ${counter.path}; '
        'cp ${directory.path}/source ${directory.path}/built; '
        'echo compiled';
    return ['-c', script];
  }

  List<String> execute(Directory directory) =>
      ['-c', 'echo ran >> ${counter.path}; cat ${directory.path}/built'];

  setUp(() {
    root = Directory.systemTemp.createTempSync('rohd_recorded_root_');
    scratch = Directory.systemTemp.createTempSync('rohd_recorded_scratch_');
    counter = File('${root.path}/count');
  });

  tearDown(() {
    root.deleteSync(recursive: true);
    if (scratch.existsSync()) {
      scratch.deleteSync(recursive: true);
    }
  });

  /// Writes [source], builds and executes it in a new scratch directory, and
  /// gives what executing it printed.
  String buildAndExecute(String source) {
    final directory =
        Directory.systemTemp.createTempSync('rohd_recorded_scratch_');
    try {
      File('${directory.path}/source').writeAsStringSync(source);
      final recorded = processes(directory);
      expect(recorded.runSync('sh', build(directory)).stdout, 'compiled\n');
      return recorded.runSync('sh', execute(directory)).stdout as String;
    } finally {
      directory.deleteSync(recursive: true);
    }
  }

  test('the same commands on the same files run once, anywhere', () {
    expect(buildAndExecute('first'), 'first');
    expect(runs(), 2);
    // A different scratch directory, as every run of a test has.
    expect(buildAndExecute('first'), 'first');
    expect(runs(), 2);
  });

  test('a changed file runs the commands again', () {
    expect(buildAndExecute('first'), 'first');
    expect(buildAndExecute('second'), 'second');
    expect(runs(), 4);
  });

  test('when ROHD generated a file does not run the commands again', () {
    buildAndExecute(' * Generation time: yesterday\nmodule m; endmodule');
    buildAndExecute(' * Generation time: today\nmodule m; endmodule');
    expect(runs(), 2);
  });

  test('a command not run is run when a later one needs what it wrote', () {
    expect(buildAndExecute('first'), 'first');
    expect(runs(), 2);
    File('${scratch.path}/source').writeAsStringSync('first');
    final recorded = processes(scratch);
    // Recorded: not run, so `built` does not exist.
    expect(recorded.runSync('sh', build(scratch)).stdout, 'compiled\n');
    expect(runs(), 2);
    expect(File('${scratch.path}/built').existsSync(), isFalse);
    // A different second command: the build is run first, then it.
    final listed = recorded.runSync(
        'sh', ['-c', 'echo ran >> ${counter.path}; ls ${scratch.path}']);
    expect(listed.stdout, 'built\nsource\n');
    expect(runs(), 4);
  });

  test('a rewritten file is compiled anew, not with what was built before', () {
    // A test that rewrites its source and rebuilds in one directory.
    List<String> twice() {
      final directory =
          Directory.systemTemp.createTempSync('rohd_recorded_scratch_');
      try {
        final recorded = processes(directory);
        final printed = <String>[];
        for (final source in ['one', 'two']) {
          File('${directory.path}/source').writeAsStringSync(source);
          recorded.runSync('sh', build(directory));
          printed
              .add(recorded.runSync('sh', execute(directory)).stdout as String);
        }
        return printed;
      } finally {
        directory.deleteSync(recursive: true);
      }
    }

    expect(twice(), ['one', 'two']);
    expect(runs(), 4);
    expect(twice(), ['one', 'two']);
    expect(runs(), 4);
  });

  test('a failing command is run every time and not recorded', () {
    for (var i = 0; i < 2; i++) {
      final result = processes(scratch).runSync(
          'sh', ['-c', 'echo ran >> ${counter.path}; echo no >&2; exit 3']);
      expect(result.exitCode, 3);
      expect(result.stderr, 'no\n');
    }
    expect(runs(), 2);
    expect(ResultStore('unit', root: root).records, isEmpty);
  });

  test('standard error is returned again, and run does as runSync', () async {
    for (var i = 0; i < 2; i++) {
      final result = await processes(scratch).run(
          'sh', ['-c', 'echo ran >> ${counter.path}; echo out; echo err >&2']);
      expect(result.stdout, 'out\n');
      expect(result.stderr, 'err\n');
    }
    expect(runs(), 1);
  });

  test('what else the commands depend on is part of what identifies them', () {
    for (final library in ['1.0', '1.0', '2.0']) {
      RecordedProcesses(scratch,
              identity: ['library $library'], kind: 'unit', root: root)
          .runSync('sh', ['-c', 'echo ran >> ${counter.path}']);
    }
    expect(runs(), 2);
  });
}
