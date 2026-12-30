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

class _Selected extends Module {
  Logic get out => output('out');
  Logic get other => output('other');

  _Selected(Logic first, Logic second, Logic a, Logic b)
      : super(name: 'selected') {
    first = addInput('first', first);
    second = addInput('second', second);
    a = addInput('a', a, width: 8);
    b = addInput('b', b, width: 8);
    addOutput('out', width: 8);
    addOutput('other', width: 8);
    Combinational([
      other < b,
      If.block([
        Iff(first, [out < a]),
        ElseIf(second, [
          ConditionalGroup([out < b]),
        ]),
        Else([out < 0]),
      ]),
    ]);
  }
}

class _Cased extends Module {
  Logic get out => output('out');
  Logic get prioritized => output('prioritized');
  Logic get partial => output('partial');

  _Cased(Logic sel, Logic a) : super(name: 'cased') {
    sel = addInput('sel', sel, width: 2);
    a = addInput('a', a, width: 8);
    addOutput('out', width: 8);
    addOutput('prioritized', width: 8);
    addOutput('partial', width: 8);
    Combinational([
      Case(sel, [
        CaseItem(Const(0, width: 2), [out < a]),
        CaseItem(Const(1, width: 2), [out < 1]),
      ], defaultItem: [
        out < 2
      ]),
      Case(
          sel,
          [
            CaseItem(Const(0, width: 2), [prioritized < 5]),
          ],
          conditionalType: ConditionalType.priority),
      CaseZ(sel, [
        CaseItem(Const(LogicValue.ofString('1z')), [partial < 7]),
      ], defaultItem: [
        partial < 8
      ]),
    ]);
  }
}

class _UniquelyCased extends Module {
  Logic get out => output('out');
  Logic get inner => output('inner');
  Logic get other => output('other');

  _UniquelyCased(Logic sel, Logic pattern) : super(name: 'uniquelycased') {
    sel = addInput('sel', sel, width: 2);
    pattern = addInput('pattern', pattern, width: 2);
    addOutput('out', width: 8);
    addOutput('inner', width: 8);
    addOutput('other', width: 8);
    Combinational([
      inner < 0,
      other < 9,
      CaseZ(
          sel,
          [
            CaseItem(Const(LogicValue.ofString('1z')), [
              out < 1,
              // looks for its own items while the outer one is part way
              Case(
                  sel,
                  [
                    CaseItem(Const(2, width: 2), [inner < 2]),
                    CaseItem(Const(3, width: 2), [inner < 3]),
                  ],
                  conditionalType: ConditionalType.unique),
            ]),
            CaseItem(Const(1, width: 2), [out < 2]),
            CaseItem(pattern, [out < 3]),
          ],
          conditionalType: ConditionalType.unique),
      other < 4,
    ]);
  }
}

class _PartlyDriven extends Module {
  Logic get whole => output('whole');
  Logic get sometimes => output('sometimes');
  Logic get cased => output('cased');

  _PartlyDriven(Logic a, Logic sel) : super(name: 'partlydriven') {
    a = addInput('a', a);
    sel = addInput('sel', sel, width: 2);
    addOutput('whole', width: 8);
    addOutput('sometimes', width: 8);
    addOutput('cased', width: 8);
    Combinational([
      If(a, then: [whole < 1, sometimes < 2], orElse: [whole < 3]),
    ]);
    Combinational([
      Case(sel, [
        CaseItem(Const(0, width: 2), [cased < 4]),
        CaseItem(Const(1, width: 2), [cased < 5]),
      ]),
    ]);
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

  test('built block selects a branch, and drives x for an unknown condition',
      () async {
    final first = Logic()..put(0);
    final second = Logic()..put(0);
    final a = Logic(width: 8)..put(3);
    final b = Logic(width: 8)..put(7);
    final dut = _Selected(first, second, a, b);
    await dut.build();

    expect(dut.out.value.toInt(), 0);
    second.put(1);
    expect(dut.out.value.toInt(), 7);
    first.put(1);
    expect(dut.out.value.toInt(), 3);

    first.put(LogicValue.x);
    expect(dut.out.value, LogicValue.filled(8, LogicValue.x));
    expect(dut.other.value.toInt(), 7);

    first.put(0);
    second.put(LogicValue.z);
    expect(dut.out.value, LogicValue.filled(8, LogicValue.x));

    second.put(0);
    expect(dut.out.value.toInt(), 0);
  });

  test('built block selects case items, and drives x when it should', () async {
    final sel = Logic(width: 2)..put(0);
    final a = Logic(width: 8)..put(9);
    final dut = _Cased(sel, a);
    await dut.build();

    expect(dut.out.value.toInt(), 9);
    expect(dut.prioritized.value.toInt(), 5);
    expect(dut.partial.value.toInt(), 8);

    sel.put(1);
    expect(dut.out.value.toInt(), 1);
    expect(dut.prioritized.value, LogicValue.filled(8, LogicValue.x));

    sel.put(2);
    expect(dut.out.value.toInt(), 2);
    expect(dut.partial.value.toInt(), 7);

    sel.put(3);
    expect(dut.partial.value.toInt(), 7);

    sel.put(LogicValue.x);
    expect(dut.out.value, LogicValue.filled(8, LogicValue.x));
    expect(dut.prioritized.value, LogicValue.filled(8, LogicValue.x));

    sel.put(0);
    a.put(4);
    expect(dut.out.value.toInt(), 4);
  });

  test('built block drives x where a way through it drives nothing', () async {
    final a = Logic()..put(1);
    final sel = Logic(width: 2)..put(0);
    final dut = _PartlyDriven(a, sel);
    await dut.build();
    final x = LogicValue.filled(8, LogicValue.x);

    expect(dut.whole.value.toInt(), 1);
    expect(dut.sometimes.value.toInt(), 2);
    expect(dut.cased.value.toInt(), 4);

    a.put(0);
    expect(dut.whole.value.toInt(), 3);
    expect(dut.sometimes.value, x);

    sel.put(2);
    expect(dut.cased.value, x);

    a.put(1);
    sel.put(1);
    expect(dut.sometimes.value.toInt(), 2);
    expect(dut.cased.value.toInt(), 5);
  });

  test('built block looks for a second item of a unique case', () async {
    final sel = Logic(width: 2)..put(2);
    final pattern = Logic(width: 2)..put(0);
    final dut = _UniquelyCased(sel, pattern);
    await dut.build();
    final x = LogicValue.filled(8, LogicValue.x);

    // one item matches, and one of those of the case within it
    expect(dut.out.value.toInt(), 1);
    expect(dut.inner.value.toInt(), 2);
    expect(dut.other.value.toInt(), 4);

    sel.put(3);
    expect(dut.out.value.toInt(), 1);
    expect(dut.inner.value.toInt(), 3);

    sel.put(1);
    expect(dut.out.value.toInt(), 2);
    expect(dut.inner.value.toInt(), 0);

    // a second item matches, so everything the case drives is unknown
    pattern.put(1);
    expect(dut.out.value, x);
    expect(dut.inner.value, x);
    expect(dut.other.value.toInt(), 4);

    // nothing can be told from an item which is unknown, even after a match
    pattern.put(LogicValue.x);
    expect(dut.out.value, x);

    // none matches, and there is no default
    pattern.put(3);
    sel.put(0);
    expect(dut.out.value, x);
    expect(dut.inner.value, x);

    pattern.put(0);
    expect(dut.out.value.toInt(), 3);
    expect(dut.inner.value.toInt(), 0);
  });
}
