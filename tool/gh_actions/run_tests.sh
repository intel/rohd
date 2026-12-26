#!/bin/bash

# Copyright (C) 2022-2026 Intel Corporation
# SPDX-License-Identifier: BSD-3-Clause
#
# run_tests.sh
# GitHub Actions compatibility entry point for the Dart test runner.
#
# Usage: tool/gh_actions/run_tests.sh [all|vm|node]
# Defaults to both platforms; CI selects one platform per job.
#
# 2022 October 10
# Author: Chykon

set -euo pipefail

readonly SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
exec dart "$SCRIPT_DIR/../run_tests.dart" "$@"
