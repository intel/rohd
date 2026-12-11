// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// list_output_array.dart
// An unregistered output list suitable for conversion to an output array.
//
// 2026 December 7
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';

class ListOutputArray extends Module {
  // expect: non_port_public_hardware
  final sum = <Logic>[];

  ListOutputArray() {
    final n = 2;
    for (var i = 0; i < n; i++) {
      sum.add(Logic());
    }
    sum.add(Logic());
  }
}
