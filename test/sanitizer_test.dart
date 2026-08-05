// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// sanitizer_test.dart
// Tests for SystemVerilog name sanitization.
//
// 2026 July 17
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/src/utilities/sanitizer.dart';
import 'package:test/test.dart';

void main() {
  test('sanitizes an empty name', () {
    expect(Sanitizer.sanitizeSV(''), 'empty_');
    expect(Sanitizer.isSanitary(''), isFalse);
  });

  test('sanitizes invalid characters, leading digits, and keywords', () {
    expect(Sanitizer.sanitizeSV('9 bad-name'), 's9_bad_name');
    expect(Sanitizer.sanitizeSV('always'), 'always_');
    expect(Sanitizer.isSanitary('valid_name_9'), isTrue);
  });
}
