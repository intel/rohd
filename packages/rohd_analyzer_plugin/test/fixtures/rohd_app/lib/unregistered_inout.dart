// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// unregistered_inout.dart
// A public LogicNet passed to addInOut rather than backed by its return value.
//
// 2026 December 7
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';

class UnregisteredInOut extends Module {
  late final String _outName;
  // expect: non_port_public_hardware
  late final LogicNet out;

  UnregisteredInOut() {
    _outName = 'out';
    out = LogicNet();
    addInOut(_outName, out, width: 1);
  }
}
