#!/bin/bash

# Copyright (C) 2026 Intel Corporation
# SPDX-License-Identifier: BSD-3-Clause
#
# test_devtools_install.sh
# Smoke-test DevTools discovery of the installed ROHD DevTools extension.
#
# Usage (from repo root, after install_devtools.sh):
#   bash tool/gh_actions/devtool/test_devtools_install.sh [package-root|extension-dir|github-tree-url]

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../../.." && pwd)"
TARGET="${1:-$REPO_ROOT/packages/rohd_live_debugger}"
if [[ $# -gt 0 ]]; then
  shift
fi
if [[ "$TARGET" != https://github.com/* ]]; then
  TARGET="$(cd "$TARGET" && pwd)"
fi
exec dart "$REPO_ROOT/rohd_devtools_extension/tool/devtools_web.dart" \
  devtools-package-check "--target=$TARGET" "$@"