#!/usr/bin/env bash
# Copyright (C) 2026 Intel Corporation
# SPDX-License-Identifier: BSD-3-Clause

set -euo pipefail

if [[ $# -ne 3 ]]; then
  echo "Usage: $0 <dart> <target-architecture> <bundle-lib-directory>" >&2
  exit 2
fi

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
package="$("$1" "$root/scripts/resolve_package_root.dart" \
  "$root/../.dart_tool/package_config.json" dart_wellen)"
installer="$package/tool/native_artifacts.py"

if [[ ! -f "$installer" ]]; then
  echo "warning: The selected dart_wellen package has no native artifact installer; no Wellen library will be bundled." >&2
  echo "Select a prepared dart_wellen package or provide DART_WELLEN_LIBRARY at runtime." >&2
  exit 0
fi

case "$2" in
  x86_64|amd64) platform=linux-x64 ;;
  *)
    echo "error: The dart_wellen native bundle does not support Linux architecture '$2'." >&2
    exit 1
    ;;
esac

python3 "$installer" stage --platform "$platform" --destination "$3"
