// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// epoch_set_test.dart
// Tests for EpochSet.
//
// 2026 December 28
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd/src/collections/epoch_set.dart';
import 'package:test/test.dart';

void main() {
  test('elements can be added again after clear', () {
    final s = EpochSet<String>();
    expect(s.add('a'), isTrue);
    expect(s.add('a'), isFalse);
    expect(s.add('b'), isTrue);

    s.clear();
    expect(s, isEmpty);
    expect(s.contains('a'), isFalse);
    expect(s.lookup('a'), isNull);
    expect(s.toList(), isEmpty);

    expect(s.add('b'), isTrue);
    expect(s.length, 1);
    expect(s.toList(), ['b']);
    expect(s.toSet(), {'b'});
  });

  test('entry adds its element without affecting other elements', () {
    final s = EpochSet<String>()..add('b');
    final entry = s.entryFor('a');
    expect(s.contains('a'), isFalse);
    expect(s.length, 1);

    expect(entry.add(), isTrue);
    expect(entry.add(), isFalse);
    expect(s.toSet(), {'a', 'b'});

    s.clear();
    expect(s.contains('a'), isFalse);
    expect(entry.add(), isTrue);
    expect(s.toList(), ['a']);
    expect(identical(s.entryFor('a'), entry), isTrue);
  });

  test('remove only affects current elements', () {
    final s = EpochSet<String>()
      ..add('a')
      ..clear();
    expect(s.remove('a'), isFalse);
    expect(s.remove('never added'), isFalse);
    expect(s.length, 0);

    s.add('a');
    expect(s.remove('a'), isTrue);
    expect(s, isEmpty);
    expect(s.add('a'), isTrue);
  });

  test('combinational drives x when a later execution skips a receiver', () {
    final en = Logic();
    final a = Logic();
    final b = Logic();
    Combinational([
      If(en, then: [b < a]),
    ]);

    a.put(1);
    for (var i = 0; i < 2; i++) {
      en.put(1);
      expect(b.value, LogicValue.one);
      en.put(0);
      expect(b.value, LogicValue.x);
    }
  });
}
