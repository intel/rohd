// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// check_tmp_test.dart
// Checks for temporary test artifacts without requiring shell utilities.
//
// 2026 December 16
// Author: Desmond A. Kirkpatrick and Copilot

import 'dart:io';

/// Checks test artifacts relative to [root], preserving the SystemC PCH cache.
bool checkTemporaryTestFiles(
  Directory root, {
  void Function(String)? onError,
  void Function(String)? onSuccess,
}) {
  final error = onError ??
      (String message) {
        stderr.writeln(message);
      };
  final success = onSuccess ??
      (String message) {
        stdout.writeln(message);
      };
  // A trailing slash can hide files or cause the OS to follow a symlink.
  final temporary = Directory.fromUri(root.uri.resolve('tmp_test'));
  final type = FileSystemEntity.typeSync(temporary.path, followLinks: false);
  if (type != FileSystemEntityType.notFound &&
      type != FileSystemEntityType.directory) {
    error('Failure: "${temporary.path}" is not a directory.');
    return false;
  }
  if (type == FileSystemEntityType.directory) {
    final unexpected = temporary.listSync(followLinks: false).where((entity) {
      final name =
          entity.uri.pathSegments.where((part) => part.isNotEmpty).last;
      return name != 'pch';
    }).toList();
    if (unexpected.isNotEmpty) {
      error('Failure: "${temporary.path}" is not empty: '
          '${unexpected.map((entity) => entity.path).join(', ')}');
      return false;
    }
  }
  final waveforms = root.listSync(followLinks: false).where((entity) => entity
      .uri.pathSegments
      .where((part) => part.isNotEmpty)
      .last
      .endsWith('.vcd'));
  if (waveforms.isNotEmpty) {
    error('Failure: VCD files found in the root directory.');
    return false;
  }
  success('Temporary test files check passed.');
  return true;
}

void main() {
  if (!checkTemporaryTestFiles(Directory.current)) {
    exitCode = 1;
  }
}
