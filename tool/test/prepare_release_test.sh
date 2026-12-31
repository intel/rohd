#!/bin/bash

# Copyright (C) 2026 Intel Corporation
# SPDX-License-Identifier: BSD-3-Clause
#
# prepare_release_test.sh
# Test preparation defaults, optional test suites, versions, and package guards.
# Uses disposable local Git repositories and stubbed check/publication commands.
# Only the metadata and temporary-output helpers run on real Dart. Commits and
# artifact installation are confined to temporary test repositories.
#
# Usage (after installing the root package's dependencies):
#   bash tool/test/prepare_release_test.sh
#
# 2026 September 18
# Author: Max Korbel <max.korbel@intel.com>

set -euo pipefail

readonly SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
readonly REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
readonly FIXTURE="$(mktemp -d)"
readonly UPSTREAM="$FIXTURE/upstream"
readonly RELEASE="$FIXTURE/release"
trap 'rm -rf "$FIXTURE"' EXIT

export GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL=/dev/null GIT_ALLOW_PROTOCOL=file
export GIT_AUTHOR_NAME='Release Test' GIT_AUTHOR_EMAIL='release-test@example.invalid'
export GIT_COMMITTER_NAME="$GIT_AUTHOR_NAME" GIT_COMMITTER_EMAIL="$GIT_AUTHOR_EMAIL"
export SDK_LOG="$FIXTURE/sdk.log" STAGE_LOG="$FIXTURE/stages.log"
export REAL_DART="$(command -v dart)" PACKAGE_CONFIG="$REPO_ROOT/.dart_tool/package_config.json"
if [[ -x "$(dirname "$REAL_DART")/cache/dart-sdk/bin/dart" ]]; then
  REAL_DART="$(dirname "$REAL_DART")/cache/dart-sdk/bin/dart"
fi
export METADATA_SCRIPT="$RELEASE/tool/release/prepare_release_metadata.dart"
export TEMP_CHECK_SCRIPT="$RELEASE/tool/gh_actions/check_tmp_test.dart"

mkdir -p "$FIXTURE/bin" "$UPSTREAM/tool/release" "$UPSTREAM/tool/gh_actions/devtool" \
  "$UPSTREAM/lib/src/utilities" "$UPSTREAM/packages/rohd_live_debugger/extension/devtools" \
  "$UPSTREAM/rohd_devtools_extension"
for executable in awk bash cat cmp cp dirname find git grep mkdir mktemp mv rm rmdir sed tar; do
  ln -s "$(command -v "$executable")" "$FIXTURE/bin/$executable"
done
printf '%s\n' \
  '#!/bin/bash' \
  'if [[ "$#" -ge 2 && "$1" == run && "$2" == "$METADATA_SCRIPT" ]]; then' \
  '  shift' \
  '  exec "$REAL_DART" "--packages=$PACKAGE_CONFIG" "$@"' \
  'fi' \
  'if [[ "$#" -eq 1 && "$1" -ef "$TEMP_CHECK_SCRIPT" ]]; then' \
  '  exec "$REAL_DART" "$@"' \
  'fi' \
  'printf "%s|%s|%s\n" "${0##*/}" "$PWD" "$*" >> "$SDK_LOG"' \
  'case "$*" in' \
  '  "pub publish --dry-run") printf "dry-run\n" >> "$STAGE_LOG" ;;' \
  '  "pub get"|"format --output=none --set-exit-if-changed ."|"analyze --fatal-infos"|"test")' \
  '    if [[ "${FAIL_PACKAGE:-}" == "${PWD##*/}" && "${FAIL_COMMAND:-}" == "$*" ]]; then' \
  '      echo "Simulated check failure: $*" >&2' \
  '      exit 71' \
  '    fi ;;' \
  '  *) exit 99 ;;' \
  'esac' > "$FIXTURE/bin/dart"
chmod +x "$FIXTURE/bin/dart"
ln -s dart "$FIXTURE/bin/flutter"
printf '#!/bin/bash\nexit 0\n' > "$FIXTURE/bin/fake-pana"
chmod +x "$FIXTURE/bin/fake-pana"
ln -s fake-pana "$FIXTURE/bin/pana"

cp "$REPO_ROOT/tool/release/prepare_release.sh" \
  "$REPO_ROOT/tool/release/check_release.sh" \
  "$REPO_ROOT/tool/release/prepare_release_metadata.dart" \
  "$UPSTREAM/tool/release/"
cp "$REPO_ROOT/tool/gh_actions/check_tmp_test.sh" \
  "$REPO_ROOT/tool/gh_actions/check_tmp_test.dart" "$UPSTREAM/tool/gh_actions/"
cat > "$UPSTREAM/tool/gh_actions/pana_source.sh" <<'EOF'
#!/bin/bash
set -euo pipefail
[[ $# -eq 2 && -f "$1/pubspec.yaml" ]] || exit 99
cd "$1"
if [[ "${PWD##*/}" == rohd_devtools_widgets ]]; then
  [[ "$2" == flutter ]] || exit 99
else
  [[ "$2" == dart ]] || exit 99
fi
printf 'pana|%s|pana\n' "$PWD" >> "$SDK_LOG"
if [[ "${FAIL_PACKAGE:-}" == "${PWD##*/}" && "${FAIL_COMMAND:-}" == pana ]]; then
  echo 'Simulated check failure: pana' >&2
  exit 71
fi
EOF
printf '%s\n' '#!/bin/bash' \
  '[[ -f "$1/build/index.html" && -f "$1/config.yaml" ]] || exit 1' \
  'printf "smoke\n" >> "$STAGE_LOG"' \
  'exit "${SMOKE_STATUS:-0}"' > "$UPSTREAM/tool/gh_actions/devtool/test_devtools_install.sh"
printf '%s\n' '#!/bin/bash' \
  'if [[ "$#" -eq 0 ]]; then' \
  '  printf "checks\n" >> "$STAGE_LOG"' \
  'elif [[ "$#" -eq 1 && "$1" == --skip-tests ]]; then' \
  '  printf "checks-skip-tests\n" >> "$STAGE_LOG"' \
  'else exit 99; fi' \
  'exit "${ROOT_CHECK_STATUS:-0}"' > "$UPSTREAM/tool/run_checks.sh"
printf '%s\n' '#!/bin/bash' \
  '[[ "$#" -eq 1 && "$1" == /*.vsix ]] || exit 99' \
  'printf "vsix\n" >> "$STAGE_LOG"' \
  'printf "%s\n" "$1" > "$VSIX_PATH_LOG"' \
  'printf "fixture vsix\n" > "$1"' \
  'exit "${VSIX_STATUS:-0}"' > "$UPSTREAM/tool/release/package_vscode.sh"
export VSIX_PATH_LOG="$FIXTURE/vsix-path.log"
chmod +x "$UPSTREAM/tool/gh_actions/check_tmp_test.sh" \
  "$UPSTREAM/tool/gh_actions/devtool/test_devtools_install.sh" "$UPSTREAM/tool/run_checks.sh"
printf "version: '0.6.11' # release\n" > "$UPSTREAM/pubspec.yaml"
printf "static const String version = '0.0.0';\n" > "$UPSTREAM/lib/src/utilities/config.dart"
printf '## Next Release\n' > "$UPSTREAM/CHANGELOG.md"
printf 'name: rohd_live_debugger\nversion: 0.1.0\n' > "$UPSTREAM/packages/rohd_live_debugger/extension/devtools/config.yaml"
printf 'version: 0.1.0+1\n' > "$UPSTREAM/rohd_devtools_extension/pubspec.yaml"
printf 'packages/rohd_live_debugger/extension/devtools/build/\n' > "$UPSTREAM/.gitignore"
cp "$REPO_ROOT/.pubignore" "$UPSTREAM/.pubignore"
for package in rohd_hierarchy rohd_waveform rohd_devtools_widgets rohd_source_navigator rohd_live_debugger; do
  mkdir -p "$UPSTREAM/packages/$package"
  printf '## Next Release\n' > "$UPSTREAM/packages/$package/CHANGELOG.md"
done
printf 'version: 1.2.3\n' > "$UPSTREAM/packages/rohd_hierarchy/pubspec.yaml"
printf 'version: 2.3.4\n' > "$UPSTREAM/packages/rohd_waveform/pubspec.yaml"
printf 'version: 3.4.5\n' > "$UPSTREAM/packages/rohd_devtools_widgets/pubspec.yaml"
printf 'version: 4.5.6\n' > "$UPSTREAM/packages/rohd_source_navigator/pubspec.yaml"
printf 'version: 0.1.0\n' > "$UPSTREAM/packages/rohd_live_debugger/pubspec.yaml"

git init --quiet --initial-branch=main "$UPSTREAM"
git -C "$UPSTREAM" add .
git -C "$UPSTREAM" commit --quiet -m 'Fixture main'

build_artifact() {
  git -C "$UPSTREAM" checkout --quiet --detach main
  mkdir -p "$UPSTREAM/packages/rohd_live_debugger/extension/devtools/build"
  printf 'artifact payload\n' > "$UPSTREAM/packages/rohd_live_debugger/extension/devtools/build/index.html"
  git -C "$UPSTREAM" add -f packages/rohd_live_debugger/extension/devtools/build/index.html
  git -C "$UPSTREAM" commit --quiet -m 'Fixture artifact'
  git -C "$UPSTREAM" branch --force artifacts HEAD
  git -C "$UPSTREAM" checkout --quiet main
}

build_artifact
git clone --quiet --branch main "$UPSTREAM" "$RELEASE"
git -C "$RELEASE" checkout --quiet -b preparation
git -C "$RELEASE" commit --quiet --allow-empty -m 'Fixture release preparation'
mkdir -p "$RELEASE/packages/rohd_live_debugger/extension/devtools/build"
printf 'original payload\n' > "$RELEASE/packages/rohd_live_debugger/extension/devtools/build/index.html"

passed=0
run_case() {
  local expected="$1"
  local message="$2"
  shift 2
  local status=0
  : > "$SDK_LOG"
  : > "$STAGE_LOG"
  PATH="$FIXTURE/bin" PUB_CACHE="$FIXTURE/pub-cache" \
    ROHD_ARTIFACT_REPOSITORY="$UPSTREAM" ROHD_ARTIFACT_BRANCH=artifacts \
    /bin/bash "$RELEASE/tool/release/prepare_release.sh" "$@" > "$FIXTURE/output" 2>&1 || status=$?
  if [[ "$status" -ne "$expected" ]] || ! grep -Fq "$message" "$FIXTURE/output"; then
    cat "$FIXTURE/output"
    echo "Expected exit $expected and '$message', got exit $status." >&2
    exit 1
  fi
  passed=$((passed + 1))
}

assert_unchanged() {
  [[ ! -s "$SDK_LOG" ]]
  [[ "$(cat "$RELEASE/pubspec.yaml")" == "version: '0.6.11' # release" ]]
  [[ "$(cat "$RELEASE/lib/src/utilities/config.dart")" == "static const String version = '0.0.0';" ]]
  [[ "$(cat "$RELEASE/CHANGELOG.md")" == '## Next Release' ]]
  [[ "$(cat "$RELEASE/packages/rohd_live_debugger/extension/devtools/build/index.html")" == 'original payload' ]]
  [[ "$(cat "$RELEASE/packages/rohd_live_debugger/extension/devtools/config.yaml")" == $'name: rohd_live_debugger\nversion: 0.1.0' ]]
  for package in rohd_hierarchy rohd_waveform rohd_devtools_widgets rohd_source_navigator rohd_live_debugger; do
    [[ "$(cat "$RELEASE/packages/$package/CHANGELOG.md")" == '## Next Release' ]]
  done
}

expected_checks() {
  local package="$1"
  local include_tests="${2:-false}"
  local include_pana="${3:-false}"
  local sdk=dart
  if [[ "$package" == rohd_devtools_widgets ]]; then
    sdk=flutter
  fi
  local directory="$RELEASE/packages/$package"
  printf '%s|%s|%s\n' "$sdk" "$directory" 'pub get'
  printf '%s|%s|%s\n' dart "$directory" 'format --output=none --set-exit-if-changed .'
  printf '%s|%s|%s\n' "$sdk" "$directory" 'analyze --fatal-infos'
  if [[ "$include_tests" == true ]]; then
    printf '%s|%s|%s\n' "$sdk" "$directory" test
  fi
  if [[ "$include_pana" == true ]]; then
    printf 'pana|%s|pana\n' "$directory"
  fi
}

rm "$FIXTURE/bin/pana"
run_case 2 'Pana is required' --run-pana rohd_source_navigator
assert_unchanged
[[ ! -s "$STAGE_LOG" ]]
ln -s fake-pana "$FIXTURE/bin/pana"

git -C "$UPSTREAM" commit --quiet --allow-empty -m 'Fixture main advances'
readonly MAIN_COMMIT="$(git -C "$UPSTREAM" rev-parse main)"
run_case 1 'The release branch does not contain the latest upstream main.'
assert_unchanged
[[ ! -s "$STAGE_LOG" ]]

git -C "$RELEASE" merge --quiet --no-edit "$MAIN_COMMIT"
touch "$RELEASE/tmp_test"
run_case 1 'tmp_test" is not a directory' rohd
assert_unchanged
[[ ! -s "$STAGE_LOG" ]]
rm "$RELEASE/tmp_test"

run_case 1 'The DevTools artifact is stale.'
assert_unchanged
[[ ! -s "$STAGE_LOG" ]]

build_artifact
export SMOKE_STATUS=42
run_case 42 'Fetching the ROHD DevTools build'
assert_unchanged
[[ "$(cat "$STAGE_LOG")" == smoke ]]
unset SMOKE_STATUS

run_case 0 "DevTools source commit (upstream main): $MAIN_COMMIT"
[[ "$(cat "$STAGE_LOG")" == $'smoke\nchecks-skip-tests\nvsix\ndry-run\ndry-run\ndry-run\ndry-run\ndry-run\ndry-run' ]]
[[ ! -e "$(cat "$VSIX_PATH_LOG")" ]]
grep -Fq 'Test suites were not run.' "$FIXTURE/output"
grep -Fq 'Pana score gates were not run.' "$FIXTURE/output"
expected_log="$(
  for package in rohd_hierarchy rohd_waveform rohd_devtools_widgets rohd_source_navigator rohd_live_debugger; do
    expected_checks "$package"
  done
  printf 'flutter|%s|pub publish --dry-run\n' "$RELEASE"
  printf 'dart|%s|pub publish --dry-run\n' "$RELEASE/packages/rohd_hierarchy"
  printf 'dart|%s|pub publish --dry-run\n' "$RELEASE/packages/rohd_waveform"
  printf 'flutter|%s|pub publish --dry-run\n' "$RELEASE/packages/rohd_devtools_widgets"
  printf 'dart|%s|pub publish --dry-run\n' "$RELEASE/packages/rohd_source_navigator"
  printf 'dart|%s|pub publish --dry-run\n' "$RELEASE/packages/rohd_live_debugger"
)"
[[ "$(cat "$SDK_LOG")" == "$expected_log" ]]
[[ "$(cat "$RELEASE/pubspec.yaml")" == "version: '0.6.11' # release" ]]
[[ "$(cat "$RELEASE/lib/src/utilities/config.dart")" == "static const String version = '0.6.11';" ]]
[[ "$(cat "$RELEASE/CHANGELOG.md")" == '## 0.6.11' ]]
[[ "$(cat "$RELEASE/packages/rohd_live_debugger/extension/devtools/build/index.html")" == 'artifact payload' ]]
[[ "$(git -C "$RELEASE" rev-parse HEAD)" != "$MAIN_COMMIT" ]]
[[ "$(cat "$RELEASE/packages/rohd_hierarchy/CHANGELOG.md")" == '## 1.2.3' ]]
[[ "$(cat "$RELEASE/packages/rohd_waveform/CHANGELOG.md")" == '## 2.3.4' ]]
[[ "$(cat "$RELEASE/packages/rohd_devtools_widgets/CHANGELOG.md")" == '## 3.4.5' ]]
[[ "$(cat "$RELEASE/packages/rohd_source_navigator/CHANGELOG.md")" == '## 4.5.6' ]]
[[ "$(cat "$RELEASE/packages/rohd_live_debugger/CHANGELOG.md")" == '## 0.1.0' ]]
git -C "$RELEASE" diff --exit-code -- pubspec.yaml 'packages/*/pubspec.yaml'

run_case 0 "DevTools source commit (upstream main): $MAIN_COMMIT" --run-tests
[[ "$(cat "$STAGE_LOG")" == $'smoke\nchecks\nvsix\ndry-run\ndry-run\ndry-run\ndry-run\ndry-run\ndry-run' ]]
expected_log="$(
  for package in rohd_hierarchy rohd_waveform rohd_devtools_widgets rohd_source_navigator rohd_live_debugger; do
    expected_checks "$package" true
  done
  printf 'flutter|%s|pub publish --dry-run\n' "$RELEASE"
  printf 'dart|%s|pub publish --dry-run\n' "$RELEASE/packages/rohd_hierarchy"
  printf 'dart|%s|pub publish --dry-run\n' "$RELEASE/packages/rohd_waveform"
  printf 'flutter|%s|pub publish --dry-run\n' "$RELEASE/packages/rohd_devtools_widgets"
  printf 'dart|%s|pub publish --dry-run\n' "$RELEASE/packages/rohd_source_navigator"
  printf 'dart|%s|pub publish --dry-run\n' "$RELEASE/packages/rohd_live_debugger"
)"
[[ "$(cat "$SDK_LOG")" == "$expected_log" ]]
! grep -Fq 'Test suites were not run.' "$FIXTURE/output"
grep -Fq 'Pana score gates were not run.' "$FIXTURE/output"

run_case 0 'VSIX build check passed' rohd
[[ "$(cat "$SDK_LOG")" == "flutter|$RELEASE|pub publish --dry-run" ]]
[[ "$(cat "$STAGE_LOG")" == $'checks-skip-tests\nvsix\ndry-run' ]]
run_case 0 'VSIX build check passed' --run-tests rohd
[[ "$(cat "$SDK_LOG")" == "flutter|$RELEASE|pub publish --dry-run" ]]
[[ "$(cat "$STAGE_LOG")" == $'checks\nvsix\ndry-run' ]]

run_case 0 "DevTools source commit (upstream main): $MAIN_COMMIT" rohd_live_debugger
expected_log="$(
  expected_checks rohd_live_debugger
  printf 'dart|%s|pub publish --dry-run\n' "$RELEASE/packages/rohd_live_debugger"
)"
[[ "$(cat "$SDK_LOG")" == "$expected_log" ]]
[[ "$(cat "$STAGE_LOG")" == $'smoke\ndry-run' ]]

printf 'name: rohd_live_debugger\nversion: 0.1.0\n# Changed on release branch\n' \
  > "$RELEASE/packages/rohd_live_debugger/extension/devtools/config.yaml"
run_case 1 'artifact configuration differs' rohd_live_debugger
[[ ! -s "$SDK_LOG" && ! -s "$STAGE_LOG" ]]
printf 'name: rohd_live_debugger\nversion: 0.1.0\n' \
  > "$RELEASE/packages/rohd_live_debugger/extension/devtools/config.yaml"

export VSIX_STATUS=73
run_case 73 '=== rohd: VS Code extension packaging check ==='
[[ ! -s "$SDK_LOG" ]]
[[ "$(cat "$STAGE_LOG")" == $'smoke\nchecks-skip-tests\nvsix' ]]
[[ ! -e "$(cat "$VSIX_PATH_LOG")" ]]
unset VSIX_STATUS

export ROOT_CHECK_STATUS=72
run_case 72 '=== rohd: project checks ==='
[[ ! -s "$SDK_LOG" ]]
[[ "$(cat "$STAGE_LOG")" == $'smoke\nchecks-skip-tests' ]]
unset ROOT_CHECK_STATUS

git -C "$UPSTREAM" update-ref -d refs/heads/artifacts
run_case 0 'VSIX build check passed' rohd
[[ "$(cat "$STAGE_LOG")" == $'checks-skip-tests\nvsix\ndry-run' ]]
run_case 128 'Fetching the ROHD DevTools build' rohd_live_debugger
[[ ! -s "$SDK_LOG" && ! -s "$STAGE_LOG" ]]
printf "static const String version = '0.0.0';\n" > "$RELEASE/lib/src/utilities/config.dart"
printf '## Next Release\n' > "$RELEASE/CHANGELOG.md"
run_case 0 'rohd_hierarchy: 1.2.3 (prepared from pubspec.yaml)' rohd_hierarchy rohd_waveform
[[ "$(cat "$STAGE_LOG")" == $'dry-run\ndry-run' ]]
[[ "$(cat "$RELEASE/lib/src/utilities/config.dart")" == "static const String version = '0.0.0';" ]]
[[ "$(cat "$RELEASE/CHANGELOG.md")" == '## Next Release' ]]
expected_log="$(
  expected_checks rohd_hierarchy
  expected_checks rohd_waveform
  printf 'dart|%s|pub publish --dry-run\n' "$RELEASE/packages/rohd_hierarchy"
  printf 'dart|%s|pub publish --dry-run\n' "$RELEASE/packages/rohd_waveform"
)"
[[ "$(cat "$SDK_LOG")" == "$expected_log" ]]

run_case 0 'rohd_devtools_widgets: PASSED' rohd_devtools_widgets
expected_log="$(
  expected_checks rohd_devtools_widgets
  printf 'flutter|%s|pub publish --dry-run\n' "$RELEASE/packages/rohd_devtools_widgets"
)"
[[ "$(cat "$SDK_LOG")" == "$expected_log" ]]
[[ "$(cat "$STAGE_LOG")" == 'dry-run' ]]

run_case 0 'rohd_devtools_widgets: PASSED' rohd_devtools_widgets --run-tests
expected_log="$(
  expected_checks rohd_devtools_widgets true
  printf 'flutter|%s|pub publish --dry-run\n' "$RELEASE/packages/rohd_devtools_widgets"
)"
[[ "$(cat "$SDK_LOG")" == "$expected_log" ]]
[[ "$(cat "$STAGE_LOG")" == 'dry-run' ]]

run_case 0 'rohd_source_navigator: PASSED' --run-tests rohd_source_navigator
expected_log="$(
  expected_checks rohd_source_navigator true
  printf 'dart|%s|pub publish --dry-run\n' "$RELEASE/packages/rohd_source_navigator"
)"
[[ "$(cat "$SDK_LOG")" == "$expected_log" ]]
[[ "$(cat "$STAGE_LOG")" == 'dry-run' ]]
[[ "$(cat "$RELEASE/lib/src/utilities/config.dart")" == "static const String version = '0.0.0';" ]]
[[ "$(cat "$RELEASE/CHANGELOG.md")" == '## Next Release' ]]

run_case 0 'rohd_source_navigator: PASSED' --run-pana rohd_source_navigator
expected_log="$(
  expected_checks rohd_source_navigator false true
  printf 'dart|%s|pub publish --dry-run\n' "$RELEASE/packages/rohd_source_navigator"
)"
[[ "$(cat "$SDK_LOG")" == "$expected_log" ]]
[[ "$(cat "$STAGE_LOG")" == 'dry-run' ]]
grep -Fq 'Test suites were not run.' "$FIXTURE/output"
! grep -Fq 'Pana score gates were not run.' "$FIXTURE/output"

for package in rohd_hierarchy rohd_waveform rohd_devtools_widgets rohd_source_navigator; do
  export FAIL_PACKAGE="$package" FAIL_COMMAND=test
  run_case 0 "$package: PASSED" "$package"
  ! grep -Fq '|test' "$SDK_LOG"
  for check_command in 'pub get' 'format --output=none --set-exit-if-changed .' 'analyze --fatal-infos' test pana; do
    export FAIL_COMMAND="$check_command"
    check_argument=''
    include_tests=false
    if [[ "$check_command" == test ]]; then
      check_argument=--run-tests
      include_tests=true
    elif [[ "$check_command" == pana ]]; then
      check_argument=--run-pana
    fi
    run_case 71 "Simulated check failure: $check_command" ${check_argument:+"$check_argument"} "$package" rohd_hierarchy rohd_waveform
    [[ ! -s "$STAGE_LOG" ]]
    expected_log="$(
      while IFS= read -r expected_line; do
        printf '%s\n' "$expected_line"
        if [[ "$expected_line" == *"|$check_command" ]]; then
          break
        fi
      done < <(expected_checks "$package" "$include_tests" \
        "$([[ "$check_command" == pana ]] && echo true || echo false)")
    )"
    [[ "$(cat "$SDK_LOG")" == "$expected_log" ]]
  done
done
unset FAIL_PACKAGE FAIL_COMMAND

run_case 2 'Unsupported package or option: --skip-tests' --skip-tests
[[ ! -s "$STAGE_LOG" && ! -s "$SDK_LOG" ]]

printf 'name: rohd_hierarchy\n' > "$RELEASE/packages/rohd_hierarchy/pubspec.yaml"
run_case 2 'needs a stable major.minor.patch version.' rohd_hierarchy
[[ ! -s "$STAGE_LOG" && ! -s "$SDK_LOG" ]]
run_case 0 'Usage:' --help
[[ ! -s "$STAGE_LOG" && ! -s "$SDK_LOG" ]]

echo "$passed preparation checks passed using local Git fixtures and stubbed package/publication commands."