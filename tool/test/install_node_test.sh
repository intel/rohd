#!/usr/bin/env bash
# Copyright (C) 2026 Intel Corporation
# SPDX-License-Identifier: BSD-3-Clause
#
# install_node_test.sh
# Tests Node.js installation on macOS and Debian/Ubuntu using stubs.
#
# 2026 December 6
# Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

set -euo pipefail

readonly REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
readonly FIXTURE="$(mktemp -d)"
trap 'rm -f "$FIXTURE/bin/uname" "$FIXTURE/bin/brew" "$FIXTURE/bin/sudo" "$FIXTURE/bin/curl" "$FIXTURE/missing/uname" "$FIXTURE/install.log" "$FIXTURE/output"; rmdir "$FIXTURE/bin" "$FIXTURE/missing" "$FIXTURE"' EXIT
export INSTALL_LOG="$FIXTURE/install.log"
mkdir -p "$FIXTURE/bin" "$FIXTURE/missing"

cat > "$FIXTURE/bin/uname" <<'EOF'
#!/bin/bash
printf '%s\n' "$TEST_OS"
EOF
cp "$FIXTURE/bin/uname" "$FIXTURE/missing/uname"

cat > "$FIXTURE/bin/brew" <<'EOF'
#!/bin/bash
printf 'brew|%s\n' "$*" >> "$INSTALL_LOG"
if [[ "$1" == install ]]; then
  exit "${BREW_STATUS:-0}"
fi
EOF

cat > "$FIXTURE/bin/sudo" <<'EOF'
#!/bin/bash
printf 'sudo|%s\n' "$*" >> "$INSTALL_LOG"
if [[ "$1" == tee ]]; then
  IFS= read -r source
  printf 'source|%s\n' "$source" >> "$INSTALL_LOG"
fi
EOF

cat > "$FIXTURE/bin/curl" <<'EOF'
#!/bin/bash
printf 'curl|%s\n' "$*" >> "$INSTALL_LOG"
EOF

chmod +x "$FIXTURE/bin/uname" "$FIXTURE/bin/brew" \
  "$FIXTURE/bin/sudo" "$FIXTURE/bin/curl" "$FIXTURE/missing/uname"

export TEST_OS=Darwin
PATH="$FIXTURE/bin:/usr/bin:/bin" /bin/bash "$REPO_ROOT/tool/gh_actions/install_node.sh" > "$FIXTURE/output"
[[ "$(cat "$INSTALL_LOG")" == 'brew|install node@24' ]]
grep -Fq 'export PATH="$(brew --prefix node@24)/bin:$PATH"' "$FIXTURE/output"

: > "$INSTALL_LOG"
if PATH="$FIXTURE/missing" /bin/bash "$REPO_ROOT/tool/gh_actions/install_node.sh" > "$FIXTURE/output" 2>&1; then
  echo 'Expected missing Homebrew to fail.' >&2
  exit 1
fi
grep -Fq 'Homebrew is required' "$FIXTURE/output"

if BREW_STATUS=7 PATH="$FIXTURE/bin:/usr/bin:/bin" /bin/bash "$REPO_ROOT/tool/gh_actions/install_node.sh" > "$FIXTURE/output" 2>&1; then
  echo 'Expected Homebrew installation failure to propagate.' >&2
  exit 1
fi
if grep -Fq 'To use Node.js' "$FIXTURE/output"; then
  echo 'Installation failure must not print success instructions.' >&2
  exit 1
fi

: > "$INSTALL_LOG"
export TEST_OS=Linux
PATH="$FIXTURE/bin:/usr/bin:/bin" /bin/bash "$REPO_ROOT/tool/gh_actions/install_node.sh" > "$FIXTURE/output"
[[ "$(grep -Fxc 'sudo|apt-get update' "$INSTALL_LOG")" == 2 ]]
grep -Fxq 'sudo|apt-get install -y ca-certificates curl gnupg' "$INSTALL_LOG"
grep -Fxq 'curl|-fsSL https://deb.nodesource.com/gpgkey/nodesource-repo.gpg.key' "$INSTALL_LOG"
grep -Fxq 'sudo|gpg --dearmor -o /etc/apt/keyrings/nodesource.gpg' "$INSTALL_LOG"
grep -Fxq 'sudo|tee /etc/apt/sources.list.d/nodesource.list' "$INSTALL_LOG"
grep -Fxq 'source|deb [signed-by=/etc/apt/keyrings/nodesource.gpg] https://deb.nodesource.com/node_24.x nodistro main' "$INSTALL_LOG"
grep -Fxq 'sudo|apt-get install nodejs -y' "$INSTALL_LOG"

export TEST_OS=Unsupported
if PATH="$FIXTURE/bin:/usr/bin:/bin" /bin/bash "$REPO_ROOT/tool/gh_actions/install_node.sh" > "$FIXTURE/output" 2>&1; then
  echo 'Expected an unsupported OS to fail.' >&2
  exit 1
fi
grep -Fq 'supported on macOS and Debian/Ubuntu' "$FIXTURE/output"

echo 'Node.js installer checks passed.'
