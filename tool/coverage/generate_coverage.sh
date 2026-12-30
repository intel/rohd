#!/bin/bash

# Copyright (C) 2022-2026 Intel Corporation
# SPDX-License-Identifier: BSD-3-Clause
#
# generate_coverage.sh
# Determines code coverage by tests and generates an HTML representation.
# and SVG badge with additional arguments for CI integration.
#
# 2022 May 5
# Author: Max Korbel <max.korbel@intel.com>
# Author: Maifee Ul Asad<maifeeulasad@gmail.com>

### WARNING ###
# The "x" option outputs all script commands. This allows you to track
# the progress of the execution, but MAY REVEAL ANY SECRETS PASSED TO THE SCRIPT!
set -euo pipefail

if [ "${COVERAGE_TRACE:-false}" = true ]; then
    set -x
fi

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TOOL_PACKAGE_DIR="$(cd "${SCRIPT_DIR}/../.." && pwd)"
TARGET_DIR="${PWD}"
IS_FLUTTER_PACKAGE=false
if [ -f pubspec.yaml ] && grep -Eq '^  flutter:|^  flutter_test:' pubspec.yaml; then
    IS_FLUTTER_PACKAGE=true
fi

#=============#

if [ ! -f "pubspec.yaml" ]; then
    echo "Error: generate_coverage.sh must be run from a Dart package directory containing pubspec.yaml."
    exit 1
fi

PACKAGE_NAME=$(awk '/^name:[[:space:]]*/ { print $2; exit }' pubspec.yaml)
if [ -z "$PACKAGE_NAME" ]; then
    echo "Error: Could not determine package name from pubspec.yaml."
    exit 1
fi

COVERAGE_SCOPE_OUTPUT=${COVERAGE_SCOPE_OUTPUT:-$PACKAGE_NAME}

# Parse arguments
GENERATE_SVG=false
GENERATE_FUNCTION_COVERAGE=false
for arg in "$@"; do
    case $arg in
        --generate-svg)
            GENERATE_SVG=true
            shift
            ;;
        --function-coverage)
            GENERATE_FUNCTION_COVERAGE=true
            shift
            ;;
        *)
            ;;
    esac
done

handle_coverage_exit() {
    local exit_code=$1
    if [ "$exit_code" -ge 128 ]; then
        local signal_number=$((exit_code - 128))
        local signal_name
        signal_name=$(kill -l "$signal_number" 2>/dev/null || echo "UNKNOWN")
        echo "Coverage command ended due to signal $signal_number ($signal_name); stopping before formatting partial coverage data."
        exit "$exit_code"
    fi

    if [ "$exit_code" -ne 0 ]; then
        echo "Coverage command failed with exit code $exit_code; stopping before formatting partial coverage data."
        exit "$exit_code"
    fi
}

run_coverage_command() {
    set +e
    "$@"
    local exit_code=$?
    set -e

    handle_coverage_exit "$exit_code"
}

wait_for_function_shard() {
    set +e
    wait -n
    local exit_code=$?
    set -e

    if [ "$exit_code" -ne 0 ] && [ "${#FUNCTION_COVERAGE_PIDS[@]}" -gt 0 ]; then
        kill "${FUNCTION_COVERAGE_PIDS[@]}" 2>/dev/null || true
    fi

    handle_coverage_exit "$exit_code"
}

run_function_coverage() {
    local shard_size=${FUNCTION_COVERAGE_SHARD_SIZE:-10}
    local jobs=${FUNCTION_COVERAGE_JOBS:-3}

    if ! [[ "$shard_size" =~ ^[1-9][0-9]*$ ]]; then
        echo "Error: FUNCTION_COVERAGE_SHARD_SIZE must be a positive integer."
        exit 1
    fi

    if ! [[ "$jobs" =~ ^[1-9][0-9]*$ ]]; then
        echo "Error: FUNCTION_COVERAGE_JOBS must be a positive integer."
        exit 1
    fi

    mapfile -t test_files < <(find test -name '*_test.dart' ! -name 'benchmark_test.dart' | sort)
    local test_count=${#test_files[@]}
    local shard_index=0
    local running_jobs=0
    FUNCTION_COVERAGE_PIDS=()

    echo "Running function coverage with shard size $shard_size and up to $jobs parallel jobs."

    for ((start = 0; start < test_count; start += shard_size)); do
        local shard_dir
        shard_dir=$(printf 'coverage/function_shards/shard_%03d' "$shard_index")
        mkdir -p "$shard_dir"

        local shard_log="$shard_dir/output.log"
        local shard_files=("${test_files[@]:start:shard_size}")
        printf '%s\n' "${shard_files[@]}" > "$shard_dir/tests.txt"

        echo "Starting function coverage shard $((shard_index + 1)) with ${#shard_files[@]} test files. Log: $shard_log"
        dart run coverage:test_with_coverage \
            --out="$shard_dir" \
            --function-coverage \
            --branch-coverage \
            --scope-output="$COVERAGE_SCOPE_OUTPUT" \
            -- \
            --exclude-tags=benchmark \
            --reporter compact \
            --timeout none \
            "${shard_files[@]}" > "$shard_log" 2>&1 &
        FUNCTION_COVERAGE_PIDS+=("$!")

        running_jobs=$((running_jobs + 1))
        if [ "$running_jobs" -ge "$jobs" ]; then
            wait_for_function_shard
            running_jobs=$((running_jobs - 1))
        fi

        shard_index=$((shard_index + 1))
    done

    while [ "$running_jobs" -gt 0 ]; do
        wait_for_function_shard
        running_jobs=$((running_jobs - 1))
    done
}

# Remove old coverage data
rm -rf coverage

if [ "${IS_FLUTTER_PACKAGE}" = true ]; then
    if [ "$GENERATE_FUNCTION_COVERAGE" = true ]; then
        echo "Error: function coverage is not supported for Flutter packages."
        exit 1
    fi
    run_coverage_command flutter test --coverage --coverage-path=coverage/lcov.info
elif [ "$GENERATE_FUNCTION_COVERAGE" = true ]; then
    echo "Generating line, branch, and function coverage."
    run_function_coverage
    SUPPLEMENTAL_COVERAGE_DIR="coverage/supplemental"
else
    echo "Generating line and branch coverage. Pass --function-coverage to include function coverage."
    run_coverage_command \
        dart test \
        --exclude-tags=benchmark \
        --coverage=coverage \
        --branch-coverage \
        --reporter compact \
        --timeout none
    SUPPLEMENTAL_COVERAGE_DIR="coverage"
fi

# Add root-package environment-specific coverage that the default host VM run
# cannot hit.  Sub-packages do not necessarily have these tests.
if [ "${IS_FLUTTER_PACKAGE}" != true ] && [ -f "test/config_test.dart" ]; then
    run_coverage_command dart -Ddart.library.js_util=true run test test/config_test.dart \
        --exclude-tags=benchmark \
        --coverage="$SUPPLEMENTAL_COVERAGE_DIR/js" \
        --branch-coverage \
        --reporter compact
fi
if [ "${IS_FLUTTER_PACKAGE}" != true ] && [ -f "test/timestamper_test.dart" ]; then
    run_coverage_command env TZ=UTC dart test test/timestamper_test.dart \
        --exclude-tags=benchmark \
        --coverage="$SUPPLEMENTAL_COVERAGE_DIR/utc" \
        --branch-coverage \
        --reporter compact
fi

# Check if coverage was generated
if [ ! -d "coverage" ]; then
    echo "Error: Coverage directory not created"
    exit 1
fi

if [ -f "coverage/coverage.json" ] && [ ! -s "coverage/coverage.json" ]; then
    echo "Error: coverage/coverage.json is empty; coverage collection may have been interrupted."
    exit 1
fi

EMPTY_COVERAGE_JSON=$(find coverage -name '*.json' -type f -empty -print -quit)
if [ -n "$EMPTY_COVERAGE_JSON" ]; then
    echo "Error: $EMPTY_COVERAGE_JSON is empty; coverage collection may have been interrupted."
    exit 1
fi

if [ "${IS_FLUTTER_PACKAGE}" != true ]; then
    (
        cd "${TOOL_PACKAGE_DIR}"
        dart run coverage:format_coverage \
            --lcov \
            --check-ignore \
            --in="${TARGET_DIR}/coverage" \
            --out="${TARGET_DIR}/coverage/lcov.info" \
            --package="${TARGET_DIR}" \
            --report-on="${TARGET_DIR}/lib"
    )
fi

if [ "$GENERATE_FUNCTION_COVERAGE" = true ] && ! grep -q '^FN:' coverage/lcov.info; then
    echo "Error: function coverage was requested, but coverage/lcov.info contains no function records."
    exit 1
fi

# Install lcov if needed
if ! command -v lcov &> /dev/null; then
    if [ -n "${CI:-}" ] || [ -n "${GITHUB_ACTIONS:-}" ]; then
        sudo apt update -y
        sudo apt install -y lcov
    fi
fi

# Generate HTML report
GENHTML_ARGS=(--branch-coverage --function-coverage)
if genhtml --version | grep -Eq 'LCOV version ([2-9]|[1-9][0-9]+)\.'; then
    GENHTML_ARGS+=(--ignore-errors category)
fi
genhtml -o coverage/html coverage/lcov.info "${GENHTML_ARGS[@]}"
printf '\n%s\n\n' "Open coverage/html/index.html to review code coverage results."

# Extract coverage percentage
if command -v lcov &> /dev/null; then
    SUMMARY=$(lcov --summary coverage/lcov.info 2>&1)
    LINE_SUMMARY=$(echo "$SUMMARY" | grep -E "lines\.*:")
    FUNCTION_SUMMARY=$(echo "$SUMMARY" | grep -E "functions\.*:" || true)
    PERCENT=$(echo "$LINE_SUMMARY" | grep -oP '\d+\.\d+' | head -1)
    echo "Coverage: ${PERCENT}%"
    if [ -n "$FUNCTION_SUMMARY" ]; then
        echo "Function coverage: $(echo "$FUNCTION_SUMMARY" | grep -oP '\d+\.\d+' | head -1)%"
    fi
    BRANCH_TOTAL=$(grep -c '^BRDA:' coverage/lcov.info || true)
    if [ "$BRANCH_TOTAL" -gt 0 ]; then
        BRANCH_HIT=$(awk -F, '/^BRDA:/ && $4 != "-" && $4 != "0" { covered++ } END { print covered + 0 }' coverage/lcov.info)
        BRANCH_PERCENT=$(awk "BEGIN { printf \"%.1f\", 100 * $BRANCH_HIT / $BRANCH_TOTAL }")
        echo "Branch coverage: ${BRANCH_PERCENT}% (${BRANCH_HIT} of ${BRANCH_TOTAL} branches)"
    fi
else
    PERCENT="Generation Failed"
    echo "Coverage generation failed"
fi

# Determine color without requiring a separate arbitrary-precision calculator.
if [ "$PERCENT" = "Generation Failed" ]; then
    COLOR="#e05d44"   # red
elif awk -v percent="$PERCENT" 'BEGIN { exit !(percent >= 90) }'; then
    COLOR="#4c1"      # bright green
elif awk -v percent="$PERCENT" 'BEGIN { exit !(percent >= 80) }'; then
    COLOR="#97ca00"   # green
elif awk -v percent="$PERCENT" 'BEGIN { exit !(percent >= 70) }'; then
    COLOR="#dfb317"   # yellow
elif awk -v percent="$PERCENT" 'BEGIN { exit !(percent >= 60) }'; then
    COLOR="#fe7d37"   # orange
else
    COLOR="#e05d44"   # red
fi

# Calculate dimensions
if [ "$PERCENT" = "Generation Failed" ]; then
    TEXT="Error: coverage collection failed!"
else
    TEXT="${PERCENT}%"
fi
TEXT_LEN=${#TEXT}
TEXT_WIDTH=$((TEXT_LEN * 63))
LABEL_WIDTH=63
VALUE_WIDTH=$((TEXT_WIDTH / 10 + 10))
TOTAL_WIDTH=$((LABEL_WIDTH + VALUE_WIDTH))

# Generate SVG badge only if requested
if [ "$GENERATE_SVG" = true ]; then
    # Style credit goes to shields.io
    cat > /tmp/coverage-badge.svg << EOFSVG
<svg xmlns="http://www.w3.org/2000/svg" width="${TOTAL_WIDTH}" height="20" role="img" aria-label="coverage: ${TEXT}">
    <title>coverage: ${TEXT}</title>
    <linearGradient id="s" x2="0" y2="100%">
        <stop offset="0" stop-color="#bbb" stop-opacity=".1"/>
        <stop offset="1" stop-opacity=".1"/>
    </linearGradient>
    <clipPath id="r">
        <rect width="${TOTAL_WIDTH}" height="20" rx="3" fill="#fff"/>
    </clipPath>
    <g clip-path="url(#r)">
        <rect width="${LABEL_WIDTH}" height="20" fill="#555"/>
        <rect x="${LABEL_WIDTH}" width="${VALUE_WIDTH}" height="20" fill="${COLOR}"/>
        <rect width="${TOTAL_WIDTH}" height="20" fill="url(#s)"/>
    </g>
    <g fill="#fff" text-anchor="middle" font-family="Verdana,Geneva,DejaVu Sans,sans-serif" text-rendering="geometricPrecision" font-size="110">
        <text aria-hidden="true" x="325" y="150" fill="#010101" fill-opacity=".3" transform="scale(.1)" textLength="530">coverage</text>
        <text x="325" y="140" transform="scale(.1)" fill="#fff" textLength="530">coverage</text>
        <text aria-hidden="true" x="$((LABEL_WIDTH * 10 + VALUE_WIDTH * 5))" y="150" fill="#010101" fill-opacity=".3" transform="scale(.1)" textLength="${TEXT_WIDTH}">${TEXT}</text>
        <text x="$((LABEL_WIDTH * 10 + VALUE_WIDTH * 5))" y="140" transform="scale(.1)" fill="#fff" textLength="${TEXT_WIDTH}">${TEXT}</text>
    </g>
</svg>
EOFSVG

    echo "Generated SVG badge at /tmp/coverage-badge.svg"
fi
