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
