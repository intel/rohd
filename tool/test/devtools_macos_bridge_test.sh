#!/usr/bin/env bash
# Copyright (C) 2026 Intel Corporation
# SPDX-License-Identifier: BSD-3-Clause

set -euo pipefail

repo="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
fixture="$(mktemp -d)"
trap 'rm -rf "$fixture"' EXIT
mkdir -p "$fixture/extension/scripts" "$fixture/flutter/bin" "$fixture/package/tool"
cp "$repo/rohd_devtools_extension/scripts/stage_macos_bridge.sh" "$fixture/extension/scripts/"
cat > "$fixture/flutter/bin/dart" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$TEST_PACKAGE"
EOF
chmod +x "$fixture/flutter/bin/dart"
export FLUTTER_ROOT="$fixture/flutter" TEST_PACKAGE="$fixture/package"
export TARGET_BUILD_DIR="$fixture/build" FRAMEWORKS_FOLDER_PATH="app/Contents/Frameworks"
export ARCHS=arm64 CODE_SIGNING_ALLOWED=NO
script="$fixture/extension/scripts/stage_macos_bridge.sh"

if bash "$script" >"$fixture/output" 2>&1; then
  echo "Missing native installer unexpectedly succeeded" >&2
  exit 1
fi
grep -Fq 'lacks the native artifact installer' "$fixture/output"

cat > "$fixture/package/tool/native_artifacts.py" <<'EOF'
import os
from pathlib import Path
import shutil
import sys

assert sys.argv[1:4] == ['stage', '--platform', os.environ['EXPECTED_PLATFORM']]
assert sys.argv[4] == '--destination'
destination = Path(sys.argv[5])
destination.mkdir(parents=True, exist_ok=True)
shutil.copyfile(os.environ['TEST_LIBRARY'], destination / 'libwellen_bridge.dylib')
EOF

if ARCHS=unsupported bash "$script" >"$fixture/output" 2>&1; then
  echo "Unsupported architecture unexpectedly succeeded" >&2
  exit 1
fi
grep -Fq 'Unsupported macOS architecture' "$fixture/output"

if [[ "$(uname -s)" == Darwin ]]; then
  export ARCHS="$(uname -m)"
  case "$ARCHS" in
    arm64) export EXPECTED_PLATFORM=macos-arm64 ;;
    x86_64) export EXPECTED_PLATFORM=macos-x64 ;;
    *) echo "Unsupported test architecture: $ARCHS" >&2; exit 1 ;;
  esac
  export TEST_LIBRARY="$fixture/libwellen_bridge.dylib"
  printf 'int bridge_test(void) { return 0; }\n' |
    clang -dynamiclib -x c - -o "$TEST_LIBRARY"
  bash "$script"
  cmp "$TEST_LIBRARY" "$TARGET_BUILD_DIR/$FRAMEWORKS_FOLDER_PATH/libwellen_bridge.dylib"
fi
echo "macOS bridge staging tests passed."
