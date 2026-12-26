// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// executable.dart
// Locates executables without depending on a platform-specific shell.
//
// 2026 December 16
// Author: Desmond A. Kirkpatrick and Copilot

import 'dart:io';

/// Whether [executable] exists at the given path or on PATH.
bool executableExists(String executable) {
  final names = [
    executable,
    if (Platform.isWindows)
      for (final extension
          in (Platform.environment['PATHEXT'] ?? '.EXE;.BAT;.CMD;.COM')
              .split(';'))
        '$executable$extension',
  ];
  final paths = [
    '',
    if (!executable.contains('/') &&
        !(Platform.isWindows && executable.contains(r'\')))
      ...(Platform.environment['PATH'] ?? '')
          .split(Platform.isWindows ? ';' : ':'),
  ];
  return paths.any((path) => names.any((name) =>
      FileSystemEntity.typeSync(
          path.isEmpty ? name : '$path${Platform.pathSeparator}$name',
          followLinks: false) !=
      FileSystemEntityType.notFound));
}
