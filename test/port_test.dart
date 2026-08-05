// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// port_test.dart
// Tests for the deprecated Port compatibility type.
//
// 2026 July 17
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:test/test.dart';

void main() {
  test('constructs mergeable ports and preserves properties when cloned', () {
    final port = Logic.port('data', 8);
    final clone = port.clone(name: 'clonedData');

    expect(port.naming, Naming.mergeable);
    expect(port.width, 8);
    expect(clone, isA<Logic>());
    expect(clone.name, 'clonedData');
    expect(clone.width, 8);
  });

  test('rejects non-sanitized port names', () {
    expect(() => Logic.port('not a port'),
        throwsA(isA<InvalidPortNameException>()));
    expect(() => LogicNet.port('not a net'),
        throwsA(isA<InvalidPortNameException>()));
    expect(() => LogicArray.port('not an array'),
        throwsA(isA<InvalidPortNameException>()));
    expect(() => LogicArray.netPort('not a net array'),
        throwsA(isA<InvalidPortNameException>()));
  });

}
