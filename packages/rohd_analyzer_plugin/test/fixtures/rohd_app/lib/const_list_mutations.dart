// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// const_list_mutations.dart
// Mutations of constants stored in a list.
//
// 2026 December 7
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';

void drive() {
  final vec = <Logic>[];
  vec.add(Const(0, width: 8));
  vec.add(Const(1, width: 8));

  // ignore: rohd_analyzer_plugin/avoid_mutating_const
  vec[0].inject(2);
  // expect: avoid_mutating_const
  // ignore: rohd_analyzer_plugin/avoid_mutating_const
  vec[1].put(3);
}
