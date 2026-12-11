// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// registered_output.dart
// Public output backed by a port on the current module.
//
// 2026 December 7
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';

class RegisteredOutput extends Module {
  Logic get result => output('result');

  RegisteredOutput(Logic source) {
    source = addInput('source', source, width: source.width);
    addOutput('result', width: source.width) <= source;
  }
}

// This control verifies that the plugin is active when this file runs alone.
class UnregisteredOutputControl extends Module {
  // expect: non_port_public_hardware
  final Logic result = Logic();
}
