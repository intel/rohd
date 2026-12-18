#!/usr/bin/env bash

# Copyright (C) 2026 Intel Corporation
# SPDX-License-Identifier: BSD-3-Clause
#
# Builds the standalone ROHD DevTools application for static hosting.
#
# Usage:
#   tool/gh_actions/build_app.sh [base-href]

set -euo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
args=(deploy-web)
if [[ -n "${1:-}" ]]; then
  args+=("--base-href=$1")
fi
exec dart "$repo_root/rohd_devtools_extension/tool/devtools_web.dart" "${args[@]}"
