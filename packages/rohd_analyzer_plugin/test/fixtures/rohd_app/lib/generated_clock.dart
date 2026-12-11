// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// generated_clock.dart
// A public generated clock that is not registered as an output.
//
// 2026 December 7
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';

class GeneratedClock extends Module {
  // expect: non_port_public_hardware
  final Logic clk = SimpleClockGenerator(10).clk;

  GeneratedClock() {
    clk.value;
  }
}
