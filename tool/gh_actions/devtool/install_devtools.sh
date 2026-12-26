#!/bin/bash

# Copyright (C) 2024-2026 Intel Corporation
# SPDX-License-Identifier: BSD-3-Clause
#
# install_devtools.sh
# Build the ROHD DevTools extension web artifact:
#   packages/rohd_live_debugger/extension/devtools/ – DevTools extension
#
# Usage (from repo root):
#   bash tool/gh_actions/devtool/install_devtools.sh
#
# 2024 January 03
# Author: Yao Jing Quek <yao.jing.quek@intel.com>

set -euo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
exec dart "$repo_root/rohd_devtools_extension/tool/devtools_web.dart" devtools-package "$@"
