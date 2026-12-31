// Copyright (C) 2021-2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// flop_test.dart
// Unit tests for flip flops
//
// 2021 May 7
// Author: Max Korbel <max.korbel@intel.com>

import 'dart:math';

import 'package:rohd/rohd.dart';
import 'package:rohd/src/utilities/simcompare.dart';
import 'package:test/test.dart';

class FlopTestModule extends Module {
  FlopTestModule(Logic a, {Logic? en, Logic? reset, dynamic resetValue})
      : super(name: 'floptestmodule') {
    a = addInput('a', a, width: a.width);

    if (en != null) {
      en = addInput('en', en);
    }

    if (reset != null) {
      reset = addInput('reset', reset);
    }

    if (resetValue != null && resetValue is Logic) {
      resetValue = addInput('resetValue', resetValue, width: a.width);
    }

    final y = addOutput('y', width: a.width);
    final clk = SimpleClockGenerator(10).clk;

    y <= flop(clk, a, en: en, reset: reset, resetValue: resetValue);
  }
}

void main() {
  tearDown(() async {
    await Simulator.reset();
  });

  group('simcompare', () {
    test('flop bit', () async {
      final ftm = FlopTestModule(Logic());
      await ftm.build();
      final vectors = [
        Vector({'a': 0}, {}),
        Vector({'a': 1}, {'y': 0}),
        Vector({'a': 1}, {'y': 1}),
        Vector({'a': 0}, {'y': 1}),
        Vector({'a': 0}, {'y': 0}),
      ];
      await SimCompare.checkVectors(ftm, vectors);
    });

    test('flop bit with enable', () async {
      final ftm = FlopTestModule(Logic(), en: Logic());
      await ftm.build();
      final vectors = [
        Vector({'a': 0, 'en': 1}, {}),
        Vector({'a': 1, 'en': 1}, {'y': 0}),
        Vector({'a': 1, 'en': 1}, {'y': 1}),
        Vector({'a': 0, 'en': 1}, {'y': 1}),
        Vector({'a': 0, 'en': 1}, {'y': 0}),
        Vector({'a': 1, 'en': 1}, {'y': 0}),
        Vector({'a': 1, 'en': 0}, {'y': 1}),
        Vector({'a': 0, 'en': 0}, {'y': 1}),
        Vector({'a': 0, 'en': 1}, {'y': 1}),
        Vector({'a': 1, 'en': 1}, {'y': 0}),
        Vector({'a': 0, 'en': 0}, {'y': 1}),
        Vector({'a': 1, 'en': 0}, {'y': 1}),
      ];
      await SimCompare.checkVectors(ftm, vectors);
    });

    test('flop bus', () async {
      final ftm = FlopTestModule(Logic(width: 8));
      await ftm.build();
      final vectors = [
        Vector({'a': 0}, {}),
        Vector({'a': 0xff}, {'y': 0}),
        Vector({'a': 0xaa}, {'y': 0xff}),
        Vector({'a': 0x55}, {'y': 0xaa}),
        Vector({'a': 0x1}, {'y': 0x55}),
      ];
      await SimCompare.checkVectors(ftm, vectors);
    });

    test('flop bus with enable', () async {
      final ftm = FlopTestModule(Logic(width: 8), en: Logic());
      await ftm.build();
      final vectors = [
        Vector({'a': 0, 'en': 1}, {}),
        Vector({'a': 0xff, 'en': 1}, {'y': 0}),
        Vector({'a': 0xaa, 'en': 1}, {'y': 0xff}),
        Vector({'a': 0x55, 'en': 1}, {'y': 0xaa}),
        Vector({'a': 0x1, 'en': 1}, {'y': 0x55}),
        Vector({'a': 0, 'en': 1}, {'y': 0x1}),
        Vector({'a': 0xff, 'en': 1}, {'y': 0}),
        Vector({'a': 0xaa, 'en': 1}, {'y': 0xff}),
        Vector({'a': 0x55, 'en': 0}, {'y': 0xaa}),
        Vector({'a': 0x1, 'en': 0}, {'y': 0xaa}),
        Vector({'a': 0x55, 'en': 1}, {'y': 0xaa}),
        Vector({'a': 0x1, 'en': 1}, {'y': 0x55}),
        Vector({'a': 0x55, 'en': 0}, {'y': 0x1}),
        Vector({'a': 0x1, 'en': 1}, {'y': 0x1}),
      ];
      await SimCompare.checkVectors(ftm, vectors);
    });

    test('flop bus reset, no reset value', () async {
      final ftm = FlopTestModule(Logic(width: 8), reset: Logic());
      await ftm.build();
      final vectors = [
        Vector({'reset': 1}, {}),
        Vector({'reset': 0, 'a': 0xa5}, {'y': 0}),
        Vector({'a': 0xff}, {'y': 0xa5}),
        Vector({}, {'y': 0xff}),
      ];
      await SimCompare.checkVectors(ftm, vectors);
    });

    test('flop bus reset, const reset value', () async {
      final ftm = FlopTestModule(
        Logic(width: 8),
        reset: Logic(),
        resetValue: 3,
      );
      await ftm.build();
      final vectors = [
        Vector({'reset': 1}, {}),
        Vector({'reset': 0, 'a': 0xa5}, {'y': 3}),
        Vector({'a': 0xff}, {'y': 0xa5}),
        Vector({}, {'y': 0xff}),
      ];
      await SimCompare.checkVectors(ftm, vectors);
    });

    test('flop bus reset, logic reset value', () async {
      final ftm = FlopTestModule(
        Logic(width: 8),
        reset: Logic(),
        resetValue: Logic(width: 8),
      );
      await ftm.build();
      final vectors = [
        Vector({'reset': 1, 'resetValue': 5}, {}),
        Vector({'reset': 0, 'a': 0xa5}, {'y': 5}),
        Vector({'a': 0xff}, {'y': 0xa5}),
        Vector({}, {'y': 0xff}),
      ];
      await SimCompare.checkVectors(ftm, vectors);
    });

    test('flop bus no reset, const reset value', () async {
      final ftm = FlopTestModule(Logic(width: 8), resetValue: 9);
      await ftm.build();
      final vectors = [
        Vector({}, {}),
        Vector({'a': 0xa5}, {}),
        Vector({'a': 0xff}, {'y': 0xa5}),
        Vector({}, {'y': 0xff}),
      ];
      await SimCompare.checkVectors(ftm, vectors);
    });

    test('flop bus, enable, reset, const reset value', () async {
      final ftm = FlopTestModule(
        Logic(width: 8),
        en: Logic(),
        reset: Logic(),
        resetValue: 12,
      );
      await ftm.build();
      final vectors = [
        Vector({'reset': 1, 'en': 0}, {}),
        Vector({'reset': 0, 'a': 0xa5}, {'y': 12}),
        Vector({}, {'y': 12}),
        Vector({'en': 1}, {'y': 12}),
        Vector({'a': 0xff}, {'y': 0xa5}),
        Vector({}, {'y': 0xff}),
      ];
      await SimCompare.checkVectors(ftm, vectors);
    });

    test('flop rejects multi-bit clock', () {
      expect(
        () => FlipFlop(Logic(width: 2), Logic()),
        throwsA(isA<Exception>()),
      );
    });
  });

  group('built flops sample wide values as unbuilt flops do', () {
    for (final width in [65, 130]) {
      test('width $width', () async {
        final clk = SimpleClockGenerator(10).clk;
        final en = Logic()..put(0);
        final d = Logic(width: width)..put(0);
        final built = _WideFlops(clk, en, d);
        final unbuilt = _WideFlops(clk, en, d);
        await built.build();

        final random = Random(width);
        final five = LogicValue.ofInt(5, width);

        // what each output is seen to change from and to, tick by tick, but
        // for one which nothing watches, whose value before each edge is asked
        // for when the edge has been
        final builtChanges = <String>[];
        final unbuiltChanges = <String>[];
        for (final name in built.outputs.keys) {
          if (name == 'held') {
            continue;
          }
          built.output(name).changed.listen((change) => builtChanges
              .add('$name ${change.previousValue} to ${change.newValue} '
                  'at ${Simulator.time}'));
          unbuilt.output(name).changed.listen((change) => unbuiltChanges
              .add('$name ${change.previousValue} to ${change.newValue} '
                  'at ${Simulator.time}'));
        }
        clk.posedge.listen((_) {
          builtChanges.add('held was ${built.output('held').previousValue}');
          unbuiltChanges
              .add('held was ${unbuilt.output('held').previousValue}');
        });

        for (var cycle = 0; cycle < 120; cycle++) {
          // mostly away from the edge, and now and then on it
          final at = 10 * cycle + (random.nextInt(8) == 0 ? 5 : 2);
          Simulator.registerAction(at, () {
            en.put(random.nextBool());
            if (random.nextInt(4) != 0) {
              d.put(random.nextInt(4) == 0
                  ? five
                  : random.nextLogicValue(
                      width: width,
                      includeInvalidBits: random.nextInt(4) == 0));
            }
          });
          Simulator.registerAction(10 * cycle + 9, () {
            for (final name in built.outputs.keys) {
              expect(built.output(name).value, unbuilt.output(name).value,
                  reason: '$name at ${Simulator.time}');
            }
          });
        }

        Simulator.setMaxSimTime(10 * 120);
        await Simulator.run();
        expect(builtChanges, unbuiltChanges);
        expect(builtChanges, isNotEmpty);
      });
    }
  });
}

/// Flops of values of more than 64 bits, and of parts of them.
class _WideFlops extends Module {
  _WideFlops(Logic clk, Logic en, Logic d) : super(name: 'wide_flops') {
    final width = d.width;
    clk = addInput('clk', clk);
    en = addInput('en', en);
    d = addInput('d', d, width: width);

    final q = addOutput('q', width: width)..gets(flop(clk, d));
    addOutput('held', width: width) <= flop(clk, d, en: en);
    addOutput('joined', width: 2 * width + 1) <= flop(clk, [d, en, q].concat());
    addOutput('part', width: 9) <= flop(clk, d.getRange(width - 9));
    addOutput('chosen', width: width) <= flop(clk, mux(en, d, q));

    // the sample of the whole value is compared, rather than copied, both of
    // an input and of what another flop drives
    final matched = addOutput('matched');
    final matchedLater = addOutput('matchedLater');
    Sequential(clk, [
      Case(d, [
        CaseItem(Const(5, width: width), [matched < 1]),
      ], defaultItem: [
        matched < 0
      ]),
      Case(q, [
        CaseItem(Const(5, width: width), [matchedLater < 1]),
      ], defaultItem: [
        matchedLater < 0
      ]),
    ]);
  }
}
