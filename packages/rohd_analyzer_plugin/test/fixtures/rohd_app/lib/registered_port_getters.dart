// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// registered_port_getters.dart
// Getters accessing members of registered array and structure ports.
//
// 2026 December 7
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';

class PortGetters extends Module {
  LogicArray get channelOut => output('channelOut') as LogicArray;
  Logic get out0 => channelOut[0];
  LogicStructure get status => output('status') as LogicStructure;
  Logic get validOut => status.elements.first;
}

// Control: verifies that the plugin is active.
class UnregisteredOutputControl extends Module {
  // expect: non_port_public_hardware
  final Logic result = Logic();
}
