// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// simulation_kernel_test.dart
// Tests for how built designs are held for simulation.
//
// 2026 December 30
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

@TestOn('vm')
library;

import 'package:rohd/rohd.dart';
import 'package:rohd/src/signals/signals.dart' show SimulationKernel;
import 'package:test/test.dart';

/// Counts while enabled, and gives part of the count through gates.
class _Counter extends Module {
  Logic get count => output('count');
  Logic get low => output('low');

  _Counter(Logic clk, Logic reset, Logic en) : super(name: 'counter') {
    clk = addInput('clk', clk);
    reset = addInput('reset', reset);
    en = addInput('en', en);
    addOutput('count', width: 80);
    final next = Logic(name: 'next', width: 80);
    Combinational([
      If(en, then: [next < count + 1], orElse: [next < count]),
    ]);
    Sequential(clk, reset: reset, [count < next]);
    addOutput('low', width: 8) <= count.getRange(0, 8) ^ Const(0x55, width: 8);
  }
}

/// Inverts what it is given.
class _Inverted extends Module {
  Logic get out => output('out');

  _Inverted(Logic a) : super(name: 'inverted') {
    a = addInput('a', a, width: a.width);
    addOutput('out', width: a.width) <= ~a;
  }
}

/// Joins two signals.
class _Joined extends Module {
  Logic get joined => output('joined');

  _Joined(Logic a, Logic b) : super(name: 'joined') {
    a = addInput('a', a, width: a.width);
    b = addInput('b', b, width: b.width);
    addOutput('joined', width: a.width + b.width) <= [a, b].concat();
  }
}

/// Inverts a signal it was given without it being made an input.
class _Unported extends Module {
  Logic get out => output('out');

  _Unported(Logic a) : super(name: 'unported') {
    addOutput('out') <= ~a;
  }
}

/// Has an [_Unported] within it, which is what cannot be built.
class _HasUnported extends Module {
  _HasUnported(Logic a) : super(name: 'has_unported') {
    a = addInput('a', a);
    addOutput('out') <= _Unported(a).out;
  }
}

/// Gives the lowest bits of a signal.
class _Low extends Module {
  Logic get out => output('out');

  _Low(Logic a) : super(name: 'low') {
    a = addInput('a', a, width: a.width);
    addOutput('out', width: 8) <= a.getRange(0, 8);
  }
}

/// What listeners to [a], added before and after a design is made from it by
/// [make], see of the output of the design as [a] changes, where the design
/// is built before that if [build].
Future<List<String>> _seenBy(Logic a, Module Function(Logic a) make,
    {required bool build}) async {
  final seen = <String>[];
  late final Logic out;
  final early = a.glitch
      .listen((change) => seen.add('early ${change.newValue} ${out.value}'));
  final design = make(a);
  out = design.outputs.values.first;
  a.glitch.listen((change) => seen.add('late ${change.newValue} ${out.value}'));
  if (build) {
    await design.build();
  }

  a
    ..put(1)
    ..put(2);
  early.cancel();
  a.put(3);
  return seen;
}

/// The kernel which holds [signal], if one does.
SimulationKernel? _kernelOf(Logic signal) => signal.simulationWire?.kernel;

void main() {
  tearDown(() async {
    await Simulator.reset();
    ModuleServices.instance.reset();
  });

  test('designs built apart are held apart', () async {
    final first = _Inverted(Logic(width: 8));
    final second = _Inverted(Logic(width: 8));
    await first.build();
    await second.build();

    expect(_kernelOf(first.out), isNotNull);
    expect(_kernelOf(second.out), isNotNull);
    expect(_kernelOf(first.out), isNot(same(_kernelOf(second.out))));
  });

  test('a design is held with one whose signal it shares', () async {
    final a = Logic(width: 8)..put(3);
    final first = _Inverted(a);
    await first.build();
    final second = _Inverted(first.out);
    await second.build();

    expect(_kernelOf(second.out), same(_kernelOf(first.out)));
    expect(second.out.value.toInt(), 3);
    a.put(0xf0);
    expect(first.out.value.toInt(), 0x0f);
    expect(second.out.value.toInt(), 0xf0);
  });

  test('listeners to a signal hear of a change in turn with its gates',
      () async {
    final built =
        await _seenBy(Logic(width: 8)..put(0), _Inverted.new, build: true);
    final unbuilt =
        await _seenBy(Logic(width: 8)..put(0), _Inverted.new, build: false);
    expect(built, unbuilt);

    // the one added before the gate hears first, when the gate has yet to
    // drive its output, and no more once it is cancelled
    expect(built, [
      "early 8'h1 8'hff",
      "late 8'h1 8'hfe",
      "early 8'h2 8'hfe",
      "late 8'h2 8'hfd",
      "late 8'h3 8'hfc",
    ]);
  });

  test('listeners to a wide signal hear of a change in turn with its gates',
      () async {
    final built =
        await _seenBy(Logic(width: 70)..put(0), _Low.new, build: true);
    final unbuilt =
        await _seenBy(Logic(width: 70)..put(0), _Low.new, build: false);
    expect(built, unbuilt);
    expect(built, [
      "early ${LogicValue.ofInt(1, 70)} 8'h0",
      "late ${LogicValue.ofInt(1, 70)} 8'h1",
      "early ${LogicValue.ofInt(2, 70)} 8'h1",
      "late ${LogicValue.ofInt(2, 70)} 8'h2",
      "late ${LogicValue.ofInt(3, 70)} 8'h3",
    ]);
  });

  test('a concatenation of signals held apart follows each of them', () async {
    final a = Logic(width: 4)..put(0);
    final b = Logic(width: 4)..put(0);
    final first = _Inverted(a);
    final second = _Inverted(b);
    await first.build();
    await second.build();

    // held with one of them, so that it only listens to the other
    final design = _Joined(first.out, second.out);
    await design.build();
    expect(_kernelOf(second.out), isNot(same(_kernelOf(first.out))));
    expect([_kernelOf(first.out), _kernelOf(second.out)],
        contains(same(_kernelOf(design.joined))));

    for (final (toA, toB) in [(3, 0), (3, 9), (5, 9), (5, 2), (0, 2)]) {
      a.put(toA);
      b.put(toB);
      expect(design.joined.value.toInt(), (~toA & 0xf) << 4 | (~toB & 0xf),
          reason: '$toA and $toB');
    }
  });

  test('what a design which could not be built left is not held with the next',
      () async {
    final a = Logic();
    await expectLater(
        _HasUnported(a).build, throwsA(isA<PortRulesViolationException>()));

    final design = _Inverted(Logic(width: 8));
    await design.build();
    expect(_kernelOf(design.out), isNotNull);
    expect(_kernelOf(a), isNull);
  });

  test('designs simulate again after the simulator is reset within a tick',
      () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic()..put(1);
    final en = Logic()..put(1);
    final built = _Counter(clk, reset, en);
    final unbuilt = _Counter(clk, reset, en);
    await built.build();

    // the simulator is reset at the end of a tick with an edge in it, when
    // what the edge changed has yet to be sampled for the next
    Simulator.registerAction(22, () => reset.put(0));
    Simulator.registerAction(
        45, () => Simulator.injectEndOfTickAction(Simulator.reset));
    await Simulator.run();
    await Simulator.reset();
    final atReset = built.count.value.toInt();
    expect(atReset, greaterThan(0));
    expect(unbuilt.count.value.toInt(), atReset);

    // the clock runs again once it changes, and the edges count from what
    // the count was, as they only do once that has been sampled, and an
    // input may change between edges, as it only may if no edge is still
    // taken to be in the same tick
    clk.put(~clk.value);
    Simulator.registerAction(52, () => en.put(0));
    Simulator.registerAction(72, () => en.put(1));
    Simulator.setMaxSimTime(200);
    await Simulator.run();
    expect(built.count.value.toInt(), greaterThan(atReset + 10));
    expect(unbuilt.count.value, built.count.value);
    expect(built.low.value.toInt(), built.count.value.toInt() & 0xff ^ 0x55);
  });

  test('a design which has been simulated is forgotten when it is dropped',
      () async {
    // only weakly, so that nothing here keeps a design
    Future<List<WeakReference<Object>>> simulate() async {
      final clk = SimpleClockGenerator(10).clk;
      final reset = Logic()..put(1);
      final en = Logic()..put(1);
      final design = _Counter(clk, reset, en);
      await design.build();
      Simulator.registerAction(22, () => reset.put(0));
      Simulator.setMaxSimTime(300);
      await Simulator.run();
      expect(design.count.value.toInt(), greaterThan(10));
      expect(design.low.value.toInt(), isNot(0x55));

      final kernel = _kernelOf(design.low)!;
      await Simulator.reset();
      ModuleServices.instance.reset();
      return [WeakReference(design), WeakReference(kernel)];
    }

    final dropped = [
      for (var i = 0; i < 3; i++) ...await simulate(),
    ];

    // make garbage until what was dropped has been collected with it
    var garbage = <List<int>>[];
    for (var i = 0;
        i < 2000 && dropped.any((reference) => reference.target != null);
        i++) {
      garbage.add(List.filled(1 << 18, i));
      if (garbage.length > 16) {
        garbage = [];
      }
      await Future<void>.delayed(Duration.zero);
    }

    expect(dropped.where((reference) => reference.target != null), isEmpty);
  });
}
