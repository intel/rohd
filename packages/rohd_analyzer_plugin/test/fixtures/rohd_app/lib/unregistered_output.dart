// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// unregistered_output.dart
// Public output that is not registered as a port on the current module.
//
// 2026 December 7
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';

class UnregisteredOutput extends Module {
  // expect: non_port_public_hardware
  final Logic result = Logic();

  UnregisteredOutput(Logic source) {
    source = addInput('source', source, width: source.width);
    result <= source;
  }
}
