// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// registered_output_list.dart
// A public getter backed by individually registered output ports.
//
// 2026 December 7
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';

class RegisteredOutputList extends Module {
  late final List<Logic> _sum;
  List<Logic> get sum => _sum;

  RegisteredOutputList() {
    _sum = <Logic>[];
    _sum.add(addOutput('sum_0'));
    _sum.add(addOutput('sum_1'));
  }
}

// Control: verifies that the plugin is active.
class UnregisteredOutputControl extends Module {
  // expect: non_port_public_hardware
  final Logic result = Logic();
}
