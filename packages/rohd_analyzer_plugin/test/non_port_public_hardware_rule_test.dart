// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause

@TestOn('vm')
library;

import 'package:analysis_server_plugin/edit/dart/correction_producer.dart';
import 'package:analyzer/analysis_rule/analysis_rule.dart';
import 'package:analyzer/analysis_rule/rule_context.dart';
import 'package:analyzer/analysis_rule/rule_visitor_registry.dart';
import 'package:analyzer/dart/analysis/results.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/diagnostic/diagnostic.dart';
import 'package:analyzer/error/listener.dart';
import 'package:analyzer_plugin/protocol/protocol_common.dart';
import 'package:analyzer_plugin/utilities/change_builder/change_builder_core.dart';
import 'package:rohd_analyzer_plugin/src/non_port_public_hardware_fix.dart';
import 'package:rohd_analyzer_plugin/src/non_port_public_hardware_rule.dart';
import 'package:test/test.dart';

import 'fixture_support.dart';

void main() {
  test(
    'handles a same-name constructor assignment without recursion',
    () async {
      final diagnostics = _fixtureDiagnostics(
        await resolveFixture('unregistered_input'),
      );

      expect(
        diagnostics.map(
          (diagnostic) => diagnostic.diagnosticCode.lowerCaseName,
        ),
        [NonPortPublicHardwareRule.code.lowerCaseName],
      );
    },
  );

  test('accepts a registered input field', () async {
    _expectControlOnly(await resolveFixture('registered_input'));
  });

  test('accepts a registered output getter', () async {
    _expectControlOnly(await resolveFixture('registered_output'));
  });

  test('finds a local port through a cyclic assignment graph', () async {
    _expectControlOnly(await resolveFixture('cyclic_port_aliases'));
  });

  test('accepts an interface member connected as local module ports', () async {
    _expectControlOnly(await resolveFixture('registered_interface'));
  });

  test('accepts a getter accessing a registered port getter', () async {
    _expectControlOnly(await resolveFixture('registered_port_getters'));
  });

  test('accepts a getter accessing a registered inout port', () async {
    _expectControlOnly(await resolveFixture('registered_inout_getter'));
  });

  test('accepts constant-generated hardware without a port', () async {
    _expectControlOnly(await resolveFixture('constant_alias'));
  });

  test('offers @protected for an internal-only hardware collection', () async {
    final result = await resolveFixture('internal_memory');
    final diagnostics = _fixtureDiagnostics(result);
    expect(diagnostics, hasLength(1));

    final diagnostic = diagnostics.single;
    expect(
      nonPortPublicHardwareProtectedFixAnnotation(
        result,
        offset: diagnostic.problemMessage.offset,
        length: diagnostic.problemMessage.length,
      ),
      '@protected\n  ',
    );
    expect(
      NonPortPublicHardwareFix.protectedKind.message,
      'Make field protected because it is not used outside its class',
    );
  });

  test('offers a registered output array for a populated Logic list', () async {
    final result = await resolveFixture('list_output_array');
    final diagnostics = _fixtureDiagnostics(result);
    expect(diagnostics, hasLength(1));

    final diagnostic = diagnostics.single;
    expect(
      nonPortPublicHardwareLeafListFixAvailable(
        result,
        offset: diagnostic.problemMessage.offset,
        length: diagnostic.problemMessage.length,
      ),
      isFalse,
    );
    expect(
      nonPortPublicHardwareArrayFixAvailable(
        result,
        offset: diagnostic.problemMessage.offset,
        length: diagnostic.problemMessage.length,
      ),
      isTrue,
    );
    expect(
      NonPortPublicHardwareFix.arrayOutputKind.message,
      'Convert List<Logic> field to a registered output array',
    );
  });

  test('offers leaf outputs for a list consumed by rconcat', () async {
    final result = await resolveFixture('list_output_leaves');
    final diagnostics = _fixtureDiagnostics(result);
    expect(diagnostics, hasLength(1));

    final diagnostic = diagnostics.single;
    expect(
      nonPortPublicHardwareLeafListFixAvailable(
        result,
        offset: diagnostic.problemMessage.offset,
        length: diagnostic.problemMessage.length,
      ),
      isTrue,
    );
    expect(
      nonPortPublicHardwareArrayFixAvailable(
        result,
        offset: diagnostic.problemMessage.offset,
        length: diagnostic.problemMessage.length,
      ),
      isFalse,
    );
  });

  test(
    'offers leaf outputs for the tutorial list consumed by rswizzle',
    () async {
      final result = await resolveFixture('tutorial_adder_list');
      final diagnostics = _fixtureDiagnostics(result);
      expect(diagnostics, hasLength(1));

      final diagnostic = diagnostics.single;
      expect(
        nonPortPublicHardwareLeafListFixAvailable(
          result,
          offset: diagnostic.problemMessage.offset,
          length: diagnostic.problemMessage.length,
        ),
        isTrue,
      );
    },
  );

  test(
    'accepts a getter backed by individually registered list leaves',
    () async {
      final result = await resolveFixture('registered_output_list');
      _expectControlOnly(result);
    },
  );

  test('offers typed input accessors for structure and array fields', () async {
    final result = await resolveFixture('unregistered_typed_inputs');
    final source = result.content;
    final diagnostics = _fixtureDiagnostics(result);
    expect(diagnostics, hasLength(2));

    for (final diagnostic in diagnostics) {
      expect(
        nonPortPublicHardwareInputFixAvailable(
          result,
          offset: diagnostic.problemMessage.offset,
          length: diagnostic.problemMessage.length,
        ),
        isTrue,
      );
    }
    final diagnostic = diagnostics.first;
    final libraryResult = await result.session.getResolvedLibrary(result.path);
    expect(libraryResult, isA<ResolvedLibraryResult>());
    final context = CorrectionProducerContext.createResolved(
      libraryResult: libraryResult as ResolvedLibraryResult,
      unitResult: result,
      diagnostic: diagnostic,
      selectionOffset: diagnostic.problemMessage.offset,
      selectionLength: diagnostic.problemMessage.length,
    );
    final builder = ChangeBuilder(session: result.session, defaultEol: '\n');
    await NonPortPublicHardwareInputFix(context: context).compute(builder);
    final fileEdit = builder.sourceChange.edits.single;
    final editedSource = SourceEdit.applySequence(source, fileEdit.edits);
    expect(
      editedSource,
      contains(
        "LogicStructure get structPort => inputSource('struct_in') "
        'as LogicStructure;',
      ),
    );
    expect(editedSource, contains('final structPort = LogicStructure('));
    expect(editedSource, isNot(contains(';;')));
    expect(
      editedSource,
      isNot(contains('late final LogicStructure structPort;')),
    );
    expect(
      NonPortPublicHardwareFix.inputKind.message,
      'Convert field to a registered input accessor',
    );
  });

  test('offers a registered inout for a LogicNet field', () async {
    final result = await resolveFixture('unregistered_inout');
    final diagnostics = _fixtureDiagnostics(result);
    expect(diagnostics, hasLength(1));

    final diagnostic = diagnostics.single;
    expect(
      nonPortPublicHardwareInOutFixAvailable(
        result,
        offset: diagnostic.problemMessage.offset,
        length: diagnostic.problemMessage.length,
      ),
      isTrue,
    );
    expect(
      NonPortPublicHardwareFix.inOutKind.message,
      'Convert field to a registered inout port',
    );
  });

  test('prioritizes inout for a LogicNet assigned through addInOut', () async {
    final result = await resolveFixture('driven_inout');
    final diagnostics = _fixtureDiagnostics(result);
    expect(diagnostics, hasLength(1));

    final diagnostic = diagnostics.single;
    expect(
      nonPortPublicHardwareInOutFixAvailable(
        result,
        offset: diagnostic.problemMessage.offset,
        length: diagnostic.problemMessage.length,
      ),
      isTrue,
    );
    expect(
      nonPortPublicHardwareOutputFixAvailable(
        result,
        offset: diagnostic.problemMessage.offset,
        length: diagnostic.problemMessage.length,
      ),
      isFalse,
    );
  });

  test('offers a registered output for an initialized Logic field', () async {
    final result = await resolveFixture('unregistered_output');
    final diagnostics = _fixtureDiagnostics(result);
    expect(diagnostics, hasLength(1));

    final diagnostic = diagnostics.single;
    expect(
      nonPortPublicHardwareOutputFixAvailable(
        result,
        offset: diagnostic.problemMessage.offset,
        length: diagnostic.problemMessage.length,
      ),
      isTrue,
    );
  });

  test('offers an output for a cascaded Logic drive', () async {
    final result = await resolveFixture('cascaded_output');
    final diagnostics = _fixtureDiagnostics(result);
    expect(diagnostics, hasLength(1));

    final diagnostic = diagnostics.single;
    expect(
      nonPortPublicHardwareOutputFixAvailable(
        result,
        offset: diagnostic.problemMessage.offset,
        length: diagnostic.problemMessage.length,
      ),
      isTrue,
    );
  });

  test('offers an output for an internally generated clock field', () async {
    final result = await resolveFixture('generated_clock');
    final diagnostics = _fixtureDiagnostics(result);
    expect(diagnostics, hasLength(1));

    final diagnostic = diagnostics.single;
    expect(
      nonPortPublicHardwareInitializedOutputFixAvailable(
        result,
        offset: diagnostic.problemMessage.offset,
        length: diagnostic.problemMessage.length,
      ),
      isTrue,
    );
  });

  test('offers registered outputs for a generated Logic list', () async {
    final result = await resolveFixture('generated_logic_outputs');
    final diagnostics = _fixtureDiagnostics(result);
    expect(diagnostics, hasLength(1));

    final diagnostic = diagnostics.single;
    expect(
      nonPortPublicHardwareGeneratedListFixAvailable(
        result,
        offset: diagnostic.problemMessage.offset,
        length: diagnostic.problemMessage.length,
      ),
      isTrue,
    );
  });

  test('does not offer generated outputs without a signal name', () async {
    final result = await resolveFixture('generated_unnamed_outputs');
    final diagnostic = _fixtureDiagnostics(result).single;
    expect(
      nonPortPublicHardwareGeneratedListFixAvailable(
        result,
        offset: diagnostic.problemMessage.offset,
        length: diagnostic.problemMessage.length,
      ),
      isFalse,
    );
  });

  test('offers typed outputs for a generated LogicStructure list', () async {
    final result = await resolveFixture('generated_structure_outputs');
    final diagnostics = _fixtureDiagnostics(result);
    expect(diagnostics, hasLength(1));

    final diagnostic = diagnostics.single;
    expect(
      nonPortPublicHardwareGeneratedListFixAvailable(
        result,
        offset: diagnostic.problemMessage.offset,
        length: diagnostic.problemMessage.length,
      ),
      isTrue,
    );
  });
}

void _expectControlOnly(ResolvedUnitResult result) {
  final diagnostics = _fixtureDiagnostics(result);
  expect(diagnostics, hasLength(1));
  final lines = result.content.split('\n');
  final annotation = lines.indexWhere(
    (line) => line.trim() == '// expect: non_port_public_hardware',
  );
  expect(annotation, greaterThanOrEqualTo(0));
  expect(
    result.lineInfo
        .getLocation(diagnostics.single.problemMessage.offset)
        .lineNumber,
    annotation + 2,
  );
}

List<Diagnostic> _fixtureDiagnostics(ResolvedUnitResult result) {
  final unit = result.unit;
  final listener = _CollectingDiagnosticListener();
  final rule = NonPortPublicHardwareRule()
    ..reporter = DiagnosticReporter(listener, unit.declaredFragment!.source);
  final registry = _ClassDeclarationRegistry();
  rule.registerNodeProcessors(registry, _UnusedRuleContext());

  final visitor = registry.visitor;
  expect(visitor, isNotNull);
  for (final declaration in unit.declarations.whereType<ClassDeclaration>()) {
    declaration.accept(visitor!);
  }
  return listener.diagnostics;
}

class _ClassDeclarationRegistry implements RuleVisitorRegistry {
  AstVisitor<void>? visitor;

  @override
  void addClassDeclaration(
    AbstractAnalysisRule rule,
    AstVisitor<void> visitor,
  ) {
    this.visitor = visitor;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _UnusedRuleContext implements RuleContext {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _CollectingDiagnosticListener implements DiagnosticListener {
  final diagnostics = <Diagnostic>[];

  @override
  void onDiagnostic(Diagnostic diagnostic) {
    diagnostics.add(diagnostic);
  }
}
