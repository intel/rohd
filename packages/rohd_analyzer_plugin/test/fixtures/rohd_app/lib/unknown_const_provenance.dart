// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// unknown_const_provenance.dart
// Mutable signals and lists without proven constant-only contents.
//
// 2026 December 7
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';

void fill(List<Logic> values) {}

void drive(Logic input) {
  final mutable = Logic();
  mutable.inject(1);

  final mixed = <Logic>[];
  final mixedAlias = mixed;
  mixed.add(Const(0));
  mixedAlias.add(input);
  mixed[0].put(1);

  final unknown = <Logic>[];
  unknown.add(Const(0));
  fill(unknown);
  unknown[0].inject(1);

  // Control: verifies that the plugin is active.
  // expect: avoid_mutating_const
  Const(0).inject(1);
}
