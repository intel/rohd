#!/bin/bash

# Copyright (C) 2023-2026 Intel Corporation
# SPDX-License-Identifier: BSD-3-Clause
#
# install_node.sh
# Install Node.js 24 on macOS or Debian/Ubuntu.
#
# 2023 December 12
# Author: Max Korbel <max.korbel@intel.com>


set -euo pipefail

case "$(uname -s)" in
  Darwin)
    if ! command -v brew >/dev/null 2>&1; then
      echo 'Homebrew is required to install Node.js on macOS: https://brew.sh/' >&2
      exit 1
    fi
    brew install node@24
    printf '%s\n' 'To use Node.js 24 in this shell, run:'
    printf '%s\n' '  export PATH="$(brew --prefix node@24)/bin:$PATH"'
    ;;
  Linux)
    # Based on https://deb.nodesource.com/ to get a recent version of Node.
    sudo apt-get update && sudo apt-get install -y ca-certificates curl gnupg
    curl -fsSL https://deb.nodesource.com/gpgkey/nodesource-repo.gpg.key | sudo gpg --dearmor -o /etc/apt/keyrings/nodesource.gpg
    NODE_MAJOR=24
    echo "deb [signed-by=/etc/apt/keyrings/nodesource.gpg] https://deb.nodesource.com/node_$NODE_MAJOR.x nodistro main" | sudo tee /etc/apt/sources.list.d/nodesource.list
    sudo apt-get update && sudo apt-get install nodejs -y
    ;;
  *)
    echo 'Node.js installation is supported on macOS and Debian/Ubuntu Linux.' >&2
    exit 1
    ;;
esac