// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// generated_structure_outputs.dart
// A generated list of structures not registered as typed outputs.
//
// 2026 December 7
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';

class GeneratedStructureOutputs extends Module {
  // expect: non_port_public_hardware
  final List<LogicStructure> values = List.generate(
    4,
    (index) => LogicStructure([Logic()], name: 'value_$index'),
  );

  GeneratedStructureOutputs() {
    values[0] <= LogicStructure([Logic()]);
  }
}
