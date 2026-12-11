// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// cascaded_output.dart
// An unregistered public signal initialized with a cascaded drive.
//
// 2026 December 7
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';

class CascadedOutput extends Module {
  // expect: non_port_public_hardware
  late final Logic reservedInternal;

  CascadedOutput(Logic input) {
    reservedInternal = Logic(name: 'resv', width: 8, naming: Naming.reserved)
      ..gets(input);
  }
}
