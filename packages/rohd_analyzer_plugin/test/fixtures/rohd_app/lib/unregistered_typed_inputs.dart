// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// unregistered_typed_inputs.dart
// Typed fields passed to input registration without using the local ports.
//
// 2026 December 7
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';

class UnregisteredTypedInputs extends Module {
  // expect: non_port_public_hardware
  late final LogicStructure structPort;
  // expect: non_port_public_hardware
  late final LogicArray arrayPort;

  UnregisteredTypedInputs() {
    structPort = LogicStructure([Logic()], name: 'struct');
    addInput('struct_in', structPort, width: structPort.width);
    arrayPort = LogicArray([2], 1);
    addInputArray('array_in', arrayPort, dimensions: [2], elementWidth: 1);
  }
}
