// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// unregistered_input.dart
// Public input that is not registered as a port on the current module.
//
// 2026 December 7
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';

class UnregisteredInput extends Module {
  // expect: non_port_public_hardware
  late final Logic signal;

  UnregisteredInput(Logic signal) {
    this.signal = signal;
  }
}
