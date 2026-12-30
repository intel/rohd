// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// systemc_toolchain.dart
// Shared SystemC installation discovery and ABI detection.
//
// 2026 December 6
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:io';

/// A SystemC installation's header and library directories.
class SystemCToolchain {
  /// The directory containing systemc.h.
  final String include;

  /// The directory containing the SystemC shared library.
  final String lib;

  const SystemCToolchain._(this.include, this.lib);

  /// The native SystemC shared-library filename.
  static String get libraryName =>
      Platform.isMacOS ? 'libsystemc.dylib' : 'libsystemc.so';

  /// Finds a complete installation, optionally using explicit directories.
  static SystemCToolchain? find({String? include, String? lib}) {
    final icscHome = Platform.environment['ICSC_HOME'];
    final candidates = [
      if (icscHome != null && icscHome.isNotEmpty) ...[
        ('$icscHome/include', '$icscHome/lib'),
        ('$icscHome/include', '$icscHome/lib64'),
      ],
      ('/opt/systemc/include', '/opt/systemc/lib'),
      if (Platform.isMacOS) ...[
        ('/opt/homebrew/opt/systemc/include', '/opt/homebrew/opt/systemc/lib'),
        ('/usr/local/opt/systemc/include', '/usr/local/opt/systemc/lib'),
      ],
      ('/usr/include', '/usr/lib/x86_64-linux-gnu'),
    ];
    if (include != null &&
        include.isNotEmpty &&
        lib != null &&
        lib.isNotEmpty) {
      candidates.insert(0, (include, lib));
    }
    for (final (candidateInclude, candidateLib) in candidates) {
      if (include != null &&
          include.isNotEmpty &&
          include != candidateInclude) {
        continue;
      }
      if (lib != null && lib.isNotEmpty && lib != candidateLib) {
        continue;
      }
      if (File('$candidateInclude/systemc.h').existsSync() &&
          File('$candidateLib/$libraryName').existsSync()) {
        return SystemCToolchain._(candidateInclude, candidateLib);
      }
    }
    return null;
  }

  /// Detects the C++ standard encoded in the library's API version symbol.
  String get cxxStandard {
    final args = [
      if (Platform.isMacOS) '-g' else '-D',
      '$lib/$libraryName',
    ];
    final result = Process.runSync('nm', args);
    if (result.exitCode != 0) {
      throw ProcessException(
          'nm', args, result.stderr.toString(), result.exitCode);
    }
    final output = result.stdout.toString();
    if (output.contains('cxx202302L')) {
      return 'c++23';
    }
    if (output.contains('cxx202002L')) {
      return 'c++20';
    }
    if (output.contains('cxx201703L')) {
      return 'c++17';
    }
    if (output.contains('cxx201402L')) {
      return 'c++14';
    }
    if (output.contains('cxx201103L')) {
      return 'c++11';
    }
    throw StateError(
        'Cannot determine the SystemC C++ standard from $lib/$libraryName.');
  }
}
