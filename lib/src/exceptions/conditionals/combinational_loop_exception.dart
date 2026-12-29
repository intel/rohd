// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// combinational_loop_exception.dart
// An exception thrown when combinational logic does not settle.
//
// 2026 December 29
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/src/exceptions/rohd_exception.dart';

/// An exception that is thrown when a loop through `Combinational` blocks keeps
/// changing instead of settling on a value.
class CombinationalLoopException extends RohdException {
  /// Creates a [CombinationalLoopException] detected at [block].
  CombinationalLoopException(String block)
      : super('Combinational logic did not settle, which indicates an'
            ' oscillating loop through $block.');
}
