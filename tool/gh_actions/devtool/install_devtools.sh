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

DEST="../packages/rohd_live_debugger/extension/devtools"

web_build_args=(--pwa-strategy=none --release --no-tree-shake-icons)
case "${DEVTOOLS_EXTENSION_WASM:-0}" in
  0) ;;
  1) web_build_args+=(--wasm) ;;
  *)
    echo "DEVTOOLS_EXTENSION_WASM must be 0 or 1." >&2
    exit 2
    ;;
esac

bash tool/gh_actions/write_local_package_overrides.sh

# ═══════════════════════════════════════════════════════════════════════
#  Build starts here
# ═══════════════════════════════════════════════════════════════════════

flutter pub get

cd rohd_devtools_extension

dart run tool/verify_local_package_resolution.dart
make web/dart_wellen

echo ""
echo "════════════════════════════════════════════════════════════"
echo "  Building DevTools extension..."
echo "════════════════════════════════════════════════════════════"

flutter build web "${web_build_args[@]}"

rm -rf build/web/dart_wellen
cp -R web/dart_wellen build/web/

required_web_artifacts=(
  build/web/canvaskit/canvaskit.js
  build/web/canvaskit/canvaskit.wasm
  build/web/dart_wellen/wellen_bridge.js
  build/web/dart_wellen/wellen_bridge_bg.wasm
  build/web/main.dart.js
)
if [[ "${DEVTOOLS_EXTENSION_WASM:-0}" == 1 ]]; then
  required_web_artifacts+=(build/web/main.dart.wasm)
fi
for required_web_artifact in "${required_web_artifacts[@]}"; do
  if [[ ! -f "$required_web_artifact" ]]; then
    echo "  Expected web artifact was not generated: $required_web_artifact"
    exit 1
  fi
done

chmod 0755 build/web/canvaskit/canvaskit.js build/web/canvaskit/canvaskit.wasm

# DevTools server serves the extension iframe from $DEST/build/.
rm -rf "$DEST/build"
mkdir -p "$DEST/build"
cp -R build/web/. "$DEST/build/"
rm -f "$DEST/build/manifest.json" "$DEST/build/flutter_service_worker.js"

# Ensure config.yaml exists at $DEST/ (build_and_copy does not generate it).
if [ ! -f "$DEST/config.yaml" ]; then
  echo "  Creating config.yaml..."
  cat > "$DEST/config.yaml" << 'CFGEOF'
name: rohd_live_debugger
issueTracker: https://github.com/intel/rohd/issues
version: 0.1.2
materialIconCodePoint: '0xe1c5'
requiresConnection: false
CFGEOF
fi

# Inject a redirect as the very first <script> in <head>.
# When loaded outside a DevTools iframe, open the hosted standalone debugger.
echo "  Injecting head-of-page redirect for non-iframe access..."
if ! grep -Fq '<head>' "$DEST/build/index.html"; then
  echo "  Expected <head> in $DEST/build/index.html" >&2
  exit 1
fi
index_tmp="$(mktemp "$DEST/build/index.html.XXXXXX")"
trap 'rm -f "$index_tmp"' EXIT
sed 's|<head>|<head><script>if(window.parent===window){window.location.replace("https://intel.github.io/rohd/rohd-live-debugger/")}</script>|' \
  "$DEST/build/index.html" > "$index_tmp"
mv "$index_tmp" "$DEST/build/index.html"

echo "  Extension deployed to $DEST/ (web assets in $DEST/build/)"
