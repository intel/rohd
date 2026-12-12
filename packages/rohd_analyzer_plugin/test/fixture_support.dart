// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// fixture_support.dart
// Resolve shared integration fixtures for analyzer rule unit tests.
//
// 2026 December 7
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:io';
import 'dart:isolate';

import 'package:analyzer/dart/analysis/analysis_context_collection.dart';
import 'package:analyzer/dart/analysis/results.dart';

Future<ResolvedUnitResult> resolveFixture(String name) async {
  final plugin = await Isolate.resolvePackageUri(
    Uri.parse('package:rohd_analyzer_plugin/main.dart'),
  );
  if (plugin == null || plugin.scheme != 'file') {
    throw StateError('Cannot locate the ROHD analyzer plugin package.');
  }
  final project = File.fromUri(
    plugin.resolve('../test/fixtures/rohd_app/pubspec.yaml'),
  ).parent;
  if (!File('${project.path}/.dart_tool/package_config.json').existsSync()) {
    throw StateError(
      'Run dart pub get in ${project.path} before running fixture tests.',
    );
  }
  final path = '${project.path}/lib/$name.dart';
  final collection = AnalysisContextCollection(includedPaths: [project.path]);
  final result = await collection
      .contextFor(path)
      .currentSession
      .getResolvedUnit(path);
  if (result is! ResolvedUnitResult) {
    throw StateError('Unable to resolve fixture $path: $result');
  }
  return result;
}
