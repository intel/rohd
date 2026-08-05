// Copyright (C) 2021-2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// bus_test.dart
// Unit tests for bus-related operations
//
// 2021 May 7
// Author: Max Korbel <max.korbel@intel.com>

import 'dart:math';

import 'package:rohd/rohd.dart';
import 'package:rohd/src/utilities/simcompare.dart';
import 'package:test/test.dart';

class SelectTestModule extends Module {
  Logic get selectIndexValue => output('selectIndexValue');
  Logic get selectFromValue => output('selectFromValue');

  SelectTestModule(Logic a1, Logic a2, Logic a3, Logic b, {Logic? defaultValue})
      : super(name: 'selecttestmodule') {
    a1 = addInput('a1', a1, width: a1.width);
    a2 = addInput('a2', a2, width: a2.width);
    a3 = addInput('a3', a3, width: a3.width);
    b = addInput('b', b, width: b.width);

    if (defaultValue != null) {
      defaultValue =
          addInput('defaultValue', defaultValue, width: defaultValue.width);
      selectWithDefaultValue(a1, a2, a3, b, defaultValue);
    } else {
      selectWithoutDefaultValue(a1, a2, a3, b);
    }
  }

  void selectWithoutDefaultValue(Logic a1, Logic a2, Logic a3, Logic b) {
    final selectIndexValue = addOutput('selectIndexValue', width: a1.width);
    final selectFromValue = addOutput('selectFromValue', width: a1.width);

    if (a1.width != a2.width || a1.width != a3.width) {
      throw Exception('a1, a2 and a3 must be same width.');
    }

    final logicList = <Logic>[a1, a2, a3];

    selectIndexValue <= logicList.selectIndex(b);
    selectFromValue <= b.selectFrom(logicList);
  }

  void selectWithDefaultValue(
      Logic a1, Logic a2, Logic a3, Logic b, Logic defaultValue) {
    final selectFromValue = addOutput('selectFromValue', width: a1.width);
    final selectIndexValue = addOutput('selectIndexValue', width: a1.width);

    if (a1.width != a2.width || a1.width != a3.width) {
      throw Exception('a1, a2 and a3 must be same width.');
    }

    final logicList = <Logic>[a1, a2, a3];
    selectFromValue <= b.selectFrom(logicList, defaultValue: defaultValue);
    selectIndexValue <= logicList.selectIndex(b, defaultValue: defaultValue);
  }
}

class BusTestModule extends Module {
  // --- Getters ---
  Logic get aBar => output('a_bar');
  Logic get aAndB => output('a_and_b');
  Logic get aBJoined => output('a_b_joined');
  Logic get a1 => output('a1');
  Logic get aPlusB => output('a_plus_b');

  // Getters for Logic subset test variables
  Logic get aReversed => output('a_reversed');
  // --- Getters for Slicing
  Logic get aShrunk1 => output('a_shrunk1');
  Logic get aShrunk2 => output('a_shrunk2');
  Logic get aShrunk3 => output('a_shrunk3');
  Logic get aNegShrunk1 => output('a_neg_shrunk1');
  Logic get aNegShrunk2 => output('a_neg_shrunk2');
  Logic get aNegShrunk3 => output('a_neg_shrunk3');
  // --- Getters for Reverse Slicing
  Logic get aRSliced1 => output('a_rsliced1');
  Logic get aRSliced2 => output('a_rsliced2');
  Logic get aRSliced3 => output('a_rsliced3');
  Logic get aRNegativeSliced1 => output('a_r_neg_sliced1');
  Logic get aRNegativeSliced2 => output('a_r_neg_sliced2');
  Logic get aRNegativeSliced3 => output('a_r_neg_sliced3');
  // --- Getters for getRange
  Logic get aRange1 => output('a_range1');
  Logic get aRange2 => output('a_range2');
  Logic get aRange3 => output('a_range3');
  Logic get aRange4 => output('a_range4');
  Logic get aNegativeRange1 => output('a_neg_range1');
  Logic get aNegativeRange2 => output('a_neg_range2');
  Logic get aNegativeRange3 => output('a_neg_range3');
  Logic get aNegativeRange4 => output('a_neg_range4');
  // --- Getters for operator[]
  Logic get aOperatorIndexing1 => output('a_operator_indexing1');
  Logic get aOperatorIndexing2 => output('a_operator_indexing2');
  Logic get aOperatorIndexing3 => output('a_operator_indexing3');
  Logic get aOperatorNegIndexing1 => output('a_operator_neg_indexing1');
  Logic get aOperatorNegIndexing2 => output('a_operator_neg_indexing2');
  Logic get aOperatorNegIndexing3 => output('a_operator_neg_indexing3');

  BusTestModule(Logic a, Logic b) : super(name: 'bustestmodule') {
    // --- Declaration ---
    if (a.width != b.width) {
      throw Exception('a and b must be same width, but found "$a" and "$b".');
    }
    if (a.width <= 3) {
      throw Exception('a must be more than width 3.');
    }
    a = addInput('a', a, width: a.width);
    b = addInput('b', b, width: b.width);

    final aBar = addOutput('a_bar', width: a.width);
    final aAndB = addOutput('a_and_b', width: a.width);

    final aBJoined = addOutput('a_b_joined', width: a.width + b.width);
    final aPlusB = addOutput('a_plus_b', width: a.width);
    final a1 = addOutput('a1');
    final expressionBitSelect = addOutput('expression_bit_select', width: 4);

    // Logic Reverse value
    final aReversed = addOutput('a_reversed', width: a.width);
    // Slicing with Positive Indices
    final aShrunk1 = addOutput('a_shrunk1', width: 3);
    final aShrunk2 = addOutput('a_shrunk2', width: 2);
    final aShrunk3 = addOutput('a_shrunk3');
    // Slicing with negative indices
    final aNegativeShrunk1 = addOutput('a_neg_shrunk1', width: 3);
    final aNegativeShrunk2 = addOutput('a_neg_shrunk2', width: 2);
    final aNegativeShrunk3 = addOutput('a_neg_shrunk3');
    // Slicing and reversing the value
    final aRSliced1 = addOutput('a_rsliced1', width: 5);
    final aRSliced2 = addOutput('a_rsliced2', width: 2);
    final aRSliced3 = addOutput('a_rsliced3');
    // Slicing and reversing the value via negative indices
    final aRNegativeSliced1 = addOutput('a_r_neg_sliced1', width: 5);
    final aRNegativeSliced2 = addOutput('a_r_neg_sliced2', width: 2);
    final aRNegativeSliced3 = addOutput('a_r_neg_sliced3');
    // Getting the range of consecutive values over the Logic (subset)
    final aRange1 = addOutput('a_range1', width: 3);
    final aRange2 = addOutput('a_range2', width: 2);
    final aRange3 = addOutput('a_range3');
    final aRange4 = addOutput('a_range4', width: 3);
    final aNegativeRange1 = addOutput('a_neg_range1', width: 3);
    final aNegativeRange2 = addOutput('a_neg_range2', width: 2);
    final aNegativeRange3 = addOutput('a_neg_range3');
    final aNegativeRange4 = addOutput('a_neg_range4', width: 3);
    // Operator Indexing with positive index value
    final aOperatorIndexing1 = addOutput('a_operator_indexing1');
    final aOperatorIndexing2 = addOutput('a_operator_indexing2');
    final aOperatorIndexing3 = addOutput('a_operator_indexing3');
    // Operator Indexing with negative index value
    final aOperatorNegIndexing1 = addOutput('a_operator_neg_indexing1');
    final aOperatorNegIndexing2 = addOutput('a_operator_neg_indexing2');
    final aOperatorNegIndexing3 = addOutput('a_operator_neg_indexing3');

    // --- Assignments ---
    aBar <= ~a;
    aAndB <= a & b;
    aBJoined <= [b, a].concat();
    a1 <= a[1];
    aPlusB <= a + b;

    // Logic Subset functionality
    aShrunk1 <= a.slice(2, 0);
    aShrunk2 <= a.slice(1, 0);
    aShrunk3 <= a.slice(0, 0);
    aNegativeShrunk1 <= a.slice(-6, 0);
    aNegativeShrunk2 <= a.slice(-7, 0);
    aNegativeShrunk3 <= a.slice(-8, 0);

    aRSliced1 <= a.slice(3, 7);
    aRSliced2 <= a.slice(6, 7);
    aRSliced3 <= a.slice(7, 7);
    aRNegativeSliced1 <= a.slice(-5, -1);
    aRNegativeSliced2 <= a.slice(-2, -1);
    aRNegativeSliced3 <= a.slice(-1, -1);

    aRange1 <= a.getRange(5, 8);
    aRange2 <= a.getRange(6, 8);
    aRange3 <= a.getRange(7, 8);
    aRange4 <= a.getRange(5);
    aNegativeRange1 <= a.getRange(-3, 8); // NOTE: endIndex value is exclusive
    aNegativeRange2 <= a.getRange(-2, 8);
    aNegativeRange3 <= a.getRange(-1, 8);
    aNegativeRange4 <= a.getRange(-3);

    aOperatorIndexing1 <= a.elements[0];
    aOperatorIndexing2 <= a[a.width - 1];
    aOperatorIndexing3 <= a[4];
    aOperatorNegIndexing1 <= a[-a.width];
    aOperatorNegIndexing2 <= a[-1];
    aOperatorNegIndexing3 <= a[-2];

    aReversed <= a.reversed;

    expressionBitSelect <=
        [aBJoined, aShrunk1, aRange1, aRSliced1, aPlusB].concat().slice(3, 0);
  }
}

class ConstBusModule extends Module {
  ConstBusModule(int c, {required bool subset}) {
    final outWidth = subset ? 8 : 16;
    addOutput('const_subset', width: outWidth) <=
        Const(c, width: 16).getRange(0, outWidth);
  }
}

class SingleBitBusSubsetMod extends Module {
  SingleBitBusSubsetMod(Logic oneBit) {
    oneBit = addInput('oneBit', oneBit);

    addOutput('result') <= BusSubset(oneBit, 0, 0).subset;
  }
}

/// Slices its own output inside the module, for a parent to slice it too.
class OutputSliceChild extends Module {
  OutputSliceChild(Logic a) : super(name: 'output_slice_child') {
    a = addInput('a', a, width: 4);
    final o = addOutput('o', width: 4)..gets(~a);
    addOutput('o0') <= o[0];
  }
}

class OutputSliceParent extends Module {
  OutputSliceParent(Logic a) : super(name: 'output_slice_parent') {
    a = addInput('a', a, width: 4);
    final child = OutputSliceChild(a);
    addOutput('o0') <= child.output('o0');
    addOutput('parentO0') <= child.output('o')[0];
  }
}

enum _SliceState { idle, busy, done }

/// Selects bits of the only element of a rank-zero array, which is rendered as
/// a part-select of the array.
class RankZeroArraySliceModule extends Module {
  RankZeroArraySliceModule(Logic a) : super(name: 'rank_zero_array_slice') {
    a = addInput('a', a, width: 2);
    final state = TypedLogicArray<LogicEnum<_SliceState>, LogicValue>(
        [], LogicEnum<_SliceState>(_SliceState.values).clone,
        name: 'state');
    state.elements.first <= a;
    addOutput('b0') <= state.elements.first[0] ^ a[1];
    addOutput('b1') <= state.elements.first[1] ^ a[0];
  }
}

class NonContiguousSwizzleMod extends Module {
  NonContiguousSwizzleMod(Logic a) : super(name: 'non_contiguous_swizzle_mod') {
    a = addInput('a', a, width: a.width);

    addOutput('collapsed', width: 3) <= [a[3], a[2], a[1]].swizzle();
    addOutput('expanded', width: 2) <= [a[1], a[3]].swizzle();
    addOutput('reordered', width: 3) <= [a[2], a[0], a[1]].swizzle();
  }
}

void main() {
  tearDown(() async {
    await Simulator.reset();
  });

  test('single-bit bus subset', () async {
    final mod = SingleBitBusSubsetMod(Logic());
    await mod.build();

    final sv = mod.dumpSystemVerilog();
    expect(sv, contains('assign result = oneBit'));

    final vectors = [
      Vector({'oneBit': 0}, {'result': 0}),
      Vector({'oneBit': 1}, {'result': 1}),
    ];

    await SimCompare.checkFunctionalVector(mod, vectors);
    SimCompare.checkIverilogVector(mod, vectors);
  });

  test('slices and concatenations track random changes to their inputs', () {
    final random = Random(3);
    LogicValue randomValue(int width) => LogicValue.ofString(
        List.generate(width, (_) => '01xz'[random.nextInt(4)]).join());

    // a bus wider than an int, so slices span small and big values
    final bus = Logic(width: 130);
    final ranges = [
      for (final (start, end) in [
        (0, 0), (5, 5), (63, 63), (64, 64), (129, 129), (0, 7), (60, 70),
        (64, 127), (0, 129), (9, 2), (70, 60), //
      ])
        (start, end, bus.slice(end, start)),
    ];
    final parts = [Logic(width: 3), Logic(width: 70), Logic(), Logic(width: 5)];
    final concatenated = parts.rconcat();

    for (var step = 0; step < 300; step++) {
      // mostly change a few bits of the bus, sometimes all of it
      var busValue = step % 10 == 0 ? randomValue(130) : bus.value;
      if (step % 10 != 0) {
        for (var change = 0; change < 1 + random.nextInt(3); change++) {
          busValue = busValue.withSet(random.nextInt(130), randomValue(1));
        }
      }
      bus.put(busValue);
      for (final (start, end, slice) in ranges) {
        expect(slice.value, equals(busValue.slice(end, start)),
            reason: 'bus[$end:$start] at step $step');
      }

      final part = parts[random.nextInt(parts.length)];
      part.put(randomValue(part.width));
      expect(concatenated.value,
          equals(parts.map((p) => p.value).toList().rconcat()),
          reason: 'concatenation at step $step');
    }
  });

  test('repeated slices of a signal share one bus subset', () {
    final a = Logic(width: 8);

    final bit = a[3];
    expect(a[3], same(bit));
    expect(a.slice(3, 3), same(bit));
    expect(a.getRange(3, 4), same(bit));
    expect(a.getRange(2, 6), same(a.slice(5, 2)));
    expect(a.slice(2, 5), isNot(same(a.slice(5, 2))));
  });

  test('a slice in a structure is not reused for another structure', () {
    final a = Logic(width: 8);
    final first = LogicStructure([a.slice(3, 0)]);
    final second = LogicStructure([a.slice(3, 0)]);
    expect(second.elements.first, isNot(same(first.elements.first)));
    a.put(0x5a);
    expect(second.value.toInt(), 0xa);
  });

  test('an enum driven by a slice does not constrain other users of it', () {
    final a = Logic(width: 4);
    LogicEnum<_SliceState>(_SliceState.values, width: 2) <= a.slice(1, 0);
    final other = a.slice(1, 0);
    a.put(3);
    expect(other.value, LogicValue.ofInt(3, 2),
        reason: '3 is not a legal enum value, but only the enum is X');
  });

  test('selects of a rank-zero array element generate legal SV', () async {
    final mod = RankZeroArraySliceModule(Logic(width: 2));
    await mod.build();

    expect(mod.dumpSystemVerilog(), isNot(contains('][')));
    final vectors = [
      for (final a in [0, 1, 2])
        Vector({'a': a}, {'b0': (a ^ (a >> 1)) & 1, 'b1': (a ^ (a >> 1)) & 1}),
    ];
    await SimCompare.checkFunctionalVector(mod, vectors);
    SimCompare.checkIverilogVector(mod, vectors);
  });

  test('output port slices inside and outside a module stay separate',
      () async {
    final mod = OutputSliceParent(Logic(width: 4));
    await mod.build();

    final vectors = [
      for (final a in [0, 1, 0xe, 0xf])
        Vector({'a': a}, {'o0': ~a & 1, 'parentO0': ~a & 1}),
    ];
    await SimCompare.checkFunctionalVector(mod, vectors);
    SimCompare.checkIverilogVector(mod, vectors);
  });

  test('bus subset validates requested indices', () {
    final bus = Logic(width: 4);

    expect(() => BusSubset(bus, -1, 0), throwsA(isA<Exception>()));
    expect(() => BusSubset(bus, 0, -1), throwsA(isA<Exception>()));
    expect(() => BusSubset(bus, 4, 0), throwsA(isA<Exception>()));
    expect(() => BusSubset(bus, 0, 4), throwsA(isA<Exception>()));
    expect(() => BusSubset(bus, 0, 1).inlineVerilog({}), throwsA(anything));
    expect(() => Swizzle([bus]).inlineVerilog({}), throwsA(anything));
  });

  test('swizzle SystemVerilog collapses only contiguous bit selects', () async {
    final mod = NonContiguousSwizzleMod(Logic(width: 4));
    await mod.build();

    final sv = mod.dumpSystemVerilog();

    expect(sv, contains('a[3:1]'));
    expect(sv, contains('a[1]'));
    expect(sv, contains('a[3]'));
    expect(sv, contains('a[2]'));
    expect(sv, contains('a[0]'));
    expect(sv, isNot(contains('assign reordered = a[2:0]')));
  });

  group('functional', () {
    test('NotGate bus', () async {
      final a = Logic(width: 8);
      final gtm = BusTestModule(a, Logic(width: 8));
      final out = gtm.aBar;
      await gtm.build();

      a.put(0xff);
      expect(out.value.toInt(), equals(0));
      a.put(0);
      expect(out.value.toInt(), equals(0xff));
      a.put(0x55);
      expect(out.value.toInt(), equals(0xaa));
      a.put(0x1);
      expect(out.value.toInt(), equals(0xfe));
    });

    test('And2Gate bus', () async {
      final a = Logic(width: 8);
      final b = Logic(width: 8);
      final gtm = BusTestModule(a, b);
      final out = gtm.aAndB;
      await gtm.build();
      a.put(0);
      b.put(0);
      expect(out.value.toInt(), equals(0));
      a.put(0);
      b.put(1);
      expect(out.value.toInt(), equals(0));
      a.put(1);
      b.put(0);
      expect(out.value.toInt(), equals(0));
      a.put(1);
      b.put(1);
      expect(out.value.toInt(), equals(1));
      a.put(0xff);
      b.put(0xaa);
      expect(out.value.toInt(), equals(0xaa));
    });

    test('Bus shrink', () async {
      final a = Logic(width: 8);
      final b = Logic(width: 8);
      final gtm = BusTestModule(a, b);
      final out = gtm.aShrunk1;
      await gtm.build();
      a.put(0);
      expect(out.value.toInt(), equals(0));
      a.put(0xff);
      expect(out.value.toInt(), equals(bin('111')));
      a.put(0xf5);
      expect(out.value.toInt(), equals(5));
    });

    test('Operator Indexing', () async {
      final a = Logic(width: 8);
      final b = Logic(width: 8);
      final gtm = BusTestModule(a, b);
      final out1 = gtm.aOperatorIndexing1;
      final out2 = gtm.aOperatorIndexing2;
      final out3 = gtm.aOperatorIndexing3;
      final out4 = gtm.aOperatorNegIndexing1;
      final out5 = gtm.aOperatorNegIndexing2;
      final out6 = gtm.aOperatorNegIndexing3;
      await gtm.build();
      a.put(bin('11111110'));
      expect(out1.value.toInt(), equals(0));
      a.put(bin('10000000'));
      expect(out2.value.toInt(), equals(bin('1')));
      a.put(bin('11101111'));
      expect(out3.value.toInt(), equals(bin('0')));
      a.put(bin('11111110'));
      expect(out4.value.toInt(), equals(0));
      a.put(bin('10000000'));
      expect(out5.value.toInt(), equals(bin('1')));
      a.put(bin('10111111'));
      expect(out6.value.toInt(), equals(bin('0')));
    });

    test('Bus concat', () async {
      final a = Logic(width: 8);
      final b = Logic(width: 8);
      final gtm = BusTestModule(a, b);
      final out = gtm.aBJoined;
      await gtm.build();
      a.put(0);
      b.put(0);
      expect(out.value.toInt(), equals(0));
      a.put(0xff);
      b.put(0xff);
      expect(out.value.toInt(), equals(0xffff));
      a.put(0xff);
      b.put(0);
      expect(out.value.toInt(), equals(0xff));
      a.put(0);
      b.put(0xff);
      expect(out.value.toInt(), equals(0xff00));
      a.put(0xaa);
      b.put(0x55);
      expect(out.value.toInt(), equals(0x55aa));
    });

    group('put width mismatches', () {
      test('width too small', () {
        final smallVal = LogicValue.ofString('1010');
        final byteSignal = Logic(name: 'byteSignal', width: 8)..put(smallVal);
        expect(byteSignal.value, smallVal.zeroExtend(8));
      });
      test('width too big', () {
        final bigVal = LogicValue.ofString('1010101010');
        final byteSignal = Logic(name: 'byteSignal', width: 8)..put(bigVal);
        expect(byteSignal.value, bigVal.getRange(0, 8));
      });
    });

    group('invalid connection exceptions', () {
      test('self-connecting logic', () {
        try {
          final a = Logic();
          a <= a;
        } on Exception catch (e) {
          expect(e.runtimeType, SelfConnectingLogicException);
        }

        try {
          final a = Logic();
          final b = Logic();
          final c = Logic();
          a <= b;
          b <= c;
          c <= a;
        } on Exception catch (e) {
          expect(e.runtimeType, SelfConnectingLogicException);
        }
      });
    });
  });

  group('simcompare', () {
    SystemCVectorExecutable? busSystemCExe;

    setUpAll(() async {
      final gtm = BusTestModule(Logic(width: 8), Logic(width: 8));
      await gtm.build();
      busSystemCExe = SimCompare.buildSystemCVectorExecutable(gtm);
    });

    tearDownAll(SimCompare.cleanupSystemCCache);

    void checkBusSystemC(List<Vector> vectors) {
      final exe = busSystemCExe;
      if (exe != null) {
        SimCompare.checkSystemCVectors(exe, vectors);
      }
    }

    group('const sv gen', () {
      test('Subset of a const', () async {
        final mod = ConstBusModule(0xabcd, subset: true);
        await mod.build();
        final vectors = [
          Vector({}, {'const_subset': 0xcd}),
        ];

        await SimCompare.checkVectors(
          mod,
          vectors,
          dontDeleteSystemCTmpFiles: true,
        );
      });

      test('Assignment of a const', () async {
        final mod = ConstBusModule(0xabcd, subset: false);
        await mod.build();
        final vectors = [
          Vector({}, {'const_subset': 0xabcd}),
        ];

        await SimCompare.checkVectors(
          mod,
          vectors,
          dontDeleteSystemCTmpFiles: true,
        );

        final sv = mod.dumpSystemVerilog();
        expect(sv.contains("assign const_subset = 16'habcd;"), true);
      });
    });

    test('NotGate bus', () async {
      final gtm = BusTestModule(Logic(width: 8), Logic(width: 8));
      await gtm.build();
      final vectors = [
        Vector({'a': 0xff}, {'a_bar': 0}),
        Vector({'a': 0}, {'a_bar': 0xff}),
        Vector({'a': 0x55}, {'a_bar': 0xaa}),
        Vector({'a': 1}, {'a_bar': 0xfe}),
      ];
      await SimCompare.checkFunctionalVector(gtm, vectors);
      SimCompare.checkIverilogVector(gtm, vectors);
      checkBusSystemC(vectors);
    });

    test('And2Gate bus', () async {
      final gtm = BusTestModule(Logic(width: 8), Logic(width: 8));
      await gtm.build();
      final vectors = [
        Vector({'a': 0, 'b': 0}, {'a_and_b': 0}),
        Vector({'a': 0, 'b': 1}, {'a_and_b': 0}),
        Vector({'a': 1, 'b': 0}, {'a_and_b': 0}),
        Vector({'a': 1, 'b': 1}, {'a_and_b': 1}),
        Vector({'a': 0xff, 'b': 0xaa}, {'a_and_b': 0xaa}),
      ];

      await SimCompare.checkFunctionalVector(gtm, vectors);
      SimCompare.checkIverilogVector(gtm, vectors);
      checkBusSystemC(vectors);
    });

    test('Operator indexing', () async {
      final gtm = BusTestModule(Logic(width: 8), Logic(width: 8));
      await gtm.build();
      final vectors = [
        Vector({'a': bin('11111110')}, {'a_operator_indexing1': 0}),
        Vector({'a': bin('10000000')}, {'a_operator_indexing2': 1}),
        Vector({'a': bin('11101111')}, {'a_operator_indexing3': 0}),
        Vector({'a': bin('11111110')}, {'a_operator_neg_indexing1': 0}),
        Vector({'a': bin('10000000')}, {'a_operator_neg_indexing2': 1}),
        Vector({'a': bin('10111111')}, {'a_operator_neg_indexing3': 0}),
      ];

      await SimCompare.checkFunctionalVector(gtm, vectors);
      SimCompare.checkIverilogVector(gtm, vectors);
      checkBusSystemC(vectors);
    });

    test('Bus shrink', () async {
      final gtm = BusTestModule(Logic(width: 8), Logic(width: 8));
      await gtm.build();
      final vectors = [
        // Positive Indexing
        // Test set 1
        Vector({'a': 0}, {'a_shrunk1': 0}),
        Vector({'a': 0xfa}, {'a_shrunk1': bin('010')}),
        Vector({'a': 0xab}, {'a_shrunk1': 3}),
        // Test set 2
        Vector({'a': 0}, {'a_shrunk2': 0}),
        Vector({'a': 0xec}, {'a_shrunk2': bin('00')}),
        Vector({'a': 0xfa}, {'a_shrunk2': 2}),
        // Test set 3
        Vector({'a': 0}, {'a_shrunk3': 0}),
        Vector({'a': 0xff}, {'a_shrunk3': bin('1')}),
        Vector({'a': 0xba}, {'a_shrunk3': 0}),

        // Negative Indexing
        // Test set 1
        Vector({'a': 0}, {'a_neg_shrunk1': 0}),
        Vector({'a': 0xfa}, {'a_neg_shrunk1': bin('010')}),
        Vector({'a': 0xab}, {'a_neg_shrunk1': 3}),
        // Test set 2
        Vector({'a': 0}, {'a_neg_shrunk2': 0}),
        Vector({'a': 0xec}, {'a_neg_shrunk2': bin('00')}),
        Vector({'a': 0xfa}, {'a_neg_shrunk2': 2}),
        // Test set 3
        Vector({'a': 0}, {'a_neg_shrunk3': 0}),
        Vector({'a': 0xff}, {'a_neg_shrunk3': bin('1')}),
        Vector({'a': 0xba}, {'a_neg_shrunk3': 0})
      ];
      await SimCompare.checkFunctionalVector(gtm, vectors);
      SimCompare.checkIverilogVector(gtm, vectors);
      checkBusSystemC(vectors);
    });

    test('Bus reverse slice', () async {
      final gtm = BusTestModule(Logic(width: 8), Logic(width: 8));
      await gtm.build();
      final vectors = [
        // Positive Indexing
        // Test set 1
        Vector({'a': 0}, {'a_rsliced1': 0}),
        Vector({'a': 0xac}, {'a_rsliced1': bin('10101')}),
        Vector({'a': 0xf5}, {'a_rsliced1': 0xf}),
        // Test set 2
        Vector({'a': 0}, {'a_rsliced2': 0}),
        Vector({'a': 0xab}, {'a_rsliced2': bin('01')}),
        Vector({'a': 0xac}, {'a_rsliced2': 1}),
        // Test set 3
        Vector({'a': 0}, {'a_rsliced3': 0}),
        Vector({'a': 0xaf}, {'a_rsliced3': bin('1')}),
        Vector({'a': 0xaf}, {'a_rsliced3': 1}),

        // Negative Indexing
        // Test set 1
        Vector({'a': 0}, {'a_r_neg_sliced1': 0}),
        Vector({'a': 0xac}, {'a_r_neg_sliced1': bin('10101')}),
        Vector({'a': 0xf5}, {'a_r_neg_sliced1': 0xf}),
        // Test set 2
        Vector({'a': 0}, {'a_r_neg_sliced2': 0}),
        Vector({'a': 0xab}, {'a_r_neg_sliced2': bin('01')}),
        Vector({'a': 0xac}, {'a_r_neg_sliced2': 1}),
        // Test set 3
        Vector({'a': 0}, {'a_r_neg_sliced3': 0}),
        Vector({'a': 0xaf}, {'a_r_neg_sliced3': bin('1')}),
        Vector({'a': 0xaf}, {'a_r_neg_sliced3': 1})
      ];
      await SimCompare.checkFunctionalVector(gtm, vectors);
      SimCompare.checkIverilogVector(gtm, vectors);
      checkBusSystemC(vectors);
    });

    test('Bus reversed', () async {
      final gtm = BusTestModule(Logic(width: 8), Logic(width: 8));
      await gtm.build();
      final vectors = [
        Vector({'a': 0}, {'a_reversed': 0}),
        Vector({'a': 0xff}, {'a_reversed': 0xff}),
        Vector({'a': 0xf5}, {'a_reversed': 0xaf}),
      ];
      await SimCompare.checkFunctionalVector(gtm, vectors);
      SimCompare.checkIverilogVector(gtm, vectors);
      checkBusSystemC(vectors);
    });

    test('Bus range', () async {
      final gtm = BusTestModule(Logic(width: 8), Logic(width: 8));
      await gtm.build();
      final vectors = [
        // Positive Indexing
        // Test set 1
        Vector({'a': 0}, {'a_range1': 0}),
        Vector({'a': 0xaf}, {'a_range1': 5}),
        Vector({'a': bin('11000101')}, {'a_range1': bin('110')}),
        // Test set 2
        Vector({'a': 0}, {'a_range2': 0}),
        Vector({'a': 0xaf}, {'a_range2': 2}),
        Vector({'a': bin('10111111')}, {'a_range2': bin('10')}),
        // Test set 3
        Vector({'a': 0}, {'a_range3': 0}),
        Vector({'a': 0x80}, {'a_range3': 1}),
        Vector({'a': bin('10000000')}, {'a_range3': bin('1')}),
        // Test set 4
        Vector({'a': 0}, {'a_range4': 0}),
        Vector({'a': 0xaf}, {'a_range4': 5}),
        Vector({'a': bin('11000101')}, {'a_range4': bin('110')}),

        // Negative Indexing
        // Test set 1
        Vector({'a': 0}, {'a_neg_range1': 0}),
        Vector({'a': 0xaf}, {'a_neg_range1': 5}),
        Vector({'a': bin('11000101')}, {'a_neg_range1': bin('110')}),
        // Test set 2
        Vector({'a': 0}, {'a_neg_range2': 0}),
        Vector({'a': 0xaf}, {'a_neg_range2': 2}),
        Vector({'a': bin('10111111')}, {'a_neg_range2': bin('10')}),
        // Test set 3
        Vector({'a': 0}, {'a_neg_range3': 0}),
        Vector({'a': 0x80}, {'a_neg_range3': 1}),
        Vector({'a': bin('10000000')}, {'a_neg_range3': bin('1')}),
        // Test set 4
        Vector({'a': 0}, {'a_neg_range4': 0}),
        Vector({'a': 0xaf}, {'a_neg_range4': 5}),
        Vector({'a': bin('11000101')}, {'a_neg_range4': bin('110')}),
      ];
      await SimCompare.checkFunctionalVector(gtm, vectors);
      SimCompare.checkIverilogVector(gtm, vectors);
      checkBusSystemC(vectors);
    });

    test('Bus concat', () async {
      final gtm = BusTestModule(Logic(width: 8), Logic(width: 8));
      await gtm.build();
      final vectors = [
        Vector({'a': 0, 'b': 0}, {'a_b_joined': 0}),
        Vector({'a': 0xff, 'b': 0xff}, {'a_b_joined': 0xffff}),
        Vector({'a': 0xff, 'b': 0}, {'a_b_joined': 0xff}),
        Vector({'a': 0, 'b': 0xff}, {'a_b_joined': 0xff00}),
        Vector({'a': 0xaa, 'b': 0x55}, {'a_b_joined': 0x55aa}),
      ];
      await SimCompare.checkFunctionalVector(gtm, vectors);
      SimCompare.checkIverilogVector(gtm, vectors);
      checkBusSystemC(vectors);
    });

    test('Bus bit', () async {
      final gtm = BusTestModule(Logic(width: 8), Logic(width: 8));
      await gtm.build();
      final vectors = [
        Vector({'a': 0}, {'a1': 0}),
        Vector({'a': 0xff}, {'a1': 1}),
        Vector({'a': 0xf5}, {'a1': 0}),
      ];
      await SimCompare.checkFunctionalVector(gtm, vectors);
      SimCompare.checkIverilogVector(gtm, vectors);
      checkBusSystemC(vectors);
    });

    test('add busses', () async {
      final gtm = BusTestModule(Logic(width: 8), Logic(width: 8));
      await gtm.build();
      final vectors = [
        Vector({'a': 0, 'b': 0}, {'a_plus_b': 0}),
        Vector({'a': 0, 'b': 1}, {'a_plus_b': 1}),
        Vector({'a': 1, 'b': 0}, {'a_plus_b': 1}),
        Vector({'a': 1, 'b': 1}, {'a_plus_b': 2}),
        Vector({'a': 6, 'b': 7}, {'a_plus_b': 13}),
      ];
      await SimCompare.checkFunctionalVector(gtm, vectors);
      SimCompare.checkIverilogVector(gtm, vectors);
      checkBusSystemC(vectors);
    });

    test('expression bit select', () async {
      final gtm = BusTestModule(Logic(width: 8), Logic(width: 8));
      await gtm.build();
      final vectors = [
        Vector({'a': 1, 'b': 1}, {'expression_bit_select': 2}),
      ];
      await SimCompare.checkFunctionalVector(gtm, vectors);
      SimCompare.checkIverilogVector(gtm, vectors);
      checkBusSystemC(vectors);
    });

    test('selectFrom and selectIndex', () async {
      final gtm = SelectTestModule(Logic(width: 8), Logic(width: 8),
          Logic(width: 8), Logic(width: (log(8) / log(2)).ceil()));
      await gtm.build();
      final vectors = [
        Vector({'a1': 1, 'a2': 2, 'a3': 3, 'b': 1},
            {'selectIndexValue': 2, 'selectFromValue': 2}),
        Vector({'a1': 1, 'a2': 2, 'a3': 3, 'b': 0},
            {'selectIndexValue': 1, 'selectFromValue': 1}),
        Vector({'a1': 1, 'a2': 2, 'a3': 3, 'b': 2},
            {'selectIndexValue': 3, 'selectFromValue': 3})
      ];
      await SimCompare.checkVectors(
        gtm,
        vectors,
        dontDeleteSystemCTmpFiles: true,
      );
    });

    test('selectFrom with default Value', () async {
      final gtm = SelectTestModule(Logic(width: 8), Logic(width: 8),
          Logic(width: 8), Logic(width: (log(8) / log(2)).ceil()),
          defaultValue: Logic(width: 8));
      await gtm.build();
      final vectors = [
        Vector({'a1': 1, 'a2': 2, 'a3': 3, 'b': 4, 'defaultValue': 5},
            {'selectFromValue': 5, 'selectIndexValue': 5}),
      ];
      await SimCompare.checkVectors(
        gtm,
        vectors,
        dontDeleteSystemCTmpFiles: true,
      );
    });
  });
}
