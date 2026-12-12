// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// cyclic_port_aliases.dart
// Cyclic source assignments must not cause recursive analyzer traversal.
//
// 2026 December 7
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';

class CyclicPortAliases extends Module {
  late Logic first;
  late Logic second;

  CyclicPortAliases(Logic signal) {
    first = second;
    second = first;
    second = addInput('signal', signal);
  }
}

// Control: verifies that the plugin is active.
class UnregisteredOutputControl extends Module {
  // expect: non_port_public_hardware
  final Logic result = Logic();
}
