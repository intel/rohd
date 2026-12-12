// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// unrelated_const.dart
// A class with the same name as ROHD Const is not a ROHD constant.
//
// 2026 December 7
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart' as rohd;

class Const {
  void inject(Object? value) {}
  void put(Object? value) {}
}

void drive() {
  final value = Const();
  value.inject(1);
  value.put(1);

  // Control: verifies that the plugin is active.
  // expect: avoid_mutating_const
  rohd.Const(0).inject(1);
}
