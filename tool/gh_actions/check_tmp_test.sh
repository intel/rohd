#!/bin/bash

# Copyright (C) 2022-2026 Intel Corporation
# SPDX-License-Identifier: BSD-3-Clause
#
# check_tmp_test.sh
# GitHub Actions compatibility entry point for the Dart artifact check.
#
# 2022 October 12
# Author: Chykon

set -euo pipefail

readonly SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
exec dart "$SCRIPT_DIR/check_tmp_test.dart" "$@"
