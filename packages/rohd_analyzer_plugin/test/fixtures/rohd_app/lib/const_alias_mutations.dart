// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// const_alias_mutations.dart
// Mutations of constants through aliases and generated lists.
//
// 2026 December 7
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';

void drive() {
  // expect: avoid_mutating_const
  Const(0).inject(1);
  Logic signal = Const(0);
  final alias = signal;
  // expect: avoid_mutating_const
  alias.put(1);
  final generated = List<Logic>.generate(2, (_) => Const(0));
  // expect: avoid_mutating_const
  generated[0].inject(1);
}
