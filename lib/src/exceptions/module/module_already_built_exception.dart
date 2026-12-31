// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// module_already_built_exception.dart
// Definition for exception when a built module would be changed
//
// 2026 December 29
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';

/// An [Exception] thrown when something would change the design of a [Module]
/// which has already been built.
///
/// [Module.build] fixes the design: simulation and generated outputs rely on
/// what was there when it was called. A different design needs to be
/// constructed and built again.
class ModuleAlreadyBuiltException extends RohdException {
  /// Constructs a new [Exception] for when [attempted] would have changed the
  /// already built [module].
  ModuleAlreadyBuiltException(Module module, String attempted)
      : super('Module $module has already been built, so its design cannot be'
            ' changed: $attempted.'
            ' Make all connections before calling build(), or construct and'
            ' build the design again.');
}
