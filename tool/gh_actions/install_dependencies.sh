#!/bin/bash

# Copyright (C) 2022-2023 Intel Corporation
# SPDX-License-Identifier: BSD-3-Clause
#
# install_dependencies.sh
# GitHub Actions step: Install project dependencies.
#
# 2022 October 7
# Author: Chykon

set -euo pipefail

bash tool/gh_actions/write_local_package_overrides.sh --full-workspace
flutter pub get
dart pub get --directory=doc/tutorials/chapter_9/rohd_vf_example
