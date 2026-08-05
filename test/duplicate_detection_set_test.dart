// Copyright (C) 2022-2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// duplicate_detection_set_test.dart
// Unit tests for DuplicateDetectionSet
//
// 2022 November 11
// Author: Yao Jing Quek <yao.jing.quek@intel.com>

import 'package:rohd/src/collections/duplicate_detection_set.dart';
import 'package:test/test.dart';

void main() {
  group('Add Function: ', () {
    test(
        'should return duplicates if duplicate value exists '
        'through addAll method', () {
      final testDuplicateSet = DuplicateDetectionSet<int>()..addAll([1, 2, 1]);

      expect(testDuplicateSet.hasDuplicates, equals(true));
      expect(testDuplicateSet.duplicates, equals({1}));
    });
    test(
        'should return duplicates if duplicate value exists through add method',
        () {
      final testDuplicateSet = DuplicateDetectionSet<int>()
        ..addAll([1, 2, 3])
        ..add(1);

      expect(testDuplicateSet.hasDuplicates, equals(true));
      expect(testDuplicateSet.duplicates, equals({1}));
    });
  });

  group('remove function: ', () {
    test('should return value if removed value are not duplicate', () {
      final testDuplicateSet = DuplicateDetectionSet<int>()..addAll([3, 1, 2]);
      expect(testDuplicateSet.remove(1), equals(true));
    });
    test('should return exception if removed value that are duplicate', () {
      final testDuplicateSet = DuplicateDetectionSet<int>()
        ..addAll([3, 1, 2, 1]);
      expect(() {
        testDuplicateSet.remove(1);
      }, throwsException);
    });
  });

  test('supports standard set lookup and exposes duplicates read-only', () {
    final set = DuplicateDetectionSet<int>()..addAll([1, 2, 1]);

    expect(set.length, 2);
    expect(set.contains(2), isTrue);
    expect(set.contains(3), isFalse);
    expect(set, unorderedEquals({1, 2}));
    expect(set.lookup(2), 2);
    expect(set.lookup(3), isNull);
    expect(set.toSet(), {1, 2});
    expect(set.remove(3), isFalse);
    expect(() => set.duplicates.add(4), throwsUnsupportedError);
  });

  test('toSet returns a copy that cannot corrupt duplicate tracking', () {
    final set = DuplicateDetectionSet<int>()..addAll([1, 2, 1]);

    final copy = set.toSet()..remove(1);

    expect(copy, {2});
    expect(set, unorderedEquals({1, 2}));
    expect(set.duplicates, {1});
    expect(() => set.remove(1), throwsException);
  });
}
