// Copyright (C) 2021-2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// web.dart
// Utilities for running ROHD safely on the web or in JavaScript.
//
// 2023 December 8
// Author: Max Korbel <max.korbel@intel.com>

import 'dart:math';

import 'package:rohd/rohd.dart';

/// Whether Dart is compiled to run on the web, including WebAssembly.
// ignore: do_not_use_environment
const bool kIsWeb = bool.fromEnvironment('dart.library.js_interop');

/// Whether Dart is compiled to JavaScript rather than WebAssembly.
///
/// JavaScript's integer operations affect how [LogicValue] stores values.
// ignore: do_not_use_environment
const bool kIsJs = bool.fromEnvironment('dart.library.js_util');

/// The number of bits in an int.
// ignore: constant_identifier_names
const int INT_BITS = kIsJs ? 32 : 64;

/// Calculates the `int` result of `1 << shamt` in a safe way considering
/// whether it is run in JavaScript or native Dart.
///
/// In JavaScript, the shift amount is `&`ed with `0x1f`, so `1 << 32 == 0`.
int oneSllBy(int shamt) {
  if (kIsJs) {
    // VM coverage cannot merge this JS-runtime-only branch reliably even when
    // a supplemental dart.library.js_util run is collected.
    // coverage:ignore-start
    assert(shamt <= 52, 'Loss of precision in JavaScript beyond 53 bits.');
    return pow(2, shamt) as int;
    // coverage:ignore-end
  } else {
    return 1 << shamt;
  }
}
