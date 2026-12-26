// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// rohd_test.dart
// Public test and simulator comparison APIs.
//
// 2026 December 14
// Author: Desmond A. Kirkpatrick and Copilot

/// Test utilities for comparing ROHD simulations with external backends.
library;

export 'src/utilities/simcompare.dart'
    show
        SimCompare,
        SimCompareBackend,
        SimCompareBackendResult,
        SimCompareBackendStatus,
        SimCompareReport,
        SystemCVectorExecutable,
        Vector;
