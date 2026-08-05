#!/bin/bash

# Copyright (C) 2026 Intel Corporation
# SPDX-License-Identifier: BSD-3-Clause
#
# view_coverage.sh
# Serves the generated coverage report locally.
#
# 2026 August 5
# Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

if [ ! -d coverage/html ]; then
	"${SCRIPT_DIR}/coverage/generate_coverage.sh"
fi

cd coverage/html
python3 -m http.server 8000 --bind 127.0.0.1
