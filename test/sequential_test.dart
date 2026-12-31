// Copyright (C) 2021-2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// sequential_test.dart
// Unit test for Sequential
//
// 2022 January 31
// Author: Max Korbel <max.korbel@intel.com>

// Substantial portion of test contributed by wswongat in https://github.com/intel/rohd/issues/79
// Max Korbel <max.korbel@intel.com>

import 'dart:async';

import 'package:rohd/rohd.dart';
import 'package:rohd/src/utilities/simcompare.dart';
import 'package:test/test.dart';

class DelaySignal extends Module {
  Logic get out => output('out');

  final int bitWidth;
  final int depth;

  DelaySignal(Logic en, Logic inputVal,
      {this.bitWidth = 4, this.depth = 5, super.name = 'movingSum'}) {
    en = addInput('en', en);
    inputVal = addInput('inputVal', inputVal, width: bitWidth);
    final clk = SimpleClockGenerator(10).clk;
    final z = List<Logic>.generate(
        depth, (index) => Logic(width: bitWidth, name: 'z$index'));

    final out = addOutput('out', width: bitWidth);

    final zList = <Conditional>[z[0] < inputVal];
    for (var i = 0; i < z.length; i++) {
      if (i == z.length - 1) {
        zList.add(out < z[i]);
      } else {
        zList.add(z[i + 1] < z[i]);
      }
    }

    Sequential(clk, [
      If.block([
        Iff(en, zList),
        Else([
          out < 0,
        ])
      ])
    ]);
  }
}

class ShorthandSeqModule extends Module {
  final bool useArrays;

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

  ShorthandSeqModule(Logic reset,
      {this.useArrays = false,
      int initialVal = 16,
      bool doubleResetError = false})
      : super(name: 'shorthandmodule') {
    reset = addInput('reset', reset);

    final piOut = addOutput('piOut', width: 8);
    final pdOut = addOutput('pdOut', width: 8);
    final maOut = addOutput('maOut', width: 8);
    final daOut = addOutput('daOut', width: 8);

    final clk = SimpleClockGenerator(10).clk;

    Sequential(
      clk,
      [
        piOut.incr(),
        pdOut.decr(),
        maOut.mulAssign(2),
        daOut.divAssign(2),
      ],
      reset: reset,
      resetValues: {
        piOut: initialVal,
        pdOut: initialVal,
        maOut: initialVal,
        daOut: initialVal,
        if (useArrays && doubleResetError) daOut.elements[0]: initialVal,
      },
    );
  }
}

class SeqResetValTypes extends Module {
  SeqResetValTypes(Logic reset, Logic i) : super(name: 'seqResetValTypes') {
    reset = addInput('reset', reset);
    i = addInput('i', i, width: 8);
    final clk = SimpleClockGenerator(10).clk;

    final a = addOutput('a', width: 8); // int
    final b = addOutput('b', width: 8); // LogicValue
    final c = addOutput('c', width: 8); // Logic
    final d = addOutput('d', width: 8); // none

    Sequential(
      clk,
      reset: reset,
      resetValues: {
        a: 7,
        b: LogicValue.ofInt(12, 8),
        c: i,
      },
      [
        a < 8,
        b < LogicValue.ofInt(13, 8),
        c < i + 1,
        d < 4,
      ],
    );
  }
}

class NegedgeTriggeredSeq extends Module {
  NegedgeTriggeredSeq(Logic a) {
    a = addInput('a', a);
    final b = addOutput('b');
    final clk = SimpleClockGenerator(10).clk;

    Sequential.multi(
      [],
      negedgeTriggers: [~clk],
      [b < a],
    );
  }
}

class BothTriggeredSeq extends Module {
  BothTriggeredSeq(Logic reset) {
    reset = addInput('reset', reset);
    final b = addOutput('b', width: 8);
    final clk = SimpleClockGenerator(10).clk;

    Sequential.multi(
      [clk],
      reset: reset,
      negedgeTriggers: [clk],
      [b < b + 1],
    );
  }
}

class ExternallyClockedSeq extends Module {
  ExternallyClockedSeq(Logic clk, {List<Conditional>? conditionals}) {
    clk = addInput('clk', clk);
    final out = addOutput('out');

    Sequential(clk, conditionals ?? [out < 1]);
  }
}

/// A flop for each of the clocks, of an input of its own, which the reset
/// triggers too if there is one.
class FlopPerClock extends Module {
  FlopPerClock(List<Logic> clocks, List<Logic> data, {Logic? reset}) {
    if (reset != null) {
      reset = addInput('reset', reset);
    }
    for (var i = 0; i < clocks.length; i++) {
      final clk = addInput('clk$i', clocks[i]);
      final d = addInput('d$i', data[i]);
      final q = addOutput('q$i');
      if (reset == null) {
        Sequential(clk, [q < d]);
      } else {
        Sequential.multi([clk, reset], [q < d]);
      }
    }
  }
}

class StateErrorConditional extends Conditional {
  @override
  final List<Conditional> conditionals = const [];

  @override
  final List<Logic> drivers = const [];

  @override
  final List<Logic> receivers = const [];

  @override
  List<Logic> calculateReceivers() => const [];

  @override
  Map<Logic, Logic> processSsa(Map<Logic, Logic> currentMappings,
          {required int context}) =>
      currentMappings;

  @override
  void execute(Set<Logic>? drivenSignals, void Function(Logic)? guard) {
    throw StateError('execution failed');
  }

  @override
  String verilogContents(int indent, Map<String, String> inputsNameMap,
          Map<String, String> outputsNameMap, String assignOperator) =>
      '';
}

void main() {
  tearDown(() async {
    await Simulator.reset();
  });

  test('reset handles pending sequential execution', () async {
    final clk = Logic();
    final dut = ExternallyClockedSeq(clk);
    await dut.build();

    clk.put(1);
    await Simulator.reset();
    await Future<void>.delayed(Duration.zero);
  });

  test('StateError during sequential execution is propagated', () async {
    final clk = Logic()..put(0);
    final dut = ExternallyClockedSeq(
      clk,
      conditionals: [StateErrorConditional()],
    );
    await dut.build();

    final error = Completer<Object>();
    runZonedGuarded(() {
      clk.put(1);
      Simulator.registerAction(1, () {});
      unawaited(Simulator.run());
    }, (caughtError, _) => error.complete(caughtError));

    await expectLater(error.future, completion(isA<StateError>()));
  });

  test('failure of one sequential does not stop others on the same edge',
      () async {
    final clk = Logic()..put(0);
    final failing = ExternallyClockedSeq(
      clk,
      conditionals: [StateErrorConditional()],
    );
    final working = ExternallyClockedSeq(clk);
    await failing.build();
    await working.build();

    final error = Completer<Object>();
    runZonedGuarded(() {
      clk.put(1);
      Simulator.registerAction(1, () {});
      unawaited(Simulator.run());
    }, (caughtError, _) => error.complete(caughtError));

    await expectLater(error.future, completion(isA<StateError>()));
    expect(working.output('out').value, LogicValue.one);
  });

  test('simple pipeline', () async {
    final dut = DelaySignal(
      Logic(),
      Logic(width: 4),
    );
    await dut.build();

    final vectors = [
      Vector({'inputVal': 0, 'en': 1}, {}),
      Vector({'inputVal': 1, 'en': 0}, {}),
      Vector({'inputVal': 2, 'en': 0}, {}),
      Vector({'inputVal': 3, 'en': 1}, {}),
      Vector({'inputVal': 4, 'en': 1}, {}),
      Vector({'inputVal': 5, 'en': 1}, {}),
      Vector({'inputVal': 6, 'en': 1}, {}),
      Vector({'inputVal': 7, 'en': 1}, {}),
      Vector({'inputVal': 8, 'en': 1}, {'out': 0}),
      Vector({'inputVal': 9, 'en': 1}, {'out': 3}),
      Vector({}, {'out': 4}),
      Vector({}, {'out': 5}),
    ];
    await SimCompare.checkFunctionalVector(dut, vectors);
    SimCompare.checkIverilogVector(dut, vectors);
  });

  group('shorthand with sequential', () {
    Future<void> testShorthand(
        {required bool useArrays, bool doubleResetError = false}) async {
      final mod = ShorthandSeqModule(Logic(),
          useArrays: useArrays, doubleResetError: doubleResetError);
      await mod.build();

      final vectors = [
        Vector({'reset': 1}, {}),
        Vector(
            {'reset': 1}, {'piOut': 16, 'pdOut': 16, 'maOut': 16, 'daOut': 16}),
        Vector(
            {'reset': 0}, {'piOut': 16, 'pdOut': 16, 'maOut': 16, 'daOut': 16}),
        Vector(
            {'reset': 0}, {'piOut': 17, 'pdOut': 15, 'maOut': 32, 'daOut': 8}),
      ];

      // await SimCompare.checkFunctionalVector(mod, vectors);
      SimCompare.checkIverilogVector(mod, vectors);
    }

    test('normal logic', () async {
      await testShorthand(useArrays: false);
    });

    test('arrays', () async {
      await testShorthand(useArrays: true);
    });

    test('arrays with double reset error', () {
      expect(testShorthand(useArrays: true, doubleResetError: true),
          throwsException);
    });
  });

  test('reset and value types', () async {
    final dut = SeqResetValTypes(
      Logic(),
      Logic(width: 8),
    );
    await dut.build();

    final vectors = [
      Vector({'reset': 1, 'i': 17}, {}),
      Vector({'reset': 1}, {'a': 7, 'b': 12, 'c': 17, 'd': 0}),
      Vector({'reset': 0}, {'a': 7, 'b': 12, 'c': 17, 'd': 0}),
      Vector({'reset': 0}, {'a': 8, 'b': 13, 'c': 18, 'd': 4}),
    ];

    await SimCompare.checkFunctionalVector(dut, vectors);
    SimCompare.checkIverilogVector(dut, vectors);
  });

  test('negedge triggered flop', () async {
    final mod = NegedgeTriggeredSeq(Logic());
    await mod.build();

    final sv = mod.dumpSystemVerilog();
    expect(sv, contains('always_ff @(negedge'));

    final vectors = [
      Vector({'a': 0}, {}),
      Vector({'a': 1}, {'b': 0}),
      Vector({'a': 0}, {'b': 1}),
    ];

    await SimCompare.checkFunctionalVector(mod, vectors);
    SimCompare.checkIverilogVector(mod, vectors);
  });

  test('multiple triggers, both edges', () async {
    final mod = BothTriggeredSeq(Logic());
    await mod.build();

    final vectors = [
      Vector({'reset': 1}, {}),
      Vector({'reset': 1}, {'b': 0}),
      Vector({'reset': 0}, {'b': 0}),
      Vector({}, {'b': 2}),
      Vector({}, {'b': 4}),
      Vector({}, {'b': 6}),
    ];

    await SimCompare.checkFunctionalVector(mod, vectors);
    SimCompare.checkIverilogVector(mod, vectors);
  });

  test('negedge trigger actually occurs on negedge', () async {
    final clk = Logic()..put(0);

    final a = Logic()..put(1);
    final b = Logic();

    Sequential.multi([], negedgeTriggers: [clk], [b < a]);

    Simulator.registerAction(20, () => clk.put(1));

    Simulator.registerAction(30, () => expect(b.value, LogicValue.z));

    Simulator.registerAction(40, () => clk.put(0));

    Simulator.registerAction(50, () => expect(b.value, LogicValue.one));

    await Simulator.run();
  });

  test('sequential validates trigger configuration', () {
    expect(
      () => Sequential.multi([], []),
      throwsA(isA<IllegalConfigurationException>()),
    );
    expect(
      () => Sequential.multi([Logic(width: 2)], []),
      throwsA(isA<Exception>()),
    );
  });

  test('invalid trigger after valid trigger still causes x prop', () async {
    final c1 = Logic()..put(0);
    final c2 = Logic()..put(LogicValue.x);

    final a = Logic()..put(1);
    final b = Logic();

    Sequential.multi([c1, c2], [b < a]);

    Simulator.registerAction(20, () => c1.put(1));

    Simulator.registerAction(30, () => expect(b.value, LogicValue.x));

    await Simulator.run();
  });

  test('invalid trigger causes x prop on the other edge of a valid trigger',
      () async {
    final c1 = Logic()..put(1);
    final c2 = Logic()..put(LogicValue.x);

    final a = Logic()..put(1);
    final b = Logic();

    Sequential.multi([c1, c2], [b < a]);

    Simulator.registerAction(10, () => expect(b.value, LogicValue.z));

    Simulator.registerAction(20, () => c1.put(0));

    Simulator.registerAction(30, () => expect(b.value, LogicValue.x));

    await Simulator.run();
  });

  test('trigger which falls and rises within a tick is not an edge', () async {
    final clk = Logic()..put(0);

    final a = Logic()..put(1);
    final b = Logic();

    Sequential(clk, [b < a]);

    Simulator.registerAction(10, () => clk.put(1));
    Simulator.registerAction(20, () {
      expect(b.value, LogicValue.one);
      a.put(0);
    });

    Simulator.registerAction(30, () {
      clk
        ..put(0)
        ..put(1);
    });
    Simulator.registerAction(40, () => expect(b.value, LogicValue.one));

    Simulator.registerAction(50, () => clk.put(0));
    Simulator.registerAction(60, () => clk.put(1));
    Simulator.registerAction(70, () => expect(b.value, LogicValue.zero));

    await Simulator.run();
  });

  group('input changed by a tick begun as another completes', () {
    // A test which waits for an edge continues while those listening for the
    // tick to complete are being told, so a tick it begins there has its
    // changes noted before the tick of the edge is over with. The change is
    // not to be taken as within the tick of the next edge, which would make
    // what is sampled unknown.

    Future<void> changeAndTick(Logic d) async {
      d.inject(1);
      await Simulator.tick();
    }

    test('after the edge a flop does not respond to', () async {
      final clk = SimpleClockGenerator(10).clk;
      final d = Logic()..put(0);
      final mod = FlopPerClock([clk], [d]);
      await mod.build();
      unawaited(Simulator.run());

      await clk.nextPosedge;
      await clk.nextNegedge;
      await changeAndTick(d);
      await clk.nextPosedge;
      expect(mod.output('q0').value, LogicValue.one);

      await Simulator.endSimulation();
    });

    test('after the edge a block of several triggers does not respond to',
        () async {
      final clk = SimpleClockGenerator(10).clk;
      final d = Logic()..put(0);
      final mod = FlopPerClock([clk], [d], reset: Logic()..put(0));
      await mod.build();
      unawaited(Simulator.run());

      await clk.nextPosedge;
      await clk.nextNegedge;
      await changeAndTick(d);
      await clk.nextPosedge;
      expect(mod.output('q0').value, LogicValue.one);

      await Simulator.endSimulation();
    });

    test('after the edge of the clock of another flop', () async {
      final clk = SimpleClockGenerator(10).clk;
      final laterClk = Logic()..put(0);
      final d = Logic()..put(0);
      final mod = FlopPerClock([clk, laterClk], [Const(0), d]);
      await mod.build();
      Simulator.registerAction(17, () => laterClk.put(1));
      unawaited(Simulator.run());

      await clk.nextPosedge;
      await clk.nextPosedge;
      expect(Simulator.time, 15);
      await changeAndTick(d);
      await laterClk.nextPosedge;
      expect(mod.output('q1').value, LogicValue.one);

      await Simulator.endSimulation();
    });

    test('after the clock of another flop becomes valid', () async {
      final unknownClk = Logic();
      final laterClk = Logic()..put(0);
      final d = Logic()..put(0);
      final mod = FlopPerClock([unknownClk, laterClk], [Const(0), d]);
      await mod.build();
      Simulator.registerAction(12, () => unknownClk.put(0));
      Simulator.registerAction(17, () => laterClk.put(1));
      unawaited(Simulator.run());

      await unknownClk.nextChanged;
      expect(Simulator.time, 12);
      await changeAndTick(d);
      await laterClk.nextPosedge;
      expect(mod.output('q1').value, LogicValue.one);

      await Simulator.endSimulation();
    });
  });
}
