// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// mutating_const.dart
// A constant cannot be driven using inject or put.
//
// 2026 December 7
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';

void drive() {
  final signal = Const(0);
  // expect: avoid_mutating_const
  signal.inject(1);
}
