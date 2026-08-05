// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// inspector_service_test.dart
// Unit tests for the module-tree diagnostics payload consumed by DevTools.
//
// 2026 July 17
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:convert';

import 'package:rohd/rohd.dart';
import 'package:rohd/src/diagnostics/inspector_service.dart';
import 'package:test/test.dart';

void main() {
  tearDown(ModuleServices.instance.reset);

  group('ModuleTree.hierarchyJson', () {
    test('reports a failure payload before a root module is built', () {
      ModuleServices.instance.reset();

      final payload =
          jsonDecode(ModuleTree.instance.hierarchyJson) as Map<String, dynamic>;

      expect(payload, {
        'status': 'fail',
        'reason': 'module not yet build',
      });
    });

    test('serializes the built hierarchy consumed by DevTools', () async {
      final top = _DiagnosticTop(Logic(width: 4));
      await top.build();

      final payload =
          jsonDecode(ModuleTree.instance.hierarchyJson) as Map<String, dynamic>;
      final inputs = payload['inputs'] as Map<String, dynamic>;
      final outputs = payload['outputs'] as Map<String, dynamic>;
      final subModules = payload['subModules'] as List<dynamic>;
      final child = subModules.single as Map<String, dynamic>;

      expect(payload['name'], 'top');
      expect(inputs['a'], {
        'name': 'a',
        'width': 4,
        'value': isA<String>(),
      });
      expect(outputs['y'], {
        'name': 'y',
        'width': 4,
        'value': isA<String>(),
      });
      expect(child['name'], 'child');
      expect(
        ((child['inputs'] as Map<String, dynamic>)['a']
            as Map<String, dynamic>)['width'],
        4,
      );
      expect(
        ((child['outputs'] as Map<String, dynamic>)['y']
            as Map<String, dynamic>)['width'],
        4,
      );
      expect(child['subModules'], isEmpty);
    });
  });
}

class _DiagnosticTop extends Module {
  _DiagnosticTop(Logic a) : super(name: 'top') {
    a = addInput('a', a, width: a.width);
    final y = addOutput('y', width: a.width);
    y <= _DiagnosticChild(a).y;
  }
}

class _DiagnosticChild extends Module {
  Logic get y => output('y');

  _DiagnosticChild(Logic a) : super(name: 'child') {
    a = addInput('a', a, width: a.width);
    final y = addOutput('y', width: a.width);
    y <= a;
  }
}
