// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// systemc_test_utils.dart
// Shared SystemC test-environment helpers.
//
// 2026 November 2
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:io';

import 'package:rohd/src/utilities/systemc_toolchain.dart';

/// Whether this process must fail when SystemC is unavailable.
bool get systemCIsRequired =>
    Platform.environment['ROHD_REQUIRE_SYSTEMC'] == '1';

/// Whether the SystemC comparison utilities can find a supported installation.
bool get hasSystemCInstallation => SystemCToolchain.find() != null;

/// A test `skip` value for integration tests that need a real SystemC runtime.
///
/// CI sets `ROHD_REQUIRE_SYSTEMC=1`, so a missing installation remains a
/// failure there instead of silently skipping coverage.
bool get systemCIntegrationSkip =>
    !hasSystemCInstallation && !systemCIsRequired;

/// Whether this process must fail when the Intel Compiler for SystemC is
/// unavailable.
bool get icscIsRequired => Platform.environment['ROHD_REQUIRE_ICSC'] == '1';

/// The Intel Compiler for SystemC installation named by `ICSC_HOME`, or null
/// when it is unset or names no installation, such as one not yet built by
/// `tool/gh_actions/install_icsc.sh`.
String? get icscHome {
  final home = Platform.environment['ICSC_HOME'];
  if (home == null || home.isEmpty) {
    return null;
  }
  final hasSystemC = File('$home/include/systemc.h').existsSync();
  final hasSvc = ['lib', 'lib64']
      .any((lib) => File('$home/$lib/cmake/SVC/SVCConfig.cmake').existsSync());
  return hasSystemC && hasSvc ? home : null;
}

/// A test `skip` value for tests that need the Intel Compiler for SystemC.
///
/// Set `ROHD_REQUIRE_ICSC=1` to make a missing installation a failure.
Object get icscSkip => icscHome != null || icscIsRequired
    ? false
    : 'Set ICSC_HOME to an Intel Compiler for SystemC installation '
        '(tool/gh_actions/install_icsc.sh) to enable Intel synthesis';
