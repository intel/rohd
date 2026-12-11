// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// driven_inout.dart
// A LogicNet that needs an inout fix rather than an output fix.
//
// 2026 December 7
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';

class DrivenInOut extends Module {
  late final String _outName;
  // expect: non_port_public_hardware
  LogicNet get out => inOutSource(_outName) as LogicNet;
  final Logic _outDriver = Logic();

  DrivenInOut() {
    _outName = 'out';
    final out = LogicNet();
    addInOut(_outName, out, width: 1) <= _outDriver;
  }
}
