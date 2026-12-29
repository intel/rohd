// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// deferred_combinational_test.dart
// Tests for deferring Combinational execution until changes have propagated.
//
// 2026 December 29
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd/src/utilities/simcompare.dart';
import 'package:test/test.dart';

class _Reconverge extends Module {
  Logic get sum => output('sum');

  _Reconverge(Logic a, Logic b) : super(name: 'reconverge') {
    a = addInput('a', a, width: 8);
    b = addInput('b', b, width: 8);
    addOutput('sum', width: 8);
    Combinational([sum < (a + 1) + (a + 2) + b]);
  }
}

class _Flopped extends Module {
  Logic get sum => output('sum');

  _Flopped(Logic clk, Logic d) : super(name: 'flopped') {
    clk = addInput('clk', clk);
    d = addInput('d', d, width: 8);
    addOutput('sum', width: 8);
    Combinational([sum < flop(clk, d) + flop(clk, d + 1)]);
  }
}

class _DerivedClock extends Module {
  Logic get count => output('count');
  Logic get sampled => output('sampled');

  _DerivedClock(Logic clk, Logic reset) : super(name: 'derivedclock') {
    clk = addInput('clk', clk);
    reset = addInput('reset', reset);
    addOutput('count', width: 8);
    addOutput('sampled', width: 8);

    Sequential(clk, reset: reset, [count < count + 1]);

    final derivedClk = Logic(name: 'derivedClk');
    Combinational([derivedClk < count[0]]);
    sampled <= flop(derivedClk, count);
  }
}

class _CombIncr extends Module {
  Logic get result => output('result');

  _CombIncr(Logic a) : super(name: 'combincr') {
    a = addInput('a', a, width: a.width);
    addOutput('result', width: a.width);
    Combinational([result < a + 1]);
  }
}

class _SsaChain extends Module {
  _SsaChain(Logic a, int depth) : super(name: 'ssachain') {
    a = addInput('a', a, width: a.width);
    final b = addOutput('b', width: a.width);
    final x = Logic(name: 'x', width: a.width);
    Combinational.ssa((s) => [
          s(x) < a,
          for (var i = 0; i < depth; i++) s(x) < _CombIncr(s(x)).result,
          b < s(x),
        ]);
  }
}

class _Inverted extends Module {
  Logic get z => output('z');

  _Inverted(Logic y) : super(name: 'inverted') {
    y = addInput('y', y);
    addOutput('z');
    final x = Logic(name: 'x');
    Combinational([x < ~y]);
    Combinational([z < x]);
  }
}

class _Looped extends Module {
  _Looped(Logic en) : super(name: 'looped') {
    en = addInput('en', en);
    final a = addOutput('a');
    final b = Logic(name: 'b');
    Combinational([a < en & ~b], name: 'first');
    Combinational([b < a], name: 'second');
  }
}

void main() {
  tearDown(() async {
    await Simulator.reset();
  });

  test('inputs which change together cause one execution', () async {
    final a = Logic(width: 8)..put(1);
    final dut = _Reconverge(a, Const(0, width: 8));
    await dut.build();

    var glitches = 0;
    dut.sum.glitch.listen((_) => glitches++);

    a.put(10);

    expect(dut.sum.value.toInt(), 23);
    expect(glitches, 1);
  });

  test('flops which change together cause one execution', () async {
    final dut = _Flopped(SimpleClockGenerator(10).clk, Logic(width: 8)..put(1));
    await dut.build();

    var glitches = 0;
    dut.sum.glitch.listen((_) => glitches++);

    Simulator.setMaxSimTime(20);
    await Simulator.run();

    expect(dut.sum.value.toInt(), 3);
    expect(glitches, 1);
  });

  test('clock derived from combinational logic triggers in the same tick',
      () async {
    final reset = Logic()..put(1);
    final dut = _DerivedClock(SimpleClockGenerator(10).clk, reset);
    await dut.build();

    Simulator.registerAction(7, () => reset.put(0));
    Simulator.registerAction(16, () {
      expect(dut.count.value.toInt(), 1);
      expect(dut.sampled.value.toInt(), 1);
    });
    Simulator.setMaxSimTime(20);
    await Simulator.run();
  });

  test('ssa reads through submodules containing combinationals', () async {
    const depth = 40;
    final dut = _SsaChain(Logic(width: 16), depth);
    await dut.build();

    final vectors = [
      for (final a in [3, 500, 77, 4000]) Vector({'a': a}, {'b': a + depth}),
    ];
    await SimCompare.checkFunctionalVector(dut, vectors);
    SimCompare.checkIverilogVector(dut, vectors);
  });

  test('loop of signals through two blocks throws with a trace', () async {
    final en = Logic()..put(0);
    final dut = _Looped(en);
    await dut.build();

    expect(
        () => en.put(1),
        throwsA(isA<WriteAfterReadException>()
            .having((e) => e.toString(), 'trace', contains('looped.first'))
            .having((e) => e.toString(), 'trace', contains('looped.second'))));
  });

  test('loop which is not visible in the design throws if it oscillates',
      () async {
    final y = Logic()..put(0);
    final dut = _Inverted(y);
    await dut.build();

    dut.z.glitch.listen((_) => y.put(dut.z.value));

    expect(() => y.put(1), throwsA(isA<CombinationalLoopException>()));
  });

  test('pending execution is discarded after an error', () async {
    final a = Logic(width: 8)..put(0);
    final b = Logic(width: 8)..put(0);
    final dut = _Reconverge(a, b);
    await dut.build();

    a.glitch.listen((_) => throw StateError('listener failure'));
    expect(() => a.put(1), throwsStateError);

    b.put(5);
    expect(dut.sum.value.toInt(), 10);
  });
}
