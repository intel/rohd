// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// registered_inout_getter.dart
// A public getter accessing a registered inout port.
//
// 2026 December 7
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';

class RegisteredInOutGetter extends Module {
  LogicNet get out => inOutSource('out') as LogicNet;
}

// Control: verifies that the plugin is active.
class UnregisteredOutputControl extends Module {
  // expect: non_port_public_hardware
  final Logic result = Logic();
}
