#!/bin/bash

# Copyright (C) 2026 Intel Corporation
# SPDX-License-Identifier: BSD-3-Clause
#
# install_icsc.sh
# Install the Intel Compiler for SystemC (ICSC), which the tests in
# test/systemc_icsc_test.dart use to synthesize generated SystemC.
#
# Clones intel/systemc-compiler into $ICSC_HOME/icsc and runs its install.sh,
# which builds Protobuf, Clang/LLVM 18 and ICSC into $ICSC_HOME. The build
# takes about an hour and needs roughly 20 GB of disk while it runs; the
# dependency build tree is removed afterwards unless ICSC_KEEP_BUILD=1.
#
# Usage: ICSC_HOME=~/sc_tools tool/gh_actions/install_icsc.sh
# Then export ICSC_HOME to run the ICSC tests.
#
# 2026 December 30
# Author: Desmond Kirkpatrick

set -euo pipefail

ICSC_HOME="${ICSC_HOME:-$HOME/sc_tools}"
ICSC_REPOSITORY="${ICSC_REPOSITORY:-https://github.com/intel/systemc-compiler.git}"
ICSC_REF="${ICSC_REF:-main}"
export ICSC_HOME

installed() {
  find "$ICSC_HOME" -maxdepth 5 -name SVCConfig.cmake -print -quit 2>/dev/null |
    grep -q .
}

if installed; then
  echo "ICSC already installed at $ICSC_HOME; skipping the build."
  exit 0
fi

if [ "$(uname -s)" != Linux ]; then
  echo 'ICSC installs only on Linux (or WSL).' >&2
  exit 1
fi

missing=()
for tool in cmake g++ make git wget python3; do
  command -v "$tool" >/dev/null 2>&1 || missing+=("$tool")
done
if [ "${#missing[@]}" -gt 0 ]; then
  if [ "$(id -u)" -eq 0 ]; then
    SUDO=()
  else
    SUDO=(sudo)
  fi
  "${SUDO[@]}" apt-get update -qq
  "${SUDO[@]}" apt-get install --yes --no-install-recommends \
    cmake g++ make git wget python3 zlib1g-dev
fi

mkdir -p "$ICSC_HOME"
if [ ! -d "$ICSC_HOME/icsc/.git" ]; then
  git clone --depth 1 --branch "$ICSC_REF" "$ICSC_REPOSITORY" "$ICSC_HOME/icsc"
fi

echo "Building ICSC into $ICSC_HOME ..."
# install.sh ends by building ICSC's examples, which may fail after the
# compiler itself is installed.
if ! (cd "$ICSC_HOME/icsc" && ./install.sh); then
  echo "ICSC's install.sh failed; checking whether ICSC was installed." >&2
fi

if ! installed; then
  echo "ICSC install finished without an SVC CMake package in $ICSC_HOME." >&2
  exit 1
fi

if [ "${ICSC_KEEP_BUILD:-0}" != 1 ]; then
  rm -rf "$ICSC_HOME/build_deps" "$ICSC_HOME/icsc/build_icsc_rel"
fi

echo "ICSC installed to $ICSC_HOME; export ICSC_HOME=$ICSC_HOME to run its tests."
