#!/usr/bin/env bash
set -euo pipefail

script_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
workspace_root="$(cd -- "$script_dir/../.." && pwd)"
cd "$script_dir/.."

run_mode="${1:-}"

usage() {
  cat <<'USAGE'
Usage: scripts/devtools_run.sh <run-mode>

Dependency sources are selected separately with
tool/devtools/devtools_dev_mode.sh.
This command runs using the currently generated dependency configuration.

Run modes:
  web-debug
  web-release
  linux-debug
  linux-release
  macos-debug
  macos-release
USAGE
}

case "$run_mode" in
  web-debug|web-release|linux-debug|linux-release|macos-debug|macos-release) ;;
  -h|--help|help)
    usage
    exit 0
    ;;
  *)
    usage >&2
    exit 2
    ;;
esac

case "$run_mode" in
  web-debug|web-release)
    cd "$workspace_root"
    mode="$run_mode"
    [[ "$mode" != web-release ]] || mode=js
    exec dart rohd_devtools_extension/tool/devtools_web.dart "$mode"
    ;;
esac

(cd "$workspace_root" && flutter pub get)

case "$run_mode" in
  linux-debug)
    make assets/.staged
    flutter run -d linux lib/main_standalone.dart
    ;;
  linux-release)
    make assets/.staged
    flutter run --release -d linux lib/main_standalone.dart
    ;;
  macos-debug)
    make macos-run-debug
    ;;
  macos-release)
    make macos-run-release
    ;;
esac