#!/usr/bin/env bash
# Copyright (C) 2026 Intel Corporation
# SPDX-License-Identifier: BSD-3-Clause
#
# install_simulators_test.sh
# Tests macOS simulator installers using stubs.
#
# 2026 December 6
# Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

set -euo pipefail

readonly REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
readonly FIXTURE="$(mktemp -d)"
trap 'rm -f "$FIXTURE/bin/uname" "$FIXTURE/bin/brew" "$FIXTURE/bin/verilator" "$FIXTURE/bin/sudo" "$FIXTURE/missing/uname" "$FIXTURE/systemc/lib/libsystemc.so" "$FIXTURE/install.log" "$FIXTURE/output"; rmdir "$FIXTURE/bin" "$FIXTURE/missing" "$FIXTURE/systemc/lib" "$FIXTURE/systemc" "$FIXTURE"' EXIT
mkdir -p "$FIXTURE/bin" "$FIXTURE/missing" "$FIXTURE/systemc/lib"
export INSTALL_LOG="$FIXTURE/install.log"

cat > "$FIXTURE/bin/uname" <<'EOF'
#!/bin/bash
echo "$TEST_OS"
EOF
cp "$FIXTURE/bin/uname" "$FIXTURE/missing/uname"
cat > "$FIXTURE/bin/brew" <<'EOF'
#!/bin/bash
printf '%s\n' "$*" >> "$INSTALL_LOG"
exit "${BREW_STATUS:-0}"
EOF
cat > "$FIXTURE/bin/verilator" <<'EOF'
#!/bin/bash
echo 'Verilator stub'
EOF
cat > "$FIXTURE/bin/sudo" <<'EOF'
#!/bin/bash
printf 'sudo %s\n' "$*" >> "$INSTALL_LOG"
EOF
chmod +x "$FIXTURE/bin/uname" "$FIXTURE/bin/brew" \
  "$FIXTURE/bin/verilator" "$FIXTURE/bin/sudo" "$FIXTURE/missing/uname"

export TEST_OS=Darwin
for tool in systemc verilator; do
  script="$REPO_ROOT/tool/gh_actions/install_$tool.sh"
  : > "$INSTALL_LOG"
  PATH="$FIXTURE/bin:/usr/bin:/bin" /bin/bash "$script" > "$FIXTURE/output"
  grep -Fxq "install $tool" "$INSTALL_LOG"
  if PATH="$FIXTURE/missing" /bin/bash "$script" > "$FIXTURE/output" 2>&1; then
    echo "Expected $tool installer to fail without Homebrew." >&2
    exit 1
  fi
  grep -Fq 'Homebrew is required' "$FIXTURE/output"
  if BREW_STATUS=7 PATH="$FIXTURE/bin:/usr/bin:/bin" /bin/bash "$script" > "$FIXTURE/output" 2>&1; then
    echo "Expected $tool installer to propagate Homebrew failure." >&2
    exit 1
  fi
done

export TEST_OS=Linux
: > "$INSTALL_LOG"
PATH="$FIXTURE/bin:/usr/bin:/bin" /bin/bash "$REPO_ROOT/tool/gh_actions/install_verilator.sh" > "$FIXTURE/output"
grep -Fxq 'sudo -n apt-get install --yes verilator build-essential' "$INSTALL_LOG"
: > "$FIXTURE/systemc/lib/libsystemc.so"
SYSTEMC_INSTALL_PREFIX="$FIXTURE/systemc" PATH="$FIXTURE/bin:/usr/bin:/bin" \
  /bin/bash "$REPO_ROOT/tool/gh_actions/install_systemc.sh" > "$FIXTURE/output"
grep -Fq 'skipping build' "$FIXTURE/output"

echo 'Simulator installer checks passed.'
