#!/bin/bash

# Copyright (C) 2026 Intel Corporation
# SPDX-License-Identifier: BSD-3-Clause
#
# install_verilator.sh
# GitHub Actions step: Install Verilator.
#
# 2026 September 9
# Author: Max Korbel <max.korbel@intel.com>

set -euo pipefail

if [ "$(uname -s)" = Darwin ]; then
  if ! command -v brew >/dev/null 2>&1; then
    echo 'Homebrew is required to install Verilator on macOS: https://brew.sh/' >&2
    exit 1
  fi
  brew install verilator
else
  sudo -n apt-get install --yes verilator build-essential
fi
verilator --version
