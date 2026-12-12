// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// registered_input.dart
// Public input backed by a port on the current module.
//
// 2026 December 7
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';

class RegisteredInput extends Module {
  late final Logic signal;

  RegisteredInput(Logic source) {
    signal = addInput('signal', source, width: source.width);
  }
}

// This control verifies that the plugin is active when this file runs alone.
class UnregisteredInputControl extends Module {
  // expect: non_port_public_hardware
  late final Logic signal;

  UnregisteredInputControl(Logic source) {
    signal = source;
  }
}
