// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// list_output_leaves.dart
// An unregistered output list consumed by rswizzle.
//
// 2026 December 7
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';

class ListOutputLeaves extends Module {
  // expect: non_port_public_hardware
  final sum = <Logic>[];

  ListOutputLeaves() {
    final n = 2;
    for (var i = 0; i < n; i++) {
      sum.add(Logic());
    }
    sum.add(Logic());
    sum.rswizzle();
  }
}
