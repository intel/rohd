#!/bin/bash

# Copyright (C) 2026 Intel Corporation
# SPDX-License-Identifier: BSD-3-Clause
#
# install_gtkwave.sh
# Install the GTKWave fst2vcd converter used by FST tests.
#
# On Debian/Ubuntu, installs the gtkwave package. Homebrew no longer packages
# GTKWave, so on macOS this builds only fst2vcd from pinned GTKWave sources
# into FST2VCD_INSTALL_PREFIX/bin (default: ~/.local/bin).
#
# 2026 October 12
# Author: ROHD Contributors

set -euo pipefail

if [ "$(uname -s)" != Darwin ]; then
  sudo -n apt-get update
  sudo -n apt-get install --yes gtkwave
  command -v fst2vcd
  exit 0
fi

readonly GTKWAVE_VERSION=3.3.116
readonly GTKWAVE_SHA256=b178398da32f8e1958db74057fec278fe0fcc3400485f20ded3ab2330c58f598
readonly INSTALL_PREFIX="${FST2VCD_INSTALL_PREFIX:-$HOME/.local}"
readonly CC="${CC:-cc}"

if ! command -v "$CC" >/dev/null 2>&1; then
  echo 'A C compiler is required to build fst2vcd on macOS.' >&2
  echo 'Install the Xcode Command Line Tools: xcode-select --install' >&2
  exit 1
fi

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

archive="$work/gtkwave.tar.gz"
curl -fsSL -o "$archive" \
  "https://github.com/gtkwave/gtkwave/archive/refs/tags/v$GTKWAVE_VERSION.tar.gz"
echo "$GTKWAVE_SHA256  $archive" | shasum -a 256 -c - >/dev/null

src="gtkwave-$GTKWAVE_VERSION/gtkwave3-gtk3"
tar -xzf "$archive" -C "$work" \
  "$src/wave_locale.h" "$src/src/helpers/fst2vcd.c" "$src/src/helpers/fst"

# fst2vcd and its FST library need only these autoconf results.
cat > "$work/config.h" <<EOF
#define HAVE_GETOPT_H 1
#define HAVE_SETENV 1
#define HAVE_UNSETENV 1
#define HAVE_FSEEKO 1
#define HAVE_REALPATH 1
#define HAVE_LIBPTHREAD 1
#define PACKAGE_BUGREPORT "bybell@rocketmail.com"
EOF

mkdir -p "$INSTALL_PREFIX/bin"
"$CC" -O2 -w -I"$work" -I"$work/$src" -I"$work/$src/src/helpers/fst" \
  "$work/$src/src/helpers/fst2vcd.c" \
  "$work/$src/src/helpers/fst/fstapi.c" \
  "$work/$src/src/helpers/fst/fastlz.c" \
  "$work/$src/src/helpers/fst/lz4.c" \
  -lz -lpthread -o "$INSTALL_PREFIX/bin/fst2vcd"
"$INSTALL_PREFIX/bin/fst2vcd" -h >/dev/null

echo "Installed fst2vcd from GTKWave $GTKWAVE_VERSION to $INSTALL_PREFIX/bin."
if [ "$(command -v fst2vcd || true)" != "$INSTALL_PREFIX/bin/fst2vcd" ]; then
  printf '%s\n' 'To use it in this shell, run:'
  printf '  export PATH="%s/bin:$PATH"\n' "$INSTALL_PREFIX"
fi
