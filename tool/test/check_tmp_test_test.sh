#!/bin/bash

# Copyright (C) 2026 Intel Corporation
# SPDX-License-Identifier: BSD-3-Clause
#
# check_tmp_test_test.sh
# Test the temporary-output guard with absent/empty directories and leftovers.
# The wrapper runs real Dart against temporary fixtures, not the repository.
#
# Usage (from repo root):
#   bash tool/test/check_tmp_test_test.sh
#
# 2026 September 18
# Author: Max Korbel <max.korbel@intel.com>

set -euo pipefail

readonly SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
readonly REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
readonly FIXTURE="$(mktemp -d)"
trap 'rm -rf "$FIXTURE"' EXIT
cd "$FIXTURE"

passed=0
run_case() {
  local expected="$1"
  local message="$2"
  local status=0
  bash "$REPO_ROOT/tool/gh_actions/check_tmp_test.sh" > "$FIXTURE/output" 2>&1 || status=$?
  if [[ "$status" -ne "$expected" ]] || ! grep -Fq "$message" "$FIXTURE/output"; then
    cat "$FIXTURE/output"
    echo "Expected exit $expected and '$message', got exit $status." >&2
    exit 1
  fi
  passed=$((passed + 1))
}

readonly SUCCESS='Temporary test files check passed.'
run_case 0 "$SUCCESS"
[[ ! -e tmp_test ]]

touch leftover.vcd
run_case 1 'VCD files found in the root directory'
rm leftover.vcd

mkdir leftover.vcd
run_case 1 'VCD files found in the root directory'
rmdir leftover.vcd

mkdir tmp_test
run_case 0 "$SUCCESS"
mkdir tmp_test/pch
touch tmp_test/pch/systemc.h.gch
run_case 0 "$SUCCESS"
touch tmp_test/output.txt
run_case 1 'output.txt'
rm tmp_test/output.txt tmp_test/pch/systemc.h.gch
rmdir tmp_test/pch
touch leftover.vcd
run_case 1 'VCD files found in the root directory'
rm leftover.vcd

touch tmp_test/output.txt
run_case 1 'output.txt'
[[ -f tmp_test/output.txt ]]
rm tmp_test/output.txt
touch tmp_test/.hidden
run_case 1 '.hidden'
rm tmp_test/.hidden
mkdir tmp_test/nested
run_case 1 'nested'
rmdir tmp_test/nested tmp_test

touch tmp_test
run_case 1 'tmp_test" is not a directory'
rm tmp_test
ln -s missing-directory tmp_test
run_case 1 'tmp_test" is not a directory'
rm tmp_test
mkdir target
ln -s target tmp_test
run_case 1 'tmp_test" is not a directory'

echo "$passed temporary-output guard checks passed in isolated fixtures."