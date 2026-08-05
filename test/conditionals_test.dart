// Copyright (C) 2021-2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// conditionals_test.dart
// Unit tests for conditional calculations (e.g. always_comb, always_ff)
//
// 2021 May 7
// Author: Max Korbel <max.korbel@intel.com>

import 'dart:async';

import 'package:rohd/rohd.dart';
import 'package:rohd/src/utilities/simcompare.dart';
import 'package:test/test.dart';

class ShorthandAssignModule extends Module {
  final bool useArrays;

  @override
  Logic addInput(String name, Logic x, {int width = 1}) {
    assert(width.isEven, 'if arrays, split width in 2');
    if (useArrays) {
      return super
          .addInputArray(name, x, dimensions: [2], elementWidth: width ~/ 2);
    } else {
      return super.addInput(name, x, width: width);
    }
  }

  @override
  Logic addOutput(String name, {int width = 1}) {
    assert(width.isEven, 'if arrays, split width in 2');
    if (useArrays) {
      return super
          .addOutputArray(name, dimensions: [2], elementWidth: width ~/ 2);
    } else {
      return super.addOutput(name, width: width);
    }
  }

  ShorthandAssignModule(
      Logic preIncr, Logic preDecr, Logic mulAssign, Logic divAssign, Logic b,
      {this.useArrays = false})
      : super(name: 'shorthandmodule') {
    preIncr = addInput('preIncr', preIncr, width: 8);
    preDecr = addInput('preDecr', preDecr, width: 8);
    mulAssign = addInput('mulAssign', mulAssign, width: 8);
    divAssign = addInput('divAssign', divAssign, width: 8);
    b = addInput('b', b, width: 8);

    final piOut = addOutput('piOut', width: 8);
    final pdOut = addOutput('pdOut', width: 8);
    final maOut = addOutput('maOut', width: 8);
    final daOut = addOutput('daOut', width: 8);
    final piOutWithB = addOutput('piOutWithB', width: 8);
    final pdOutWithB = addOutput('pdOutWithB', width: 8);

    Combinational.ssa((s) => [
          s(piOutWithB) < preIncr,
          s(pdOutWithB) < preDecr,
          s(piOut) < preIncr,
          s(pdOut) < preDecr,
          s(maOut) < mulAssign,
          s(daOut) < divAssign,
          // Add these tests
          piOut.incr(s: s),
          pdOut.decr(s: s),
          piOutWithB.incr(s: s, val: b),
          pdOutWithB.decr(s: s, val: b),
          maOut.mulAssign(b, s: s),
          daOut.divAssign(b, s: s)
        ]);
  }
}

class LoopyCombModule extends Module {
  Logic get a => input('a');
  Logic get x => output('x');
  LoopyCombModule(Logic a) : super(name: 'loopycombmodule') {
    a = addInput('a', a);
    final x = addOutput('x');

    Combinational([x < a, x < ~x]);
  }
}

class LoopyCombModuleSsa extends Module {
  Logic get a => input('a');
  Logic get x => output('x');
  LoopyCombModuleSsa(Logic a) : super(name: 'loopycombmodule') {
    a = addInput('a', a);
    final x = addOutput('x');

    Combinational.ssa((s) => [s(x) < a, s(x) < ~s(x)]);
  }
}

class CaseModule extends Module {
  CaseModule(Logic a, Logic b) : super(name: 'casemodule') {
    a = addInput('a', a);
    b = addInput('b', b);
    final c = addOutput('c');
    final d = addOutput('d');
    final e = addOutput('e');

    Combinational([
      Case(
          [b, a].concat(),
          [
            CaseItem(Const(LogicValue.ofString('01')), [c < 1, d < 0]),
            CaseItem(Const(LogicValue.ofString('10')), [c < 1, d < 0])
          ],
          defaultItem: [c < 0, d < 1],
          conditionalType: ConditionalType.unique),
      CaseZ(
          [b, a].rconcat(),
          [
            CaseItem(Const(LogicValue.ofString('1z')), [e < 1])
          ],
          defaultItem: [e < 0],
          conditionalType: ConditionalType.priority)
    ]);
  }
}

class _CaseItemHarness extends Module {
  /// The case result.
  Logic get result => output('result');

  _CaseItemHarness(
    Logic selector, {
    required bool useCaseZ,
    Logic? dynamicItem,
    LogicValue? literalItem,
    bool exactMatch = false,
  })  : assert(
          (dynamicItem == null) != (literalItem == null),
          'Provide exactly one dynamic or literal pattern.',
        ),
        super(definitionName: 'CaseItemHarness') {
    selector = addInput('selector', selector, width: 2);
    final pattern = dynamicItem == null
        ? Const(literalItem)
        : addInput('item', dynamicItem, width: 2);
    final result = addOutput('result');
    final caseBlock = useCaseZ
        ? CaseZ(
            selector,
            [
              CaseItem(pattern, [result < 1]),
            ],
            defaultItem: [result < 0],
          )
        : Case(
            selector,
            [
              CaseItem(pattern, [result < 1]),
            ],
            defaultItem: [result < 0],
            exactMatch: exactMatch,
          );
    Combinational([caseBlock]);
  }
}

class _CaseShorthandHarness extends Module {
  _CaseShorthandHarness(Logic selector, Logic item)
      : super(name: 'exact_case_shorthand') {
    final input = addInput('selector', selector, width: 2);
    final pattern = addInput('item', item, width: 2);
    addOutput('result') <=
        cases(
          input,
          {pattern: 1},
          width: 1,
          defaultValue: 0,
          exactMatch: true,
        );
  }
}

class UniqueCase extends Module {
  UniqueCase(Logic a, Logic b) : super(name: 'UniqueCase') {
    a = addInput('a', a);
    b = addInput('b', b);
    final c = addOutput('c');
    final d = addOutput('d');
    Combinational([
      Case(
          Const(1),
          [
            CaseItem(a, [c < 1, d < 0]),
            CaseItem(b, [c < 1, d < 0])
          ],
          defaultItem: [c < 0, d < 1],
          conditionalType: ConditionalType.unique)
    ]);
  }
}

enum SeqCondModuleType { caseNormal, caseZ, ifNormal }

class ConditionalAssignModule extends Module {
  ConditionalAssignModule(Logic a) : super(name: 'ConditionalAssignModule') {
    a = addInput('a', a, width: a.width);
    final c = addOutput('c', width: a.width);
    Combinational([c < a]);
  }
}

class _FourStateCombinationalParityModule extends Module {
  _FourStateCombinationalParityModule(Logic select, Logic data)
      : super(definitionName: 'FourStateCombinationalParity') {
    select = addInput('select', select);
    data = addInput('data', data, width: data.width);
    final direct = addOutput('direct', width: data.width);
    final ifResult = addOutput('ifResult', width: data.width);
    final caseResult = addOutput('caseResult', width: data.width);

    Combinational([
      direct < data,
      If(select, then: [ifResult < data], orElse: [ifResult < 0]),
      Case(
        select,
        [
          CaseItem(Const(1), [caseResult < data])
        ],
        defaultItem: [caseResult < 0],
      ),
    ]);
    addOutput('muxResult', width: data.width) <=
        mux(select, data, Const(0, width: data.width));
  }
}

class _FourStateSequentialParityModule extends Module {
  _FourStateSequentialParityModule(Logic clk, Logic data)
      : super(definitionName: 'FourStateSequentialParity') {
    clk = addInput('clk', clk);
    data = addInput('data', data, width: data.width);
    final result = addOutput('result', width: data.width);

    Sequential(clk, [result < data]);
  }
}

class _SequentialControlPessimismModule extends Module {
  _SequentialControlPessimismModule(Logic clk, Logic select, Logic data)
      : super(definitionName: 'SequentialControlPessimism') {
    clk = addInput('clk', clk);
    select = addInput('select', select);
    data = addInput('data', data, width: data.width);
    final result = addOutput('result', width: data.width);

    Sequential(
      clk,
      [
        If(select, then: [result < data], orElse: [result < 0]),
      ],
    );
  }
}

class SeqCondModule extends Module {
  Logic get equal => output('equal');
  SeqCondModule(Logic clk, Logic a, {required SeqCondModuleType combType}) {
    a = addInput('a', a, width: 8);
    clk = addInput('clk', clk);

    addOutput('equal');

    final aIncr = a + 1;

    final aIncrDelayed = FlipFlop(clk, aIncr).q;

    final genCase =
        combType == SeqCondModuleType.caseNormal ? Case.new : CaseZ.new;

    Sequential(clk, [
      if (combType == SeqCondModuleType.ifNormal)
        If(aIncr.eq(aIncrDelayed), then: [equal < 1], orElse: [equal < 0])
      else
        genCase(aIncr, [
          CaseItem(aIncrDelayed, [equal < 1])
        ], defaultItem: [
          equal < 0
        ])
    ]);
  }
}

class IfBlockModule extends Module {
  IfBlockModule(Logic a, Logic b) : super(name: 'ifblockmodule') {
    a = addInput('a', a);
    b = addInput('b', b);
    final c = addOutput('c');
    final d = addOutput('d');

    Combinational([
      If.block([
        Iff(a & ~b, [c < 1, d < 0]),
        ElseIf(b & ~a, [c < 1, d < 0]),
        Else([c < 0, d < 1])
      ])
    ]);
  }
}

class IffModule extends Module {
  IffModule(Logic a, Logic b) : super(name: 'Iffmodule') {
    a = addInput('a', a);
    b = addInput('b', b);
    final c = addOutput('c');

    Combinational([
      If(a, then: [c < b])
    ]);
  }
}

class SingleIfBlockModule extends Module {
  SingleIfBlockModule(Logic a) : super(name: 'singleifblockmodule') {
    a = addInput('a', a);
    final c = addOutput('c');

    Combinational([
      If.block([Iff.s(a, c < 1)])
    ]);
  }
}

class ElseIfBlockModule extends Module {
  ElseIfBlockModule(Logic a, Logic b) : super(name: 'ifblockmodule') {
    a = addInput('a', a);
    b = addInput('b', b);
    final c = addOutput('c');
    final d = addOutput('d');

    Combinational([
      If.block([
        ElseIf(a & ~b, [c < 1, d < 0]),
        ElseIf(b & ~a, [c < 1, d < 0]),
        Else([c < 0, d < 1])
      ])
    ]);
  }
}

class SingleElseIfBlockModule extends Module {
  SingleElseIfBlockModule(Logic a) : super(name: 'singleifblockmodule') {
    a = addInput('a', a);
    final c = addOutput('c');
    final d = addOutput('d');

    Combinational([
      If.block([
        ElseIf.s(a, c < 1),
        Else([c < 0, d < 1])
      ])
    ]);
  }
}

class CombModule extends Module {
  CombModule(Logic a, Logic b, Logic d) : super(name: 'combmodule') {
    a = addInput('a', a);
    b = addInput('b', b);
    final y = addOutput('y');
    final z = addOutput('z');
    final x = addOutput('x');

    d = addInput('d', d, width: d.width);
    final q = addOutput('q', width: d.width);

    Combinational([
      If(a, then: [
        y < a,
        z < b,
        x < a & b,
        q < d
      ], orElse: [
        If(b, then: [y < b, z < a, q < 13], orElse: [y < 0, z < 1])
      ])
    ]);
  }
}

class SequentialModule extends Module {
  SequentialModule(Logic a, Logic b, Logic d) : super(name: 'ffmodule') {
    a = addInput('a', a);
    b = addInput('b', b);
    final y = addOutput('y');
    final z = addOutput('z');
    final x = addOutput('x');

    d = addInput('d', d, width: d.width);
    final q = addOutput('q', width: d.width);

    Sequential(SimpleClockGenerator(10).clk, [
      If(a, then: [
        q < d,
        y < a,
        z < b,
        x < ~x // invert x when a
      ], orElse: [
        x < a, // reset x to a when not a
        If(b, then: [y < b, z < a], orElse: [y < 0, z < 1])
      ])
    ]);
  }
}

class PriorityCaseNoMatchModule extends Module {
  Logic get expression => input('expression');
  Logic get out => output('out');

  PriorityCaseNoMatchModule(Logic expression)
      : super(name: 'priority_case_no_match_module') {
    expression = addInput('expression', expression);
    final out = addOutput('out');

    Combinational([
      Case(
        expression,
        [
          CaseItem(Const(1), [out < Const(1)])
        ],
        conditionalType: ConditionalType.priority,
      )
    ]);
  }
}

class SingleIfModule extends Module {
  SingleIfModule(Logic a) : super(name: 'combmodule') {
    a = addInput('a', a);

    final q = addOutput('q');

    Combinational([If.s(a, q < 1)]);
  }
}

class SingleIfOrElseModule extends Module {
  SingleIfOrElseModule(Logic a, Logic b) : super(name: 'combmodule') {
    a = addInput('a', a);
    b = addInput('b', b);

    final q = addOutput('q');
    final x = addOutput('x');

    Combinational([If.s(a, q < 1, x < 1)]);
  }
}

class SingleElseModule extends Module {
  SingleElseModule(Logic a, Logic b) : super(name: 'combmodule') {
    a = addInput('a', a);
    b = addInput('b', b);

    final q = addOutput('q');
    final x = addOutput('x');

    Combinational([
      If.block([Iff.s(a, q < 1), Else.s(x < 1)])
    ]);
  }
}

class SignalRedrivenSequentialModule extends Module {
  SignalRedrivenSequentialModule(Logic a, Logic b, Logic d,
      {required bool allowRedrive})
      : super(name: 'ffmodule') {
    a = addInput('a', a);
    b = addInput('b', b);

    final q = addOutput('q', width: d.width);
    d = addInput('d', d, width: d.width);

    final k = addOutput('k', width: 8);
    Sequential(
        SimpleClockGenerator(10).clk,
        [
          If(a, then: [k < k, q < k, q < d])
        ],
        allowMultipleAssignments: allowRedrive);
  }
}

class SignalRedrivenSequentialModuleWithX extends Module {
  SignalRedrivenSequentialModuleWithX(Logic a, Logic c, Logic d)
      : super(name: 'redrivenwithvalidinvalidsignal') {
    a = addInput('a', a);
    c = addInput('c', c);
    d = addInput('d', d);

    final b = addOutput('b');

    Sequential(
        SimpleClockGenerator(10).clk,
        [
          If(a, then: [b < c]),
          If(d, then: [b < c])
        ],
        allowMultipleAssignments: false);
  }
}

class MultipleConditionalModule extends Module {
  MultipleConditionalModule(Logic a, Logic b)
      : super(name: 'multiplecondmodule') {
    a = addInput('a', a);
    b = addInput('b', b);
    final c = addOutput('c');

    final condOne = c < 1;

    Combinational([
      If.block([ElseIf.s(a, condOne), ElseIf.s(b, condOne)])
    ]);

    Combinational([
      If.block([ElseIf.s(a, condOne), ElseIf.s(b, condOne)])
    ]);
  }
}

class DriveXAfterReadConditional extends Conditional {
  final Logic receiver;

  DriveXAfterReadConditional(this.receiver);

  @override
  List<Conditional> get conditionals => const [];

  @override
  List<Logic> get drivers => const [];

  @override
  List<Logic> get receivers => [receiver];

  @override
  List<Logic> calculateReceivers() => receivers;

  @override
  void execute(Set<Logic>? drivenSignals, void Function(Logic toGuard)? guard) {
    guard!(receiverOutput(receiver));
    driveX(drivenSignals);
  }

  @override
  Map<Logic, Logic> processSsa(
    Map<Logic, Logic> currentMappings, {
    required int context,
  }) =>
      currentMappings;

  @override
  String verilogContents(
    int indent,
    Map<String, String> inputsNameMap,
    Map<String, String> outputsNameMap,
    String assignOperator,
  ) =>
      '';
}

void main() {
  tearDown(() async {
    await Simulator.reset();
  });

  group('invalid case items', () {
    Future<LogicValue> evaluateDynamicPattern({
      required bool useCaseZ,
      required LogicValue pattern,
    }) async {
      final selector = Logic(width: 2);
      final item = Logic(width: 2);
      final dut = _CaseItemHarness(
        selector,
        dynamicItem: item,
        useCaseZ: useCaseZ,
      );
      await dut.build();

      selector.inject(0);
      item.inject(pattern);
      await Simulator.tick();
      return dut.result.value;
    }

    Future<LogicValue> evaluateLiteralPattern(LogicValue pattern) async {
      final selector = Logic(width: 2);
      final dut = _CaseItemHarness(
        selector,
        literalItem: pattern,
        useCaseZ: true,
      );
      await dut.build();

      selector.inject(0);
      await Simulator.tick();
      return dut.result.value;
    }

    Future<LogicValue> evaluateConstantAliasPattern(LogicValue pattern) async {
      final selector = Logic(width: 2);
      final alias = Logic(width: 2)..gets(Const(pattern));
      final dut = _CaseItemHarness(
        selector,
        dynamicItem: alias,
        useCaseZ: true,
      );
      await dut.build();

      selector.inject(0);
      await Simulator.tick();
      return dut.result.value;
    }

    test('dynamic Case patterns containing X or Z drive X', () async {
      for (final pattern in [
        LogicValue.filled(2, LogicValue.x),
        LogicValue.filled(2, LogicValue.z),
      ]) {
        expect(
          await evaluateDynamicPattern(useCaseZ: false, pattern: pattern),
          LogicValue.x,
          reason: 'pattern=$pattern',
        );
      }
    });

    test('exact Case and cases match four-state dynamic patterns', () async {
      for (final shorthand in [false, true]) {
        final selector = Logic(width: 2);
        final item = Logic(width: 2);
        final Module dut;
        if (shorthand) {
          dut = _CaseShorthandHarness(selector, item);
        } else {
          dut = _CaseItemHarness(
            selector,
            dynamicItem: item,
            useCaseZ: false,
            exactMatch: true,
          );
        }
        await dut.build();
        final values = [
          for (final bits in ['00', '01', '0x', '0z', 'xx', 'zz'])
            LogicValue.ofString(bits),
        ];
        final vectors = [
          for (final expression in values)
            for (final pattern in values)
              Vector(
                {'selector': expression, 'item': pattern},
                {'result': expression == pattern ? 1 : 0},
              ),
        ];
        await SimCompare.checkFunctionalVector(dut, vectors);
        SimCompare.checkIverilogVector(dut, vectors);
        await Simulator.reset();
      }
    });

    test('dynamic CaseZ patterns containing X or Z drive X', () async {
      for (final pattern in [
        LogicValue.filled(2, LogicValue.x),
        LogicValue.filled(2, LogicValue.z),
      ]) {
        expect(
          await evaluateDynamicPattern(useCaseZ: true, pattern: pattern),
          LogicValue.x,
          reason: 'pattern=$pattern',
        );
      }
    });

    test('literal CaseZ Z patterns retain wildcard semantics', () async {
      expect(
        await evaluateLiteralPattern(LogicValue.filled(2, LogicValue.z)),
        LogicValue.one,
      );
    });

    test('constant aliases retain CaseZ wildcard semantics', () async {
      expect(
        await evaluateConstantAliasPattern(
          LogicValue.filled(2, LogicValue.z),
        ),
        LogicValue.one,
      );
    });

    test('literal CaseZ X patterns drive X instead of falling through',
        () async {
      expect(
        await evaluateLiteralPattern(LogicValue.filled(2, LogicValue.x)),
        LogicValue.x,
      );
    });
  });

  group('functional', () {
    test('conditional helper objects expose drivers and strings', () {
      final receiver = Logic(name: 'receiver');
      final driver = Logic(name: 'driver');
      final assign = receiver < driver;
      final group = ConditionalGroup([assign]);
      final emptyGroup = ConditionalGroup([]);
      final ifBlock = If.block([
        Iff(Logic(name: 'cond'), [assign]),
        Else([]),
      ]);

      expect(assign.toString(), 'receiver < driver');
      expect(assign.drivers, [driver]);
      expect(assign.receivers, [receiver]);
      expect(group.drivers, [driver]);
      expect(group.receivers, [receiver]);
      expect(group.conditionals, [assign]);
      expect(group.processSsa({}, context: 0), isEmpty);
      expect(emptyGroup.processSsa({}, context: 0), isEmpty);
      expect(ifBlock.toString(), contains('cond'));
      expect(ifBlock.toString(), contains('Else'));
      expect(() => Logic(width: 2) < Logic(width: 3),
          throwsA(isA<PortWidthMismatchException>()));
      expect(() => ElseIf(Logic(width: 2), []),
          throwsA(isA<PortWidthMismatchException>()));
    });

    test('ssa rejects assigning an already-driven signal', () {
      final receiver = Logic(name: 'receiver');

      receiver <= Const(0);

      expect(
        () => Combinational.ssa((s) => [s(receiver) < Const(1)]),
        throwsA(isA<MappedSignalAlreadyAssignedException>()),
      );
    });

    test('driveX reports write-after-read path', () {
      final receiver = Logic(name: 'receiver');

      expect(
        () => Combinational([DriveXAfterReadConditional(receiver)]),
        throwsA(isA<WriteAfterReadException>()),
      );
    });

    test('case helpers validate widths and stringify', () async {
      final item = CaseItem(Const(0), [Logic(name: 'a') < Logic(name: 'b')]);
      final caseBlock = Case(Logic(name: 'selector'), [item]);
      final noMatchModule = PriorityCaseNoMatchModule(Logic());

      expect(item.toString(), contains('a < b'));
      expect(caseBlock.toString(), contains('case(Logic(1): selector'));
      expect(
        () => Case(Logic(width: 2), [CaseItem(Const(0), [])]),
        throwsA(isA<PortWidthMismatchException>()),
      );

      await noMatchModule.build();
      noMatchModule.expression.put(0);
      await Simulator.run();
      expect(noMatchModule.out.value, LogicValue.x);
    });

    group('conditional loopy comb', () {
      test('normal', () async {
        try {
          final mod = LoopyCombModule(Logic());
          await mod.build();
          mod.a.put(1);
          expect(mod.x.value.toInt(), equals(0));
          fail('Expected to throw an exception!');
        } on Exception catch (e) {
          expect(e.runtimeType, WriteAfterReadException);
        }
      });

      test('ssa', () async {
        final mod = LoopyCombModuleSsa(Logic());
        await mod.build();
        mod.a.put(1);
        expect(mod.x.value.toInt(), equals(0));
      });

      test('ssa simcompare', () async {
        final mod = LoopyCombModuleSsa(Logic());
        await mod.build();

        final vectors = [
          Vector({'a': 0}, {'x': 1}),
          Vector({'a': 1}, {'x': 0}),
        ];
        await SimCompare.checkVectors(mod, vectors);
      });
    });

    group('flopped expressions for conditionals', () {
      for (final condType in SeqCondModuleType.values) {
        test(condType.name, () async {
          final clk = SimpleClockGenerator(10).clk;
          final a = Logic(name: 'a', width: 8);
          final mod = SeqCondModule(clk, a, combType: condType);

          a.put(0);

          Simulator.setMaxSimTime(100);

          unawaited(Simulator.run());

          await clk.nextPosedge;
          a.put(1);
          await clk.nextPosedge;
          a.put(2);
          await clk.nextPosedge;

          expect(mod.equal.value.toBool(), false);

          await Simulator.simulationEnded;
        });
      }
    });

    group('bad if blocks', () {
      test('IfBlock with only else fails', () {
        expect(() => If.block([Else([])]), throwsException);
      });

      test('IfBlock with else in the middle fails', () {
        expect(
            () =>
                If.block([ElseIf(Logic(), []), Else([]), ElseIf(Logic(), [])]),
            throwsException);
      });

      test('IfBlock with else at the start fails', () {
        expect(
            () => If.block([Else([]), ElseIf(Logic(), [])]), throwsException);
      });
    });
  });

  group('simcompare', () {
    test('conditional comb', () async {
      final mod = CombModule(Logic(), Logic(), Logic(width: 10));
      await mod.build();
      final vectors = [
        Vector({'a': 0, 'b': 0, 'd': 5},
            {'y': 0, 'z': 1, 'x': LogicValue.x, 'q': LogicValue.x}),
        Vector({'a': 0, 'b': 1, 'd': 6},
            {'y': 1, 'z': 0, 'x': LogicValue.x, 'q': 13}),
        Vector({'a': 1, 'b': 0, 'd': 7}, {'y': 1, 'z': 0, 'x': 0, 'q': 7}),
        Vector({'a': 1, 'b': 1, 'd': 8}, {'y': 1, 'z': 1, 'x': 1, 'q': 8}),
      ];
      await SimCompare.checkVectors(
        mod,
        vectors,
        excludedBackends: const {
          SimCompareBackend.systemc:
              'This case checks four-state unassigned conditional outputs.',
        },
      );
    });

    test('iffblock comb', () async {
      final mod = IfBlockModule(Logic(), Logic());
      await mod.build();
      final vectors = [
        Vector({'a': 0, 'b': 0}, {'c': 0, 'd': 1}),
        Vector({'a': 0, 'b': 1}, {'c': 1, 'd': 0}),
        Vector({'a': 1, 'b': 0}, {'c': 1, 'd': 0}),
        Vector({'a': 1, 'b': 1}, {'c': 0, 'd': 1}),
      ];
      await SimCompare.checkVectors(mod, vectors);
    });

    test('if invalid ', () async {
      final mod = IffModule(Logic(), Logic());
      await mod.build();
      final vectors = [
        Vector({'a': 1, 'b': 0}, {'c': 0}),
        Vector({'a': LogicValue.z, 'b': 1}, {'c': LogicValue.x}),
        Vector({'a': LogicValue.x, 'b': 0}, {'c': LogicValue.x}),
      ];
      await SimCompare.checkFunctionalVector(mod, vectors);
    });

    test('single iffblock comb', () async {
      final mod = SingleIfBlockModule(Logic());
      await mod.build();
      final vectors = [
        Vector({'a': 1}, {'c': 1}),
      ];
      await SimCompare.checkVectors(mod, vectors);
    });

    test('elseifblock comb', () async {
      final mod = ElseIfBlockModule(Logic(), Logic());
      await mod.build();
      final vectors = [
        Vector({'a': 0, 'b': 0}, {'c': 0, 'd': 1}),
        Vector({'a': 0, 'b': 1}, {'c': 1, 'd': 0}),
        Vector({'a': 1, 'b': 0}, {'c': 1, 'd': 0}),
        Vector({'a': 1, 'b': 1}, {'c': 0, 'd': 1}),
      ];
      await SimCompare.checkVectors(mod, vectors);
    });

    test('Conditional assign module with invalid inputs', () async {
      final mod = ConditionalAssignModule(Logic());
      await mod.build();
      final vectors = [
        Vector({'a': 1}, {'c': 1}),
        Vector({'a': 0}, {'c': 0}),
        Vector({'a': LogicValue.z}, {'c': LogicValue.z}),
        Vector({'a': LogicValue.x}, {'c': LogicValue.x}),
      ];
      await SimCompare.checkVectors(
        mod,
        vectors,
        excludedBackends: const {
          SimCompareBackend.systemc:
              'SystemC does not model four-state values.',
        },
      );
    });

    test('Conditional assign module with invalid inputs wider than 1 bit',
        () async {
      final mod = ConditionalAssignModule(Logic(width: 8));
      await mod.build();
      final vectors = [
        Vector({'a': 0xa5}, {'c': 0xa5}),
        Vector({'a': LogicValue.z}, {'c': LogicValue.z}),
        Vector({'a': LogicValue.x}, {'c': LogicValue.x}),
        Vector({'a': LogicValue.ofString('01zzxx10')},
            {'c': LogicValue.ofString('01zzxx10')})
      ];
      await SimCompare.checkVectors(
        mod,
        vectors,
        excludedBackends: const {
          SimCompareBackend.systemc:
              'SystemC does not model four-state values.',
        },
      );
    });

    test('procedural assignments and muxes preserve four-state payloads',
        () async {
      final mod = _FourStateCombinationalParityModule(Logic(), Logic(width: 4));
      await mod.build();
      final value = LogicValue.ofString('01zx');
      final mergedOnUnknownSelect = LogicValue.ofString('0xxx');
      final vectors = [
        Vector(
          {'select': 1, 'data': value},
          {
            'direct': value,
            'ifResult': value,
            'caseResult': value,
            'muxResult': value,
          },
        ),
        Vector(
          {'select': LogicValue.x, 'data': value},
          {'muxResult': mergedOnUnknownSelect},
        ),
        Vector(
          {'select': LogicValue.z, 'data': value},
          {'muxResult': mergedOnUnknownSelect},
        ),
      ];

      await SimCompare.checkVectors(
        mod,
        vectors,
        excludedBackends: const {
          SimCompareBackend.systemc:
              'SystemC does not model four-state values.',
        },
      );
    });

    test('sequential assignments preserve four-state payloads', () async {
      final mod = _FourStateSequentialParityModule(Logic(), Logic(width: 4));
      await mod.build();
      final highImpedance = LogicValue.filled(4, LogicValue.z);
      final mixed = LogicValue.ofString('01zx');
      final vectors = [
        Vector({'clk': 0, 'data': highImpedance}, {}),
        Vector({'clk': 1}, {'result': highImpedance}),
        Vector({'clk': 0, 'data': mixed}, {'result': highImpedance}),
        Vector({'clk': 1}, {'result': mixed}),
      ];

      await SimCompare.checkVectors(
        mod,
        vectors,
        excludedBackends: const {
          SimCompareBackend.systemc:
              'SystemC does not model four-state values.',
        },
      );
    });

    test('unknown combinational controls pessimistically drive X', () async {
      final mod = _FourStateCombinationalParityModule(Logic(), Logic(width: 4));
      await mod.build();
      final data = LogicValue.ofString('1010');
      final unknown = LogicValue.filled(4, LogicValue.x);
      final vectors = [
        Vector(
          {'select': LogicValue.x, 'data': data},
          {
            'direct': data,
            'ifResult': unknown,
            'caseResult': unknown,
          },
        ),
        Vector(
          {'select': LogicValue.z, 'data': data},
          {
            'direct': data,
            'ifResult': unknown,
            'caseResult': unknown,
          },
        ),
      ];

      await SimCompare.checkFunctionalVector(mod, vectors);
    });

    test('unknown sequential controls pessimistically drive X', () async {
      final mod = _SequentialControlPessimismModule(
        Logic(),
        Logic(),
        Logic(width: 4),
      );
      await mod.build();
      final unknown = LogicValue.filled(4, LogicValue.x);
      final vectors = [
        Vector({'clk': 0, 'select': 0, 'data': 0}, {}),
        Vector({'clk': 1}, {'result': 0}),
        Vector({'clk': 0, 'select': LogicValue.x, 'data': 0xa}, {'result': 0}),
        Vector({'clk': 1}, {'result': unknown}),
        Vector({'clk': 0, 'select': LogicValue.z, 'data': 0x5},
            {'result': unknown}),
        Vector({'clk': 1}, {'result': unknown}),
      ];

      await SimCompare.checkFunctionalVector(mod, vectors);
    });

    test('single elseifblock comb', () async {
      final mod = SingleElseIfBlockModule(Logic());
      await mod.build();
      final vectors = [
        Vector({'a': 1}, {'c': 1}),
        Vector({'a': 0}, {'c': 0, 'd': 1}),
      ];
      await SimCompare.checkVectors(mod, vectors);
    });

    test('case comb', () async {
      final mod = CaseModule(Logic(), Logic());
      await mod.build();
      final vectors = [
        Vector({'a': 0, 'b': 0}, {'c': 0, 'd': 1, 'e': 0}),
        Vector({'a': 0, 'b': 1}, {'c': 1, 'd': 0, 'e': 0}),
        Vector({'a': 1, 'b': 0}, {'c': 1, 'd': 0, 'e': 1}),
        Vector({'a': 1, 'b': 1}, {'c': 0, 'd': 1, 'e': 1}),
      ];
      await SimCompare.checkVectors(mod, vectors);
    });

    test('Unique case', () async {
      final mod = UniqueCase(Logic(), Logic());
      await mod.build();
      final vectors = [
        Vector({'a': 0, 'b': 0}, {'c': 0, 'd': 1}),
        Vector({'a': 0, 'b': 1}, {'c': 1, 'd': 0}),
        Vector({'a': 1, 'b': 0}, {'c': 1, 'd': 0}),
        Vector({'a': 1, 'b': 1}, {'c': LogicValue.x, 'd': LogicValue.x}),
      ];
      await SimCompare.checkFunctionalVector(mod, vectors);
    });

    test('conditional ff', () async {
      final mod = SequentialModule(Logic(), Logic(), Logic(width: 8));
      await mod.build();
      final vectors = [
        Vector({'a': 1, 'd': 1}, {}),
        Vector({'a': 0, 'b': 0, 'd': 2}, {'q': 1}),
        Vector({'a': 0, 'b': 1, 'd': 3}, {'y': 0, 'z': 1, 'x': 0, 'q': 1}),
        Vector({'a': 1, 'b': 0, 'd': 4}, {'y': 1, 'z': 0, 'x': 0, 'q': 1}),
        Vector({'a': 1, 'b': 1, 'd': 5}, {'y': 1, 'z': 0, 'x': 1, 'q': 4}),
        Vector({}, {'y': 1, 'z': 1, 'x': 0, 'q': 5}),
      ];
      await SimCompare.checkVectors(mod, vectors);
    });

    test('should return exception if a conditional is used multiple times.',
        () {
      expect(() => MultipleConditionalModule(Logic(), Logic()),
          throwsA(isA<InvalidConditionalException>()));
    });
  });

  test(
      'should return true on simcompare when '
      'execute if.s() for single if...else conditional without orElse.',
      () async {
    final mod = SingleIfModule(Logic());
    await mod.build();
    final vectors = [
      Vector({'a': 1}, {'q': 1})
    ];
    await SimCompare.checkVectors(mod, vectors);
  });

  test(
      'should return true on simcompare when '
      'execute if.s() for single if...else conditional with orElse.', () async {
    final mod = SingleIfOrElseModule(Logic(), Logic());
    await mod.build();
    final vectors = [
      Vector({'a': 1}, {'q': 1}),
      Vector({'a': 0}, {'x': 1}),
    ];
    await SimCompare.checkVectors(mod, vectors);
  });

  test(
      'should return true on simcompare when '
      'execute Else.s() for single else conditional', () async {
    final mod = SingleElseModule(Logic(), Logic());
    await mod.build();
    final vectors = [
      Vector({'a': 1}, {'q': 1}),
      Vector({'a': 0}, {'x': 1}),
    ];
    await SimCompare.checkVectors(mod, vectors);
  });

  test(
      'should return SignalRedrivenException when there are multiple drivers '
      'for a flop when redrive not allowed.', () async {
    final mod = SignalRedrivenSequentialModule(
        Logic(), Logic(), Logic(width: 8),
        allowRedrive: false);
    await mod.build();
    final vectors = [
      Vector({'a': 1, 'd': 1}, {}),
      Vector({'a': 0, 'b': 0, 'd': 2}, {'q': 1}),
    ];

    try {
      await SimCompare.checkFunctionalVector(mod, vectors);
      fail('Exception not thrown!');
    } on Exception catch (e) {
      expect(e.runtimeType, equals(SignalRedrivenException));
    }
  });

  test('should allow redrive when allowed', () async {
    final mod = SignalRedrivenSequentialModule(
        Logic(), Logic(), Logic(width: 8),
        allowRedrive: true);
    await mod.build();
    final vectors = [
      Vector({'a': 1, 'd': 1}, {}),
      Vector({'a': 1, 'b': 0, 'd': 2}, {'q': 1}),
      Vector({'a': 1, 'b': 0, 'd': 3}, {'q': 2}),
    ];

    await SimCompare.checkVectors(mod, vectors);
  });

  test(
      'should return NonSupportedTypeException when '
      'simcompare expected output values has invalid runtime type. ', () async {
    final mod = SequentialModule(Logic(), Logic(), Logic(width: 8));
    await mod.build();
    final vectors = [
      Vector({'a': 1, 'd': 1}, {}),
      Vector({'a': 0, 'b': 0, 'd': 2}, {'q': 7.543}),
    ];

    try {
      await SimCompare.checkFunctionalVector(mod, vectors);
      fail('Exception not thrown!');
    } on Exception catch (e) {
      expect(e.runtimeType, equals(NonSupportedTypeException));
    }
  });

  test(
      'should return SignalRedrivenException when driven with '
      'x signals and valid signals when redrive not allowed.', () async {
    final mod = SignalRedrivenSequentialModuleWithX(Logic(), Logic(), Logic());
    await mod.build();
    final vectors = [
      Vector({'a': LogicValue.x, 'd': 1, 'c': 1}, {'b': LogicValue.z}),
      Vector({'a': 1, 'd': 1, 'c': 1}, {'b': 1}),
    ];

    try {
      await SimCompare.checkFunctionalVector(mod, vectors);
      fail('Exception not thrown!');
    } on Exception catch (e) {
      expect(e.runtimeType, equals(SignalRedrivenException));
    }
  });

  for (final viaReset in [true, false]) {
    test(
        'an unknown ${viaReset ? 'reset' : 'If condition'} is not a repeated '
        'assignment when redrive not allowed', () async {
      final clk = SimpleClockGenerator(10).clk;
      final control = Logic(name: 'control');
      final d = Logic(name: 'd')..put(1);
      final q = Logic(name: 'q');
      // q is assigned once on either path, so driving it unknown while
      // the control is unknown assigns it once as well.
      Sequential(
          clk,
          viaReset
              ? [q < d]
              : [
                  If(control, then: [q < 0], orElse: [q < d])
                ],
          reset: viaReset ? control : null,
          allowMultipleAssignments: false);

      LogicValue? whileUnknown;
      Simulator.registerAction(12, () => whileUnknown = q.value);
      Simulator.registerAction(13, () => control.put(0));
      Simulator.setMaxSimTime(40);
      await Simulator.run();

      expect(whileUnknown, LogicValue.x);
      expect(q.value, LogicValue.one);
    });
  }

  group('shorthand operations', () {
    Future<void> testShorthand(
        {required bool useArrays, required bool useSequential}) async {
      final mod = ShorthandAssignModule(
        Logic(width: 8),
        Logic(width: 8),
        Logic(width: 8),
        Logic(width: 8),
        Logic(width: 8),
        useArrays: useArrays,
      );
      await mod.build();

      final vectors = [
        Vector({
          'preIncr': 5,
          'preDecr': 5,
          'mulAssign': 5,
          'divAssign': 5,
          'b': 5
        }, {
          'piOutWithB': 10,
          'pdOutWithB': 0,
          'piOut': 6,
          'pdOut': 4,
          'maOut': 25,
          'daOut': 1
        }),
        Vector({
          'preIncr': 5,
          'preDecr': 5,
          'mulAssign': 5,
          'divAssign': 5,
          'b': 0
        }, {
          'piOutWithB': 5,
          'pdOutWithB': 5,
          'piOut': 6,
          'pdOut': 4,
          'maOut': 0,
          'daOut': LogicValue.x
        }),
        Vector({
          'preIncr': 0,
          'preDecr': 0,
          'mulAssign': 0,
          'divAssign': 0,
          'b': 5
        }, {
          'piOutWithB': 5,
          'pdOutWithB': 0xfb,
          'piOut': 1,
          'pdOut': 0xff,
          'maOut': 0,
          'daOut': 0
        })
      ];

      await SimCompare.checkFunctionalVector(mod, vectors);
      SimCompare.checkIverilogVector(mod, vectors);
    }

    test('normal logic', () async {
      await testShorthand(useArrays: false, useSequential: false);
    });

    test('arrays', () async {
      await testShorthand(useArrays: true, useSequential: false);
    });
  });
}
