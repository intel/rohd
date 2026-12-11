// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// constant_alias.dart
// Constant-generated hardware does not require a module input port.
//
// 2026 December 7
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';

class ConstantAlias extends Module {
  late final Const constant = Const(0);
  late final Logic alias = constant.named('alias');

  ConstantAlias() {
    addOutput('out') <= alias;
  }
}

// Control: verifies that the plugin is active.
class UnregisteredOutputControl extends Module {
  // expect: non_port_public_hardware
  final Logic result = Logic();
}
