// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// utilities_test.dart
// Tests for small utility helpers.
//
// 2026 August 5
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd/src/utilities/index_utilities.dart';
import 'package:test/test.dart';

void main() {
  group('Naming', () {
    test('validates reserved names', () {
      expect(
        () => Naming.validatedName(null, reserveName: true),
        throwsA(isA<NullReservedNameException>()),
      );
      expect(
        () => Naming.validatedName('bad name', reserveName: true),
        throwsA(isA<InvalidReservedNameException>()),
      );
      expect(Naming.validatedName(null, reserveName: false), isNull);
      expect(Naming.chooseName('valid', Naming.reserved), 'valid');
    });
  });

  group('IndexUtilities', () {
    test('wraps negative indices and allows width when requested', () {
      expect(IndexUtilities.wrapIndex(-1, 4), 3);
      expect(IndexUtilities.wrapIndex(4, 4, allowWidth: true), 4);
      expect(() => IndexUtilities.wrapIndex(4, 4), throwsA(isA<IndexError>()));
    });

    test('validates ordered ranges', () {
      expect(() => IndexUtilities.validateRange(2, 2), returnsNormally);
      expect(
        () => IndexUtilities.validateRange(2, 2, allowEqual: false),
        throwsA(isA<RangeError>()),
      );
    });
  });
}
