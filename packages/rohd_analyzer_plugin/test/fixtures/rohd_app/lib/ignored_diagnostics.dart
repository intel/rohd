// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// ignored_diagnostics.dart
// Suppress individual plugin diagnostics without hiding unrelated ones.
//
// 2026 December 7
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';

class IgnoredPorts extends Module {
  // ignore: rohd_analyzer_plugin/non_port_public_hardware
  late final Logic ignoredInput;
  // expect: non_port_public_hardware
  late final Logic reportedInput;

  IgnoredPorts(Logic signal) {
    ignoredInput = signal;
    reportedInput = signal;
  }
}

void drive() {
  final values = <Logic>[Const(0, width: 8)];
  // ignore: rohd_analyzer_plugin/avoid_mutating_const
  values[0].inject(1);
  // expect: avoid_mutating_const
  values[0].put(2);
}
