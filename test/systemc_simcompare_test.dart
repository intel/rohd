// Copyright (C) 2021-2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// systemc_simcompare_test.dart
// Tests for SystemC synthesis and simulation comparison.
//
// 2026 May
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

@TestOn('vm')
library;

import 'dart:io';

import 'package:rohd/rohd.dart';
import 'package:rohd/src/utilities/simcompare.dart';
import 'package:rohd/src/utilities/systemc_toolchain.dart';
import 'package:test/test.dart';

import 'systemc_test_utils.dart';

class _Invert extends Module {
  _Invert(Logic a) : super(name: 'invert', definitionName: 'Invert') {
    a = addInput('a', a, width: a.width);
    addOutput('y', width: a.width) <= ~a;
  }
}

/// Concatenates whether any input bit is set with a child's inversion of
/// bit 0.
class _ChildInConcat extends Module {
  _ChildInConcat(Logic a) : super(name: 'child_in_concat') {
    a = addInput('a', a, width: a.width);
    addOutput('joined', width: 2) <=
        [a.or(), _Invert(a[0]).output('y')].concat();
  }
}

/// XORs a 65-bit constant of 64 ones, whose hex starts with `f`.
class _HighDigitConstant extends Module {
  _HighDigitConstant(Logic a) : super(name: 'high_digit_constant') {
    a = addInput('a', a);
    final mixed =
        Const(LogicValue.ofBigInt((BigInt.one << 64) - BigInt.one, 65)) ^
            a.zeroExtend(65);
    addOutput('top') <= mixed[64];
    addOutput('below') <= mixed[63];
  }
}

class _Joined extends Module {
  _Joined(Logic a, Logic b) : super(name: 'joined') {
    a = addInput('a', a, width: a.width);
    b = addInput('b', b, width: b.width);
    addOutput('joined', width: a.width + b.width) <= [b, a].rconcat();
  }
}

/// Selects a bit of a one-bit flag and of a 3-bit word, by an index that can
/// exceed both.
class _DynamicSelects extends Module {
  _DynamicSelects(Logic flag, Logic word, Logic index)
      : super(name: 'dynamic_selects') {
    flag = addInput('flag', flag);
    word = addInput('word', word, width: word.width);
    index = addInput('index', index, width: index.width);
    addOutput('fromFlag') <= flag[index];
    addOutput('fromWord') <= word[index];
  }
}

class _ChoiceLeaf extends Module {
  Logic get result => output('result');

  _ChoiceLeaf(Logic data, {required bool invert})
      : super(name: 'child', definitionName: 'ChoiceLeaf') {
    data = addInput('data', data);
    addOutput('result') <= (invert ? ~data : data);
  }
}

class _ChoiceWrapper extends Module {
  Logic get result => output('result');

  _ChoiceWrapper(Logic data, {required bool invert})
      : super(definitionName: 'ChoiceWrapper') {
    data = addInput('data', data);
    final child = _ChoiceLeaf(data, invert: invert);
    addOutput('result') <= child.result;
  }
}

class _DistinctHierarchies extends Module {
  _DistinctHierarchies() {
    final data = addInput('data', Logic());
    addOutput('straight') <= _ChoiceWrapper(data, invert: false).result;
    addOutput('inverted') <= _ChoiceWrapper(data, invert: true).result;
  }
}

/// A simple module with basic gates for testing SystemC synthesis.
class GateModule extends Module {
  GateModule(Logic a, Logic b) : super(name: 'GateModule') {
    a = addInput('a', a);
    b = addInput('b', b);
    final aAndB = addOutput('a_and_b');
    final aOrB = addOutput('a_or_b');
    final notA = addOutput('not_a');

    aAndB <= a & b;
    aOrB <= a | b;
    notA <= ~a;
  }
}

/// A simple counter for testing sequential SystemC synthesis.
class SimpleCounter extends Module {
  SimpleCounter(Logic clk, Logic reset, Logic en) : super(name: 'Counter') {
    clk = addInput('clk', clk);
    reset = addInput('reset', reset);
    en = addInput('en', en);
    final val = addOutput('val', width: 8);

    final nextVal = Logic(name: 'nextVal', width: 8);

    Sequential(clk, reset: reset, [
      If(en, then: [nextVal < nextVal + 1], orElse: [nextVal < nextVal]),
    ]);

    val <= nextVal;
  }
}

/// A flip-flop module for testing.
class FlopModule extends Module {
  FlopModule(Logic clk, Logic reset, Logic d) : super(name: 'FlopModule') {
    clk = addInput('clk', clk);
    reset = addInput('reset', reset);
    d = addInput('d', d, width: 8);
    final q = addOutput('q', width: 8);
    q <= flop(clk, d, reset: reset);
  }
}

/// A flip-flop with enable.
class FlopEnModule extends Module {
  FlopEnModule(Logic clk, Logic reset, Logic en, Logic d)
      : super(name: 'FlopEnModule') {
    clk = addInput('clk', clk);
    reset = addInput('reset', reset);
    en = addInput('en', en);
    d = addInput('d', d, width: 8);
    final q = addOutput('q', width: 8);
    q <= flop(clk, d, reset: reset, en: en);
  }
}

/// Verifies that generated clocked processes capture on their first edge.
class FirstEdgeCaptureModule extends Module {
  FirstEdgeCaptureModule(Logic clk, Logic d) : super(name: 'FirstEdgeCapture') {
    clk = addInput('clk', clk);
    d = addInput('d', d, width: 8);

    addOutput('flopQ', width: 8) <= flop(clk, d);
    final sequentialQ = Logic(name: 'sequentialQ', width: 8);
    Sequential(clk, [
      sequentialQ < d,
    ]);
    addOutput('sequentialQ', width: 8) <= sequentialQ;
  }
}

/// Flops and Sequential blocks sharing signals but using different reset modes.
class MixedResetModesModule extends Module {
  MixedResetModesModule(Logic clk, Logic reset, Logic d)
      : super(name: 'MixedResetModesModule') {
    clk = addInput('clk', clk);
    reset = addInput('reset', reset);
    d = addInput('d', d, width: 8);

    addOutput('syncQ', width: 8) <= flop(clk, d, reset: reset);
    addOutput('asyncQ', width: 8) <=
        flop(clk, d, reset: reset, asyncReset: true);

    final syncSequential = Logic(width: 8);
    final asyncSequential = Logic(width: 8);
    Sequential(clk, reset: reset, [
      syncSequential < d,
    ]);
    Sequential(clk, reset: reset, asyncReset: true, [
      asyncSequential < d,
    ]);
    addOutput('syncSequential', width: 8) <= syncSequential;
    addOutput('asyncSequential', width: 8) <= asyncSequential;
  }
}

/// A chained combinational module for checking generated sensitivity lists.
/// A packed array of registers written by address, as a register file
/// writes its storage.
class _ArrayRegisters extends Module {
  _ArrayRegisters(Logic clk, Logic we, Logic addr, Logic data)
      : super(name: 'array_registers') {
    clk = addInput('clk', clk);
    we = addInput('we', we);
    addr = addInput('addr', addr, width: 2);
    data = addInput('data', data, width: 4);
    final bank = LogicArray([2, 2], 4, name: 'bank');
    final leaves = bank.leafElements;
    Sequential(clk, [
      If(we, then: [
        Case(addr, [
          for (var i = 0; i < leaves.length; i++)
            CaseItem(Const(i, width: 2), [leaves[i] < data])
        ])
      ])
    ]);
    addOutput('all', width: bank.width) <= bank;
  }
}

class ChainedGateModule extends Module {
  ChainedGateModule(Logic a, Logic b, Logic c)
      : super(name: 'ChainedGateModule') {
    a = addInput('a', a);
    b = addInput('b', b);
    c = addInput('c', c);
    final y = addOutput('y');

    final mid = (a & b).named('mid');
    y <= mid | c;
  }
}

class WideConditionalConstantModule extends Module {
  static final constant = (BigInt.one << 100) + BigInt.from(3);

  WideConditionalConstantModule(Logic select)
      : super(name: 'WideConditionalConstantModule') {
    select = addInput('select', select);
    final q = addOutput('q', width: 128);
    Combinational([
      If(
        select,
        then: [q < Const(constant, width: 128)],
        orElse: [q < 0],
      ),
    ]);
  }
}

class IntegerPowerModule extends Module {
  IntegerPowerModule(Logic base, Logic exponent)
      : super(name: 'IntegerPowerModule') {
    base = addInput('base', base, width: 64);
    exponent = addInput('exponent', exponent, width: 64);
    addOutput('result', width: 64) <= base.pow(exponent);
  }
}

/// One-bit arithmetic, which C++ evaluates on promoted `bool` operands.
class OneBitArithmeticModule extends Module {
  OneBitArithmeticModule(Logic a, Logic b)
      : super(name: 'OneBitArithmeticModule') {
    a = addInput('a', a);
    b = addInput('b', b);
    final add = Add(a, b);
    addOutput('sum') <= add.sum;
    addOutput('carry') <= add.carry;
    addOutput('difference') <= a - b;
    addOutput('product') <= a * b;
  }
}

class ShiftBoundaryModule extends Module {
  ShiftBoundaryModule(Logic data, Logic amount)
      : super(name: 'ShiftBoundaryModule') {
    data = addInput('data', data, width: 64);
    amount = addInput('amount', amount, width: 7);
    addOutput('left', width: 64) <= LShift(data, amount).out;
    addOutput('right', width: 64) <= RShift(data, amount).out;
    addOutput('arithmeticRight', width: 64) <= ARShift(data, amount).out;
  }
}

class DivideModuloModule extends Module {
  DivideModuloModule(Logic dividend, Logic divisor, {required int width})
      : super(name: 'DivideModulo${width}Module') {
    dividend = addInput('dividend', dividend, width: width);
    divisor = addInput('divisor', divisor, width: width);
    addOutput('quotient', width: width) <= dividend / divisor;
    addOutput('remainder', width: width) <= dividend % divisor;
  }
}

class CppKeywordModule extends Module {
  CppKeywordModule(Logic autoSource, Logic autoSuffixSource)
      : super(name: 'CppKeywordModule') {
    final autoPort = addInput('auto', autoSource, width: 8);
    final autoSuffixPort = addInput('auto_', autoSuffixSource, width: 8);
    addOutput('concept', width: 8) <= autoPort;
    addOutput('result', width: 8) <= autoSuffixPort;
  }
}

void main() {
  tearDown(() async {
    await Simulator.reset();
  });
  tearDownAll(SimCompare.cleanupSystemCCache);

  group('SimCompare SystemC', () {
    test('hierarchy matching retains distinct child implementations', () async {
      final mod = _DistinctHierarchies();
      await mod.build();
      final vectors = [
        Vector({'data': 0}, {'straight': 0, 'inverted': 1}),
        Vector({'data': 1}, {'straight': 1, 'inverted': 0}),
        Vector({'data': 0}, {'straight': 0, 'inverted': 1}),
      ];
      await SimCompare.checkFunctionalVector(mod, vectors);
      SimCompare.checkIverilogVector(mod, vectors);
      SimCompare.checkSystemCVector(mod, vectors);
    });

    test('gate module passes vectors', () async {
      final a = Logic(name: 'a');
      final b = Logic(name: 'b');
      final mod = GateModule(a, b);
      await mod.build();

      final vectors = [
        Vector({'a': 0, 'b': 0}, {'a_and_b': 0, 'a_or_b': 0, 'not_a': 1}),
        Vector({'a': 1, 'b': 0}, {'a_and_b': 0, 'a_or_b': 1, 'not_a': 0}),
        Vector({'a': 0, 'b': 1}, {'a_and_b': 0, 'a_or_b': 1, 'not_a': 1}),
        Vector({'a': 1, 'b': 1}, {'a_and_b': 1, 'a_or_b': 1, 'not_a': 0}),
      ];

      SimCompare.checkSystemCVector(mod, vectors);
    });

    test('wide conditional constant retains upper bits', () async {
      final mod = WideConditionalConstantModule(Logic());
      await mod.build();

      SimCompare.checkSystemCVector(mod, [
        Vector({'select': 1}, {'q': WideConditionalConstantModule.constant}),
        Vector({'select': 0}, {'q': BigInt.zero}),
      ]);
    });

    test('a child output and a local bit concatenated have one driver',
        () async {
      // The child's output is bound to an element of the concatenation and
      // the local bit is a partial assignment of it; SystemC allows one
      // driver per signal, so both are written by one method.
      final mod = _ChildInConcat(Logic(width: 4));
      await mod.build();
      SimCompare.checkSystemCVector(mod, [
        for (final a in [0, 1, 6, 15])
          Vector({'a': a}, {'joined': (a == 0 ? 0 : 2) | (~a & 1)}),
      ]);
    });

    test('wide constant with a high leading digit is not sign-extended',
        () async {
      final mod = _HighDigitConstant(Logic());
      await mod.build();
      SimCompare.checkSystemCVector(mod, [
        Vector({'a': 0}, {'top': 0, 'below': 1}),
        Vector({'a': 1}, {'top': 0, 'below': 1}),
      ]);
    });

    test('64-bit expectations with bit 31 set are not sign-extended', () async {
      final mod = _Joined(Logic(width: 32), Logic(width: 32));
      await mod.build();
      final all = (BigInt.one << 32) - BigInt.one;
      SimCompare.checkSystemCVector(mod, [
        Vector({'a': all, 'b': 0}, {'joined': all << 32}),
        Vector({'a': 0, 'b': all}, {'joined': all}),
      ]);
    });

    test('dynamic bit selects of a bool and out of range read false', () async {
      final mod = _DynamicSelects(Logic(), Logic(width: 3), Logic(width: 2));
      await mod.build();
      SimCompare.checkSystemCVector(mod, [
        for (final (flag, word, index) in [
          (1, 7, 0),
          (1, 7, 1),
          (0, 5, 2),
          (1, 5, 3),
        ])
          Vector({
            'flag': flag,
            'word': word,
            'index': index
          }, {
            'fromFlag': index == 0 ? flag : 0,
            'fromWord': index < 3 ? (word >> index) & 1 : 0,
          }),
      ]);
    });

    test('integer power remains exact beyond double precision', () async {
      final mod = IntegerPowerModule(Logic(width: 64), Logic(width: 64));
      await mod.build();

      SimCompare.checkSystemCVector(mod, [
        Vector(
          {'base': 3, 'exponent': 34},
          {'result': BigInt.from(3).pow(34)},
        ),
      ]);
    });

    test('one-bit arithmetic wraps modulo two', () async {
      final mod = OneBitArithmeticModule(Logic(), Logic());
      await mod.build();

      SimCompare.checkSystemCVector(mod, [
        for (final (a, b) in [(0, 0), (0, 1), (1, 0), (1, 1)])
          Vector({
            'a': a,
            'b': b
          }, {
            'sum': (a + b) % 2,
            'carry': (a + b) ~/ 2,
            'difference': (a - b) % 2,
            'product': a * b,
          }),
      ]);
    });

    test('narrow shift count guards the data-width boundary', () async {
      final mod = ShiftBoundaryModule(Logic(width: 64), Logic(width: 7));
      await mod.build();
      final highBit = BigInt.one << 63;
      final allOnes = (BigInt.one << 64) - BigInt.one;

      SimCompare.checkSystemCVector(mod, [
        Vector(
          {'data': 1, 'amount': 64},
          {'left': 0, 'right': 0, 'arithmeticRight': 0},
        ),
        Vector(
          {'data': 1, 'amount': 65},
          {'left': 0, 'right': 0, 'arithmeticRight': 0},
        ),
        Vector(
          {'data': highBit, 'amount': 64},
          {'left': 0, 'right': 0, 'arithmeticRight': allOnes},
        ),
      ]);
    });

    test('division and modulo compile across the 64-bit boundary', () async {
      for (final width in [64, 65]) {
        final mod = DivideModuloModule(
          Logic(width: width),
          Logic(width: width),
          width: width,
        );
        await mod.build();

        SimCompare.checkSystemCVector(mod, [
          Vector(
            {'dividend': BigInt.from(15), 'divisor': BigInt.from(3)},
            {'quotient': BigInt.from(5), 'remainder': BigInt.zero},
          ),
        ]);
      }
    });

    test('C++ keyword port names are collision-safe', () async {
      final mod = CppKeywordModule(Logic(width: 8), Logic(width: 8));
      await mod.build();

      final systemc = SystemCService(mod, register: false).output;
      expect(systemc, contains(' auto_{"auto_"};'));
      expect(systemc, contains(' auto__{"auto__"};'));
      expect(systemc, contains(' concept_{"concept_"};'));

      SimCompare.checkSystemCVector(mod, [
        Vector(
          {'auto': 0x12, 'auto_': 0x34},
          {'concept': 0x12, 'result': 0x34},
        ),
      ]);
    });

    test('explicit clock vectors retain edges and held clock levels', () async {
      final mod = FlopModule(Logic(), Logic(), Logic(width: 8));
      await mod.build();
      final vectors = [
        Vector({'clk': 0, 'reset': 1, 'd': 0}, {}),
        Vector({'clk': 1}, {'q': 0}),
        Vector({'clk': 0, 'reset': 0, 'd': 0x12}, {'q': 0}),
        Vector({'d': 0x34}, {'q': 0}),
        Vector({'clk': 1}, {'q': 0x34}),
        Vector({'d': 0x56}, {'q': 0x34}),
        Vector({'clk': 0}, {'q': 0x34}),
        Vector({'clk': 1}, {'q': 0x56}),
      ];
      await SimCompare.checkFunctionalVector(mod, vectors);
      SimCompare.checkIverilogVector(mod, vectors);
      SimCompare.checkSystemCVector(mod, vectors);
    });

    test('reusable executables distinguish automatic and vector clocks',
        () async {
      final mod = FlopModule(Logic(), Logic(), Logic(width: 8));
      await mod.build();
      final automatic = SimCompare.buildSystemCVectorExecutable(mod);
      final driven = SimCompare.buildSystemCVectorExecutable(mod,
          drivenClockNames: {'clk'});
      if (automatic == null || driven == null) {
        return;
      }
      expect(driven.binaryPath, isNot(automatic.binaryPath));
      expect(automatic.clockSignals, contains('clk'));
      expect(driven.clockSignals, isNot(contains('clk')));
      expect(
          () => SimCompare.checkSystemCVectors(automatic, [
                Vector({'clk': 0}, {})
              ]),
          throwsArgumentError);
      expect(
          () => SimCompare.buildSystemCVectorExecutable(mod,
              drivenClockNames: {'d'}),
          throwsArgumentError);
      SimCompare.checkSystemCVectors(driven, [
        Vector({'clk': 0, 'reset': 1, 'd': 0}, {}),
        Vector({'clk': 1}, {'q': 0}),
        Vector({'clk': 0, 'reset': 0, 'd': 7}, {'q': 0}),
        Vector({'clk': 1}, {'q': 7}),
        Vector({'d': 8}, {'q': 7}),
      ]);
      SimCompare.checkSystemCVectors(automatic, [
        Vector({'reset': 1, 'd': 0}, {'q': 0}),
        Vector({'reset': 0, 'd': 7}, {'q': 0}),
        Vector({'d': 8}, {'q': 7}),
      ]);
    });

    test('counter module passes vectors', () async {
      final clk = SimpleClockGenerator(10).clk;
      final reset = Logic(name: 'reset');
      final en = Logic(name: 'en');
      final mod = SimpleCounter(clk, reset, en);
      await mod.build();

      // Same vectors as counter_test.dart (iverilog-compatible timing)
      final vectors = [
        Vector({'en': 0, 'reset': 0}, {}),
        Vector({'en': 0, 'reset': 1}, {'val': 0}),
        Vector({'en': 1, 'reset': 1}, {'val': 0}),
        Vector({'en': 1, 'reset': 0}, {'val': 0}),
        Vector({'en': 1, 'reset': 0}, {'val': 1}),
        Vector({'en': 1, 'reset': 0}, {'val': 2}),
        Vector({'en': 1, 'reset': 0}, {'val': 3}),
        Vector({'en': 0, 'reset': 0}, {'val': 4}),
        Vector({'en': 0, 'reset': 0}, {'val': 4}),
        Vector({'en': 1, 'reset': 0}, {'val': 4}),
        Vector({'en': 0, 'reset': 0}, {'val': 5}),
      ];

      SimCompare.checkSystemCVector(mod, vectors);
    });

    test('flip-flop module passes vectors', () async {
      final clk = SimpleClockGenerator(10).clk;
      final reset = Logic(name: 'reset');
      final d = Logic(name: 'd', width: 8);
      final mod = FlopModule(clk, reset, d);
      await mod.build();

      // Flop: output follows input with 1-cycle latency
      final vectors = [
        Vector({'d': 0, 'reset': 1}, {'q': 0}),
        Vector({'d': 0, 'reset': 1}, {'q': 0}),
        Vector({'d': 0xAA, 'reset': 0}, {'q': 0}),
        Vector({'d': 0xBB, 'reset': 0}, {'q': 0xAA}),
        Vector({'d': 0xCC, 'reset': 0}, {'q': 0xBB}),
        Vector({'d': 0xDD, 'reset': 0}, {'q': 0xCC}),
      ];

      SimCompare.checkSystemCVector(mod, vectors);
    });

    test('flip-flop with enable passes vectors', () async {
      final clk = SimpleClockGenerator(10).clk;
      final reset = Logic(name: 'reset');
      final en = Logic(name: 'en');
      final d = Logic(name: 'd', width: 8);
      final mod = FlopEnModule(clk, reset, en, d);
      await mod.build();

      // When en=0, q holds; when en=1, q follows d with 1-cycle latency
      final vectors = [
        Vector({'d': 0, 'en': 0, 'reset': 1}, {'q': 0}),
        Vector({'d': 0, 'en': 0, 'reset': 1}, {'q': 0}),
        Vector({'d': 0x42, 'en': 1, 'reset': 0}, {'q': 0}),
        Vector({'d': 0x55, 'en': 1, 'reset': 0}, {'q': 0x42}),
        Vector({'d': 0xFF, 'en': 0, 'reset': 0}, {'q': 0x55}),
        Vector({'d': 0x00, 'en': 0, 'reset': 0}, {'q': 0x55}),
        Vector({'d': 0x99, 'en': 1, 'reset': 0}, {'q': 0x55}),
        Vector({'d': 0xAA, 'en': 1, 'reset': 0}, {'q': 0x99}),
      ];

      SimCompare.checkSystemCVector(mod, vectors);
    });

    test('mixed reset modes remain separate compiled processes', () async {
      final clk = SimpleClockGenerator(10).clk;
      final reset = Logic(name: 'reset');
      final d = Logic(name: 'd', width: 8);
      final mod = MixedResetModesModule(clk, reset, d);
      await mod.build();

      final vectors = [
        Vector({
          'd': 0,
          'reset': 1
        }, {
          'syncQ': 0,
          'asyncQ': 0,
          'syncSequential': 0,
          'asyncSequential': 0,
        }),
        Vector({
          'd': 0x5a,
          'reset': 0
        }, {
          'syncQ': 0,
          'asyncQ': 0,
          'syncSequential': 0,
          'asyncSequential': 0,
        }),
        Vector({
          'd': 0x5a,
          'reset': 0
        }, {
          'syncQ': 0x5a,
          'asyncQ': 0x5a,
          'syncSequential': 0x5a,
          'asyncSequential': 0x5a,
        }),
        // Reset is asserted after the previous rising edge. Async members
        // reset before this check; synchronous members retain their values.
        Vector({
          'd': 0x5a,
          'reset': 1
        }, {
          'syncQ': 0x5a,
          'asyncQ': 0,
          'syncSequential': 0x5a,
          'asyncSequential': 0,
        }),
        // The next rising edge resets the synchronous members.
        Vector({
          'd': 0x5a,
          'reset': 1
        }, {
          'syncQ': 0,
          'asyncQ': 0,
          'syncSequential': 0,
          'asyncSequential': 0,
        }),
      ];

      SimCompare.checkSystemCVector(mod, vectors);
    });

    test('clocked processes capture known data on the first driven edge',
        () async {
      final mod = FirstEdgeCaptureModule(
        Logic(name: 'clk'),
        Logic(name: 'd', width: 8),
      );
      await mod.build();

      final vectorExecutable = SimCompare.buildSystemCVectorExecutable(mod);
      if (vectorExecutable == null) {
        return;
      }

      final toolchain = SystemCToolchain.find()!;

      final tempDir =
          Directory('tmp_test').createTempSync('systemc_first_driven_edge_');
      final source = File('${tempDir.path}/first_edge.cpp');
      final executable = '${tempDir.path}/first_edge';
      try {
        source.writeAsStringSync('''
#include <systemc.h>

${SystemCService(mod, register: false).output}

int sc_main(int, char*[]) {
  sc_signal<bool> clk("clk");
  sc_signal<sc_uint<8>> d("d");
  sc_signal<sc_uint<8>> flopQ("flopQ");
  sc_signal<sc_uint<8>> sequentialQ("sequentialQ");
  FirstEdgeCaptureModule dut("dut");
  dut.clk(clk);
  dut.d(d);
  dut.flopQ(flopQ);
  dut.sequentialQ(sequentialQ);

  clk.write(false);
  d.write(42);
  sc_start(SC_ZERO_TIME);
  clk.write(true);
  sc_start(sc_time(1, SC_NS));

  if (flopQ.read() != 42 || sequentialQ.read() != 42) {
    cerr << "first edge capture failed: flopQ=" << flopQ.read()
         << ", sequentialQ=" << sequentialQ.read() << endl;
    return 1;
  }
  return 0;
}
''');

        final compile = Process.runSync(
          'g++',
          [
            '-std=${toolchain.cxxStandard}',
            '-I${toolchain.include}',
            source.path,
            '-L${vectorExecutable.scLib}',
            if (Platform.isMacOS) '-Wl,-rpath,${vectorExecutable.scLib}',
            '-lsystemc',
            '-o',
            executable,
          ],
        );
        expect(
          compile.exitCode,
          0,
          reason: 'Could not compile first-edge SystemC regression:\n'
              '${compile.stdout}\n${compile.stderr}',
        );

        final run = Process.runSync(
          executable,
          const [],
          environment: {
            if (Platform.isMacOS)
              'DYLD_LIBRARY_PATH': vectorExecutable.scLib
            else
              'LD_LIBRARY_PATH': vectorExecutable.scLib,
            'SC_COPYRIGHT_MESSAGE': 'DISABLE',
          },
        );
        expect(
          run.exitCode,
          0,
          reason: 'First-edge SystemC regression failed:\n'
              '${run.stdout}\n${run.stderr}',
        );
      } finally {
        tempDir.deleteSync(recursive: true);
      }
    });

    test('independent inline gates each evaluate once', () async {
      final mod = GateModule(Logic(name: 'a'), Logic(name: 'b'));
      await mod.build();

      final systemc = SystemCService(mod, register: false).output;
      // No gate reads another, so each is its own method, sensitive only to
      // the inputs it reads.
      final methods =
          RegExp(r'SC_METHOD\(evaluate_\d+\);').allMatches(systemc).toList();
      expect(methods, hasLength(3));
      expect(systemc, contains('rohd_value_a_and_b = a.read() & b.read();'));
      expect(systemc, contains('rohd_value_a_or_b = a.read() | b.read();'));
      expect(systemc, contains('rohd_value_not_a = !a.read();'));
      expect(systemc, contains('a_and_b = rohd_value_a_and_b;'));
    });

    test('chained inline gates evaluate in order in one method', () async {
      final mod = ChainedGateModule(
        Logic(name: 'a'),
        Logic(name: 'b'),
        Logic(name: 'c'),
      );
      await mod.build();

      final systemc = SystemCService(mod, register: false).output;
      final sensitivityBlocks = RegExp(
        r'SC_METHOD\(evaluate_\d+\);\n((?:    sensitive << .+;\n)+)',
      ).allMatches(systemc).map((match) => match.group(1)!).toList();

      // The chain reads its own intermediate from a local, so the method is
      // sensitive only to the chain's inputs and evaluates once per change.
      expect(sensitivityBlocks, hasLength(1));
      expect(
        sensitivityBlocks.single,
        allOf(
          contains('sensitive << a;'),
          contains('sensitive << b;'),
          contains('sensitive << c;'),
          isNot(contains('sensitive << mid;')),
        ),
      );
      expect(systemc.indexOf('rohd_value_mid ='),
          lessThan(systemc.lastIndexOf('rohd_value_mid')));
    });

    test('an array written by one clocked thread is one packed register',
        () async {
      final clk = SimpleClockGenerator(10).clk;
      final we = Logic(name: 'we');
      final addr = Logic(name: 'addr', width: 2);
      final data = Logic(name: 'data', width: 4);
      final mod = _ArrayRegisters(clk, we, addr, data);
      await mod.build();

      final systemc = SystemCService(mod, register: false).output;
      expect(systemc, contains('sc_uint<16> rohd_next_bank = bank.read();'));
      expect(systemc, contains('rohd_next_bank.range(15, 12) = data.read();'));
      expect(systemc, contains('bank = rohd_next_bank;'));
      expect(systemc, isNot(contains('bank_1__1_')));

      final result = await SimCompare.systemcSimCompare(
        mod,
        clk,
        stimulus: () async {
          we.inject(1);
          addr.inject(0);
          data.inject(5);
          for (var i = 1; i < 8; i++) {
            Simulator.registerAction(10 * i + 3, () {
              we.put(i != 5);
              addr.put(i % 4);
              data.put(3 * i + 1);
            });
          }
          Simulator.setMaxSimTime(100);
        },
      );
      expect(result, isTrue);
    }, skip: systemCIntegrationSkip);

    test('counter trace-based comparison', () async {
      final clk = SimpleClockGenerator(10).clk;
      final reset = Logic(name: 'reset');
      final en = Logic(name: 'en');
      final mod = SimpleCounter(clk, reset, en);
      await mod.build();

      // Use the trace-based approach: just write normal simulation code,
      // no vectors needed. The method records all I/O at every clock edge
      // and replays through SystemC.
      final result = await SimCompare.systemcSimCompare(
        mod,
        clk,
        stimulus: () async {
          reset.inject(1);
          en.inject(0);
          Simulator.registerAction(25, () {
            reset.put(0);
            en.put(1);
          });
          Simulator.registerAction(65, () {
            en.put(0);
          });
          Simulator.registerAction(85, () {
            en.put(1);
          });
          Simulator.setMaxSimTime(120);
        },
      );
      expect(result, isTrue);
    }, skip: systemCIntegrationSkip);
  });
}
