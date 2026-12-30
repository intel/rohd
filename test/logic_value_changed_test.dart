// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// logic_value_changed_test.dart
// Tests for LogicValueChanged.
//
// 2026 July 17
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:test/test.dart';

void main() {
  test('reports previous and new values', () {
    final changed = LogicValueChanged(
      LogicValue.ofString('10'),
      LogicValue.ofString('01'),
    );

    expect(changed.previousValue, LogicValue.ofString('01'));
    expect(changed.newValue, LogicValue.ofString('10'));
    expect(changed.toString(), "2'h1  -->  2'h2");
  });
}
