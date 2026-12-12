// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// tutorial_adder_list.dart
// An adder result list built from submodule signals without output ports.
//
// 2026 December 7
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';

class FullAdderResult {
  final sum = Logic();
  final cOut = Logic();
}

class FullAdder extends Module {
  FullAdder({required Logic a, required Logic b, required Logic carryIn});

  FullAdderResult get fullAdderRes => FullAdderResult();
}

class NBitAdder extends Module {
  // expect: non_port_public_hardware
  final sum = <Logic>[];
  Logic carry = Const(0);
  Logic a;
  Logic b;

  NBitAdder(this.a, this.b) {
    a = addInput('a', a, width: a.width);
    b = addInput('b', b, width: b.width);
    carry = addInput('carry_in', carry, width: carry.width);
    final n = a.width;

    for (var i = 0; i < n; i++) {
      final res = FullAdder(a: a[i], b: b[i], carryIn: carry);
      carry = res.fullAdderRes.cOut;
      sum.add(res.fullAdderRes.sum);
    }
    sum.add(carry);
  }

  // expect: deprecated_member_use
  LogicValue get sumRes => sum.rswizzle().value;
}
