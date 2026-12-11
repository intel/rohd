// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// check.dart
// Check real analyzer diagnostics against fixture annotations.
//
// 2026 December 7
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:convert';
import 'dart:io';

Future<void> main(List<String> arguments) async {
  final project = File.fromUri(Platform.script).parent.parent;
  final fixtureDirectory = Directory('${project.path}/lib');
  final fixtures =
      fixtureDirectory
          .listSync()
          .whereType<File>()
          .where((file) => file.path.endsWith('.dart'))
          .toList()
        ..sort((a, b) => a.path.compareTo(b.path));
  if (fixtures.isEmpty) {
    stderr.writeln('No fixture files found in ${fixtureDirectory.path}.');
    exitCode = 1;
    return;
  }
  if (arguments.length > 1) {
    stderr.writeln('Usage: dart run bin/check.dart [fixture.dart]');
    exitCode = 1;
    return;
  }

  var selected = fixtures;
  if (arguments.isNotEmpty) {
    final name = arguments.single.endsWith('.dart')
        ? arguments.single
        : '${arguments.single}.dart';
    selected = fixtures
        .where((file) => file.uri.pathSegments.last == name)
        .toList();
    if (selected.isEmpty) {
      stderr.writeln('Unknown fixture: ${arguments.single}');
      stderr.writeln(
        'Available: ${fixtures.map((file) => file.uri.pathSegments.last).join(', ')}',
      );
      exitCode = 1;
      return;
    }
  }

  final annotation = RegExp(r'^\s*// expect: ([a-z0-9_/]+)\s*$');
  for (final fixture in selected) {
    final expected = <String>[];
    final lines = fixture.readAsLinesSync();
    for (var index = 0; index < lines.length; index++) {
      final match = annotation.firstMatch(lines[index]);
      if (lines[index].trimLeft().startsWith('// expect:') && match == null) {
        stderr.writeln('Invalid expectation: ${fixture.path}:${index + 1}');
        exitCode = 1;
        return;
      }
      if (match != null) {
        if (index + 1 == lines.length || lines[index + 1].trim().isEmpty) {
          stderr.writeln(
            'Expectation must precede code: ${fixture.path}:${index + 1}',
          );
          exitCode = 1;
          return;
        }
        expected.add('${fixture.path}:${index + 2}:${match[1]}');
      }
    }

    final stopwatch = Stopwatch()..start();
    final result = await Process.run(Platform.resolvedExecutable, [
      'analyze',
      '--format=json',
      '--no-fatal-warnings',
      fixture.path,
    ], workingDirectory: project.path);
    stopwatch.stop();
    if (result.exitCode != 0) {
      stderr.writeln(
        'dart analyze failed for ${fixture.path} with exit code '
        '${result.exitCode}.',
      );
      stderr.write(result.stdout);
      stderr.write(result.stderr);
      exitCode = 1;
      continue;
    }

    final Object? decoded = jsonDecode(result.stdout as String);
    if (decoded is! Map<String, dynamic> || decoded['diagnostics'] is! List) {
      throw const FormatException('Unexpected dart analyze JSON output.');
    }
    final diagnostics = decoded['diagnostics'] as List;
    final actual = <String>[];
    for (final Object? diagnostic in diagnostics) {
      if (diagnostic is! Map<String, dynamic> ||
          diagnostic['code'] is! String ||
          diagnostic['location'] is! Map<String, dynamic>) {
        throw const FormatException('Unexpected analyzer diagnostic.');
      }
      final location = diagnostic['location'] as Map<String, dynamic>;
      final range = location['range'];
      if (location['file'] is! String ||
          range is! Map<String, dynamic> ||
          range['start'] is! Map<String, dynamic>) {
        throw const FormatException('Unexpected analyzer diagnostic location.');
      }
      final start = range['start'] as Map<String, dynamic>;
      if (start['line'] is! int) {
        throw const FormatException('Unexpected analyzer diagnostic line.');
      }
      actual.add('${location['file']}:${start['line']}:${diagnostic['code']}');
    }
    expected.sort();
    actual.sort();
    if (expected.length != actual.length ||
        List.generate(
          expected.length,
          (index) => expected[index] == actual[index],
        ).contains(false)) {
      stderr.writeln('Analyzer diagnostics do not match for ${fixture.path}.');
      stderr.writeln('Expected:\n${expected.join('\n')}');
      stderr.writeln('Actual:\n${actual.join('\n')}');
      stderr.write(result.stderr);
      exitCode = 1;
      continue;
    }
    stdout.writeln(
      'Passed ${fixture.uri.pathSegments.last}: ${actual.length} expected '
      'diagnostic(s) in ${stopwatch.elapsedMilliseconds} ms.',
    );
  }
}
