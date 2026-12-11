#!/usr/bin/env bash
# Copyright (C) 2026 Intel Corporation
# SPDX-License-Identifier: BSD-3-Clause

set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
config="$root/../.dart_tool/package_config.json"
: "${FLUTTER_ROOT:?Xcode must specify the Flutter SDK}"
package="$("$FLUTTER_ROOT/bin/dart" "$root/scripts/resolve_package_root.dart" "$config" dart_wellen)"
installer="$package/tool/native_artifacts.py"
if [[ ! -f "$installer" ]]; then
  echo "error: The selected dart_wellen package lacks the native artifact installer: $installer" >&2
  echo "Select a prepared dart_wellen package with macOS native artifacts." >&2
  exit 1
fi

: "${ARCHS:?Xcode must specify the target architectures}"
: "${TARGET_BUILD_DIR:?Xcode must specify the build directory}"
: "${FRAMEWORKS_FOLDER_PATH:?Xcode must specify the frameworks directory}"
temporary="$(mktemp -d "${TMPDIR:-/tmp}/devtools-wellen.XXXXXXXX")"
trap 'rm -rf "$temporary"' EXIT

libraries=()
read -r -a architectures <<< "$ARCHS"
for arch in "${architectures[@]}"; do
  case "$arch" in
    arm64|x86_64) ;;
    *) echo "error: Unsupported macOS architecture: $arch" >&2; exit 1 ;;
  esac
  platform="macos-$arch"
  [[ "$arch" != x86_64 ]] || platform=macos-x64
  python3 "$installer" stage --platform "$platform" --destination "$temporary/$arch"
  library="$temporary/$arch/libwellen_bridge.dylib"
  /usr/bin/lipo "$library" -verify_arch "$arch"
  libraries+=("$library")
done
if [[ ${#libraries[@]} -eq 0 ]]; then
  echo "error: No macOS architectures selected for the Wellen bridge." >&2
  exit 1
fi

destination="$TARGET_BUILD_DIR/$FRAMEWORKS_FOLDER_PATH"
mkdir -p "$destination"
if [[ ${#libraries[@]} -eq 1 ]]; then
  cp "${libraries[0]}" "$destination/libwellen_bridge.dylib"
else
  /usr/bin/lipo -create "${libraries[@]}" -output "$destination/libwellen_bridge.dylib"
fi
if [[ "${CODE_SIGNING_ALLOWED:-YES}" != NO ]]; then
  /usr/bin/codesign --force --sign "${EXPANDED_CODE_SIGN_IDENTITY:--}" \
    --timestamp=none "$destination/libwellen_bridge.dylib"
fi
