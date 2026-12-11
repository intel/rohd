// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// registered_interface.dart
// Hardware exposed through an interface connected to local module ports.
//
// 2026 December 7
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';

enum Direction { output }

class DataInterface extends Interface<Direction> {
  DataInterface() {
    setPorts([Logic.port('dataOut')], [Direction.output]);
  }

  Logic get dataOut => port('dataOut');

  @override
  DataInterface clone() => DataInterface();
}

class InterfaceChannel extends Module {
  late final DataInterface intf;
  Logic get dataOut => intf.dataOut;

  InterfaceChannel(DataInterface source) {
    intf = DataInterface()
      ..connectIO(this, source, outputTags: [Direction.output]);
  }
}

// Control: verifies that the plugin is active.
class UnregisteredOutputControl extends Module {
  // expect: non_port_public_hardware
  final Logic result = Logic();
}
