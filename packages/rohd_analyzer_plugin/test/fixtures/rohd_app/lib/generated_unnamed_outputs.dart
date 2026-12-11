// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// generated_unnamed_outputs.dart
// A generated list without names for registering output ports.
//
// 2026 December 7
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';

class GeneratedUnnamedOutputs extends Module {
  // expect: non_port_public_hardware
  final List<Logic> sum = List.generate(8, (index) => Logic(width: 8));

  GeneratedUnnamedOutputs() {
    sum[0] <= Logic(width: 8);
  }
}
