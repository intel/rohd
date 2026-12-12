// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// generated_logic_outputs.dart
// A generated list of signals that has not been registered as output ports.
//
// 2026 December 7
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';

class GeneratedLogicOutputs extends Module {
  // expect: non_port_public_hardware
  final List<Logic> sum = List.generate(
    8,
    (index) => Logic(name: 'sum_$index'),
  );

  GeneratedLogicOutputs() {
    sum[0] <= Logic();
  }
}
