// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause

@TestOn('vm')
library;

import 'package:analysis_server_plugin/registry.dart';

import 'package:analyzer/error/error.dart';
import 'package:rohd_analyzer_plugin/main.dart';
import 'package:rohd_analyzer_plugin/src/avoid_mutating_const_rule.dart';
import 'package:rohd_analyzer_plugin/src/non_port_public_hardware_rule.dart';
import 'package:rohd_analyzer_plugin/src/ssa_read_before_write_rule.dart';
import 'package:test/test.dart';

import 'fixture_support.dart';

void main() {
  test(
    'reports the ROHD-HCL add/index regression for inject and put',
    () async {
      expect(await _violations('const_list_mutations'), ['inject', 'put']);
    },
  );

  test(
    'reports direct, typed alias, alias chain, and generated list',
    () async {
      expect(await _violations('const_alias_mutations'), [
        'inject',
        'put',
        'inject',
      ]);
    },
  );

  test('suppresses mutable, mixed, unknown, and invalidated aliases', () async {
    expect(await _violations('unknown_const_provenance'), ['inject']);
  });

  test('ignores unrelated Const and similarly named methods', () async {
    expect(await _violations('unrelated_const'), ['inject']);
  });

  test('plugin adopts all warning rules', () {
    final rules = rohdWarningRules();

    expect(rules, hasLength(3));
    expect(rules.whereType<NonPortPublicHardwareRule>(), hasLength(1));
    expect(rules.whereType<AvoidMutatingConstRule>(), hasLength(1));
    expect(rules.whereType<SsaReadBeforeWriteRule>(), hasLength(1));
  });

  test('plugin registers the H001 Quick Fix', () {
    final registry = _CapturingPluginRegistry();

    RohdAnalyzerPlugin().register(registry);

    expect(
      registry.fixRegistrations,
      contains('non_port_public_hardware'),
    );
  });
}

class _CapturingPluginRegistry implements PluginRegistry {
  final fixRegistrations = <String>[];

  @override
  dynamic noSuchMethod(Invocation invocation) {
    if (invocation.memberName == #registerFixForRule) {
      final code = invocation.positionalArguments.first as DiagnosticCode;
      fixRegistrations.add(code.lowerCaseName);
      return null;
    }
    return null;
  }
}

Future<List<String>> _violations(String fixture) async {
  final result = await resolveFixture(fixture);
  final invocations = findConstMutationInvocations(result.unit);
  final lines = result.content.split('\n');
  expect(
    invocations
        .map(
          (invocation) =>
              result.lineInfo.getLocation(invocation.offset).lineNumber,
        )
        .toList(),
    [
      for (var index = 0; index < lines.length; index++)
        if (lines[index].trim() ==
            '// expect: avoid_mutating_const')
          index + 2,
    ],
  );
  return invocations.map((invocation) => invocation.methodName.name).toList();
}
