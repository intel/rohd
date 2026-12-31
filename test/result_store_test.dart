// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// result_store_test.dart
// Tests of the record of results kept between runs.
//
// 2026 November 27
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

@TestOn('vm')
library;

import 'dart:io';

import 'package:rohd/src/utilities/result_store.dart';
import 'package:test/test.dart';

void main() {
  late Directory root;
  late ResultStore store;

  setUp(() {
    root = Directory.systemTemp.createTempSync('rohd_result_store_');
    store = ResultStore('unit', root: root);
  });

  tearDown(() {
    root.deleteSync(recursive: true);
  });

  test('a result is returned only for exactly the text recorded', () {
    expect(store.lookup('tool 1.0\ninput a'), isNull);
    store.record('tool 1.0\ninput a');
    expect(store.lookup('tool 1.0\ninput a'), (passed: true, output: ''));
    // A different tool version, a different input, and a longer input.
    expect(store.lookup('tool 1.1\ninput a'), isNull);
    expect(store.lookup('tool 1.0\ninput b'), isNull);
    expect(store.lookup('tool 1.0\ninput a '), isNull);
  });

  test('a failure and what was printed are recorded', () {
    store.record('check', passed: false, output: 'line 3: mismatch\n');
    expect(
        store.lookup('check'), (passed: false, output: 'line 3: mismatch\n'));
    // A later result for the same check replaces it.
    store.record('check');
    expect(store.lookup('check'), (passed: true, output: ''));
  });

  test('kinds of check are kept apart', () {
    store.record('same text');
    expect(ResultStore('other', root: root).lookup('same text'), isNull);
  });

  test('a file that is not a record gives no result', () {
    store.record('check');
    // Something else under the record's file name.
    store.directory
        .listSync()
        .whereType<File>()
        .singleWhere((file) => file.path.endsWith('.gz'))
        .writeAsBytesSync(const [1, 2, 3]);
    expect(store.lookup('check'), isNull);
    expect(store.records, isEmpty);
  });

  test('every record can be listed, with text beyond ASCII and large', () {
    final large = 'wire \u00e9;\n' * 20000;
    store
      ..record(large)
      ..record('small', passed: false, output: 'no');
    expect(
        store.records,
        unorderedEquals([
          (text: large, result: (passed: true, output: '')),
          (text: 'small', result: (passed: false, output: 'no')),
        ]));
    // Kept compressed: far smaller than the text.
    final bytes = store.directory
        .listSync()
        .whereType<File>()
        .fold(0, (sum, file) => sum + file.lengthSync());
    expect(bytes, lessThan(large.length ~/ 20));
  });

  test('pruning removes what has not been used, and a lookup is a use', () {
    store
      ..record('stale')
      ..record('used');
    final old = DateTime.now().subtract(const Duration(days: 40));
    for (final file in store.directory.listSync().whereType<File>()) {
      file.setLastModifiedSync(old);
    }
    expect(store.lookup('used'), isNotNull);
    store.prune();
    expect(store.records.map((record) => record.text), ['used']);
  });

  test('lookups are counted by kind', () {
    final kind = 'counted_${DateTime.now().microsecondsSinceEpoch}';
    final counted = ResultStore(kind, root: root)..record('a');
    expect(counted.lookup('a'), isNotNull);
    expect(counted.lookup('b'), isNull);
    expect(counted.lookup('c'), isNull);
    expect(ResultStore.reused[kind], 1);
    expect(ResultStore.missed[kind], 2);
  });
}
