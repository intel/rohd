// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// internal_memory.dart
// Internal hardware that may be protected instead of exposed as a port.
//
// 2026 December 7
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';

Module createInternalMemory() => _InternalMemory();

class _InternalMemory extends Module {
  _InternalMemory() {
    memory = <Logic>[];
    memory.add(Logic());
  }

  // expect: non_port_public_hardware
  late final List<Logic> memory;
}
