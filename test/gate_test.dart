// Copyright (C) 2021-2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// gate_test.dart
// Unit tests for basic gates
//
// 2021 May 7
// Author: Max Korbel <max.korbel@intel.com>

import 'dart:math';

import 'package:rohd/rohd.dart';
import 'package:rohd/src/utilities/simcompare.dart';
import 'package:test/test.dart';

class ContentionModule extends Module {
  Logic get y => output('y');
  ContentionModule() : super(name: 'contentionmodule') {
    final y = addOutput('y');
    y <= ~y;
  }
}

/// Selects between two [Const] values using a `mux<Logic>` output.
class _ConstMuxModule extends Module {
  Logic get out => output('out');

  _ConstMuxModule(Logic sel) : super(name: 'const_mux') {
    sel = addInput('sel', sel);
    addOutput('out') <= mux<Logic>(sel, Const(1), Const(0));
  }
}

class GateTestModule extends Module {
  Logic get aBar => output('a_bar');
  Logic get aAndB => output('a_and_b');
  Logic get aOrB => output('a_or_b');
  Logic get aXorB => output('a_xor_b');

  GateTestModule(Logic a, Logic b) : super(name: 'gatetestmodule') {
    a = addInput('a', a);
    b = addInput('b', b);

    final aBar = addOutput('a_bar');
    final aAndB = addOutput('a_and_b');
    final aOrB = addOutput('a_or_b');
    final aXorB = addOutput('a_xor_b');

    aBar <= ~a;
    aAndB <= a & b;
    aOrB <= a | b;
    aXorB <= a ^ b;
  }
}

class UnaryGateTestModule extends Module {
  UnaryGateTestModule(Logic a) : super(name: 'ugatetestmodule') {
    a = addInput('a', a, width: a.width);

    final aAnd = addOutput('a_and');
    final aOr = addOutput('a_or');
    final aXor = addOutput('a_xor');

    aAnd <= a.and();
    aOr <= a.or();
    aXor <= a.xor();
  }
}

class Absolute extends Module {
  Absolute(Logic a) : super(name: 'absolute') {
    a = addInput('a', a, width: a.width);

    final y = addOutput('y', width: a.width);

    y <= a.abs();
  }
}

class ShiftTestModule extends Module {
  dynamic constant; // int or BigInt

  ShiftTestModule(Logic a, Logic b,
      {this.constant = 3, bool useExplicitConstShiftModules = false})
      : super(name: 'shifttestmodule') {
    a = addInput('a', a, width: a.width);
    b = addInput('b', b, width: b.width);

    final aRshiftB = addOutput('a_rshift_b', width: a.width);
    final aLshiftB = addOutput('a_lshift_b', width: a.width);
    final aArshiftB = addOutput('a_arshift_b', width: a.width);

    final aRshiftConst = addOutput('a_rshift_const', width: a.width);
    final aLshiftConst = addOutput('a_lshift_const', width: a.width);
    final aArshiftConst = addOutput('a_arshift_const', width: a.width);

    aRshiftB <= a >>> b;
    aLshiftB <= a << b;
    aArshiftB <= a >> b;
    if (useExplicitConstShiftModules) {
      aRshiftConst <= RShift(a, constant).out;
      aLshiftConst <= LShift(a, constant).out;
      aArshiftConst <= ARShift(a, constant).out;
    } else {
      aRshiftConst <= a >>> constant;
      aLshiftConst <= a << constant;
      aArshiftConst <= a >> constant;
    }
  }
}

class MuxWrapper extends Module {
  MuxWrapper(Logic control, Logic d0, Logic d1) : super(name: 'muxwrapper') {
    control = addInput('control', control);
    d0 = addInput('d0', d0, width: d0.width);
    d1 = addInput('d1', d1, width: d1.width);
    final y = addOutput('y', width: d0.width);

    y <= Mux(control, d1, d0).out;
  }
}

class IndexGateTestModule extends Module {
  IndexGateTestModule(Logic original, Logic index)
      : super(name: 'indexgatetestmodule') {
    original = addInput('original', original, width: original.width);
    index = addInput('index', index, width: index.width);
    final bitSet = addOutput('index_output');

    bitSet <= original[index];
  }
}

/// A module with a signal driven by a [Const].
class ConstAliasModule extends Module {
  /// The constant source protected from mutation.
  late final Const constant = Const(0);

  /// A named signal driven by [constant].
  late final Logic alias = constant.named('alias');

  /// Creates a module whose output is driven by [alias].
  ConstAliasModule() : super(name: 'constaliasmodule') {
    addOutput('out') <= alias;
  }
}

class DirectGateOutputsModule extends Module {
  DirectGateOutputsModule(Logic a, Logic b) : super(name: 'direct_gate_mod') {
    a = addInput('a', a, width: a.width);
    b = addInput('b', b, width: b.width);

    final notGate = AndUnary(a);
    final andGate = And2Gate(a, b);
    final cmpGate = LessThan(a, b);
    final muxGate = Mux(a[0], b, a);
    final addGate = Add(a, 1);
    final subtractGate = Subtract(a, b);
    final multiplyGate = Multiply(a, b);
    final divideGate = Divide(a, b);
    final moduloGate = Modulo(a, b);
    final powerGate = Power(a, 2);
    final equalsGate = Equals(a, b);
    final notEqualsGate = NotEquals(a, b);
    final greaterThanGate = GreaterThan(a, b);
    final lessThanOrEqualGate = LessThanOrEqual(a, b);
    final greaterThanOrEqualGate = GreaterThanOrEqual(a, b);
    final replicateGate = ReplicationOp(a[0], 3);

    addOutput('unary_y') <= notGate.out;
    addOutput('and_y', width: a.width) <= andGate.out;
    addOutput('cmp_y') <= cmpGate.out;
    addOutput('mux_y', width: a.width) <= muxGate.out;
    addOutput('add_out', width: a.width) <= addGate.sum;
    addOutput('add_y', width: a.width) <= addGate.sum;
    addOutput('add_carry') <= addGate.carry;
    addOutput('subtracted', width: a.width) <= subtractGate.out;
    addOutput('multiplied', width: a.width) <= multiplyGate.out;
    addOutput('divided', width: a.width) <= divideGate.out;
    addOutput('modulo', width: a.width) <= moduloGate.out;
    addOutput('power', width: a.width) <= powerGate.out;
    addOutput('equals') <= equalsGate.out;
    addOutput('not_equals') <= notEqualsGate.out;
    addOutput('greater_than') <= greaterThanGate.out;
    addOutput('less_than_or_equal') <= lessThanOrEqualGate.out;
    addOutput('greater_than_or_equal') <= greaterThanOrEqualGate.out;
    addOutput('replicated', width: 3) <= replicateGate.replicated;
  }
}

void main() {
  tearDown(() async {
    await Simulator.reset();
  });

  group('functional', () {
    test('left shift output narrows expanded SystemVerilog width', () {
      final shifted = LShift(Logic(width: 4), 1);

      expect(shifted.out.width, 4);
    });

    test('binary gates require equal width inputs', () {
      final a = Logic(name: 'a', width: 2);
      final b = Logic(name: 'b', width: 3);

      expect(
        () => a & b,
        throwsA(
          isA<PortWidthMismatchException>().having(
            (exception) => exception.message,
            'message',
            allOf(
              contains('Expected ports'),
              contains('to be the same width'),
            ),
          ),
        ),
      );
    });

    test('gate modules expose helpers and validate widths', () async {
      final mod = DirectGateOutputsModule(Logic(width: 4), Logic(width: 4));
      await mod.build();

      final vectors = [
        Vector({
          'a': 0xf,
          'b': 0x3,
        }, {
          'unary_y': 1,
          'and_y': 0x3,
          'cmp_y': 0,
          'mux_y': 0x3,
          'add_out': 0,
          'add_y': 0,
          'add_carry': 1,
          'subtracted': 0xc,
          'multiplied': 0xd,
          'divided': 5,
          'modulo': 0,
          'power': 1,
          'equals': 0,
          'not_equals': 1,
          'greater_than': 1,
          'less_than_or_equal': 0,
          'greater_than_or_equal': 1,
          'replicated': 7,
        }),
        Vector({
          'a': 0x2,
          'b': 0x5,
        }, {
          'unary_y': 0,
          'and_y': 0,
          'cmp_y': 1,
          'mux_y': 0x2,
          'add_out': 0x3,
          'add_y': 0x3,
          'add_carry': 0,
          'subtracted': 0xd,
          'multiplied': 0xa,
          'divided': 0,
          'modulo': 2,
          'power': 4,
          'equals': 0,
          'not_equals': 1,
          'greater_than': 0,
          'less_than_or_equal': 1,
          'greater_than_or_equal': 0,
          'replicated': 0,
        }),
        Vector({
          'a': 0x7,
          'b': 0x0,
        }, {
          'unary_y': 0,
          'and_y': 0,
          'cmp_y': 0,
          'mux_y': 0,
          'add_out': 0x8,
          'add_y': 0x8,
          'add_carry': 0,
          'subtracted': 0x7,
          'multiplied': 0,
          'divided': LogicValue.filled(4, LogicValue.x),
          'modulo': LogicValue.filled(4, LogicValue.x),
          'power': 1,
          'equals': 0,
          'not_equals': 1,
          'greater_than': 1,
          'less_than_or_equal': 0,
          'greater_than_or_equal': 1,
          'replicated': 7,
        }),
      ];

      await SimCompare.checkFunctionalVector(mod, vectors);
      SimCompare.checkIverilogVector(mod, vectors);

      expect(() => LessThan(Logic(width: 2), Logic(width: 3)),
          throwsA(isA<PortWidthMismatchException>()));
      expect(() => Add(Logic(width: 2), Logic(width: 3)),
          throwsA(isA<PortWidthMismatchException>()));
      expect(() => Mux(Logic(width: 2), Logic(), Logic()),
          throwsA(isA<PortWidthMismatchException>()));
      expect(() => Mux(Logic(), Logic(width: 2), Logic(width: 3)),
          throwsA(isA<PortWidthMismatchException>()));
      expect(() => ReplicationOp(Logic(), 0), throwsA(isA<Exception>()));
      expect(() => AndUnary(Logic()).inlineVerilog({}), throwsA(anything));
    });

    test('NotGate single bit', () async {
      final a = Logic();
      final gtm = GateTestModule(a, Logic());
      final out = gtm.aBar;
      await gtm.build();
      a.put(1);
      expect(out.value.toInt(), equals(0));
      a.put(0);
      expect(out.value.toInt(), equals(1));
    });

    test('Contention not gate', () async {
      final mod = ContentionModule();
      await mod.build();
      mod.y.put(0);
      expect(mod.y.value, equals(LogicValue.x));
    });

    test('And2Gate single bit', () async {
      final a = Logic();
      final b = Logic();
      final gtm = GateTestModule(a, b);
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
    });

    test('Or2Gate single bit', () async {
      final a = Logic();
      final b = Logic();
      final gtm = GateTestModule(a, b);
      final out = gtm.aOrB;
      await gtm.build();
      a.put(0);
      b.put(0);
      expect(out.value.toInt(), equals(0));
      a.put(0);
      b.put(1);
      expect(out.value.toInt(), equals(1));
      a.put(1);
      b.put(0);
      expect(out.value.toInt(), equals(1));
      a.put(1);
      b.put(1);
      expect(out.value.toInt(), equals(1));
    });

    test('Xor2Gate single bit', () async {
      final a = Logic();
      final b = Logic();
      final gtm = GateTestModule(a, b);
      final out = gtm.aXorB;
      await gtm.build();
      a.put(0);
      b.put(0);
      expect(out.value.toInt(), equals(0));
      a.put(0);
      b.put(1);
      expect(out.value.toInt(), equals(1));
      a.put(1);
      b.put(0);
      expect(out.value.toInt(), equals(1));
      a.put(1);
      b.put(1);
      expect(out.value.toInt(), equals(0));
    });
  });

  test('mux shorthand', () {
    final control = Logic();
    final d0 = Logic();
    final d1 = Logic();
    final result = mux(control, d1, d0);

    d0.put(0);
    d1.put(1);
    control.put(0);

    expect(result.value, LogicValue.zero);

    control.put(1);

    expect(result.value, LogicValue.one);
  });

  group('Cases', () {
    test('test LogicValue', () {
      final control = Logic(width: 8);
      final d0 = Logic(width: 8)..put(LogicValue.ofInt(2, 8));
      final d1 = Logic(width: 8)..put(LogicValue.ofInt(3, 8));
      final result = cases(
          control,
          {
            d0: LogicValue.ofInt(2, 8),
            d1: LogicValue.ofInt(3, 8),
          },
          width: 8);

      control.put(2);

      expect(result.value, LogicValue.ofInt(2, 8));

      control.put(3);

      expect(result.value, LogicValue.ofInt(3, 8));
    });

    test('test Int', () {
      final control = Logic(width: 4)..put(LogicValue.ofInt(2, 4));
      const d0 = 2;
      const d1 = 3;

      final result = cases(
          control,
          {
            d0: 2,
            d1: 3,
          },
          width: 4,
          defaultValue: 3);

      expect(result.value, LogicValue.ofInt(2, 4));
    });

    test('test Logic', () {
      final control = Logic();
      final d0 = Logic()..put(LogicValue.zero);
      final d1 = Logic()..put(LogicValue.one);
      final result = cases(control, {
        d0: LogicValue.zero,
        d1: LogicValue.one,
      });

      control.put(0);
      expect(result.value, LogicValue.zero);

      control.put(1);
      expect(result.value, LogicValue.one);
    });

    test('test Default', () {
      final control = Logic(width: 4);
      const d0 = 1;
      const d1 = 2;
      final result = cases(
          control,
          {
            d0: 1,
            d1: 2,
          },
          width: 4,
          defaultValue: 3);

      control.put(LogicValue.zero);
      expect(result.value, LogicValue.ofInt(3, 4));
    });

    test('test Exceptions(Int)', () {
      final control = Logic(width: 4);
      final d0 = Logic(width: 4);
      final d1 = Logic(width: 8);

      control.put(LogicValue.ofInt(2, 4));
      d0.put(LogicValue.ofInt(2, 4));
      d1.put(LogicValue.ofInt(3, 8));

      expect(() => cases(control, {d0: 2, d1: 3}, width: 4),
          throwsA(isA<SignalWidthMismatchException>()));
    });

    test('test Condition width mismatch Exception', () {
      final control = Logic();
      final d0 = Logic();
      final d1 = Logic(width: 8);

      control.put(LogicValue.zero);
      d0.put(LogicValue.zero);
      d1.put(LogicValue.ofInt(1, 8));

      expect(
          () =>
              cases(control, {d0: LogicValue.zero, d1: LogicValue.ofInt(1, 8)}),
          throwsA(isA<SignalWidthMismatchException>()));
    });

    test('test Expression width mismatch Exception for Logic', () {
      final control = Logic();
      final d0 = Logic(width: 8);
      final d1 = Logic(width: 8);

      control.put(LogicValue.one);

      expect(
          () => cases(control, {d0: Logic(width: 8), d1: Logic(width: 8)},
              width: 8),
          throwsA(isA<SignalWidthMismatchException>()));
    });

    test('test Expression width mismatch Exception for LogicValue', () {
      final control = Logic();
      final d0 = LogicValue.ofInt(0, 8);
      final d1 = LogicValue.ofInt(1, 8);

      control.put(LogicValue.one);

      expect(
          () => cases(
              control, {d0: LogicValue.ofInt(0, 8), d1: LogicValue.ofInt(1, 8)},
              width: 8),
          throwsA(isA<SignalWidthMismatchException>()));
    });

    test('test Null width Exception', () {
      final control = Logic();
      const d0 = 2;
      const d1 = 4;

      control.put(LogicValue.zero);
      expect(() => cases(control, {d0: 2, d1: 4}, defaultValue: 3),
          throwsA(isA<SignalWidthMismatchException>()));
    });
  });

  group('constant gate optimizations', () {
    test('Const cannot be mutated', () async {
      final module = ConstAliasModule();
      final constant = module.constant;
      final alias = module.alias;

      expect(() => constant.put(1), throwsA(isA<UnassignableException>()));
      expect(() => constant.inject(1), throwsA(isA<UnassignableException>()));
      expect(
          () => alias.put(1),
          throwsA(isA<UnassignableException>().having(
              (exception) => exception.message,
              'message',
              allOf(
                contains('"${alias.name}" cannot be updated'),
                contains('is driven by immutable signal'),
                contains('A `Const` value cannot be modified'),
              ))));
      expect(() => alias.inject(1), throwsA(isA<UnassignableException>()));
      expect(constant.value, LogicValue.zero);
      expect(alias.value, LogicValue.zero);

      await module.build();
      expect(module.dumpSystemVerilog(), contains("1'h0"));
    });

    test('bitwise NOT folds Const inputs', () {
      final result = ~Const(LogicValue.ofString('01xz'));

      expect(result, isA<Const>());
      expect(result.value, LogicValue.ofString('10xx'));

      final normalResult = ~(Logic()..put(1));
      expect(normalResult, isNot(isA<Const>()));
      expect(normalResult.value, LogicValue.zero);
    });

    test('bitwise AND folds only four-state-safe cases', () {
      final signal = Logic(width: 4)..put(LogicValue.ofString('10z1'));
      final zeros = Const(0, width: 4);
      final ones = Const(0xf, width: 4);

      expect(signal & zeros, same(zeros));
      expect(zeros & signal, same(zeros));

      final identityResult = signal & ones;
      expect(identityResult, isNot(same(signal)));
      expect(identityResult.value, LogicValue.ofString('10x1'));

      final folded = Const(LogicValue.ofString('11x1')) &
          Const(LogicValue.ofString('1011'));
      expect(folded, isA<Const>());
      expect(folded.value, LogicValue.ofString('10x1'));

      expect(() => Const(0, width: 2) & Logic(),
          throwsA(isA<PortWidthMismatchException>()));
    });

    test('bitwise OR folds only four-state-safe cases', () {
      final signal = Logic(width: 4)..put(LogicValue.ofString('01z0'));
      final zeros = Const(0, width: 4);
      final ones = Const(0xf, width: 4);

      expect(signal | ones, same(ones));
      expect(ones | signal, same(ones));

      final identityResult = signal | zeros;
      expect(identityResult, isNot(same(signal)));
      expect(identityResult.value, LogicValue.ofString('01x0'));

      final folded = Const(LogicValue.ofString('10x0')) |
          Const(LogicValue.ofString('0101'));
      expect(folded, isA<Const>());
      expect(folded.value, LogicValue.ofString('11x1'));

      expect(() => Const(0, width: 2) | Logic(),
          throwsA(isA<PortWidthMismatchException>()));
    });

    test('bitwise XOR folds only when both inputs are Const', () {
      final folded = Const(LogicValue.ofString('10x0')) ^
          Const(LogicValue.ofString('0101'));
      expect(folded, isA<Const>());
      expect(folded.value, LogicValue.ofString('11x1'));

      final signal = Logic(width: 4)..put(LogicValue.ofString('01z0'));
      final identityResult = Const(0, width: 4) ^ signal;
      expect(identityResult, isNot(same(signal)));
      expect(identityResult.value, LogicValue.ofString('01x0'));
    });

    test('reductions and comparisons fold Const inputs', () {
      final value = Const(0xa, width: 4);

      expect(value.and(), isA<Const>());
      expect(value.and().value, LogicValue.zero);
      expect(value.or().value, LogicValue.one);
      expect(value.xor().value, LogicValue.zero);

      final equal = value.eq(Const(0xa, width: 4));
      final notEqual = value.neq(0xb);
      final notEqualConst = value.neq(Const(0xb, width: 4));
      expect(equal, isA<Const>());
      expect(equal.value, LogicValue.one);
      expect(notEqual, isA<Const>());
      expect(notEqual.value, LogicValue.one);
      expect(notEqualConst, isA<Const>());
      expect(notEqualConst.value, LogicValue.one);

      final unknown = Const(LogicValue.z).eq(Const(LogicValue.z));
      expect(unknown, isA<Const>());
      expect(unknown.value, LogicValue.x);
    });

    test('comparisons with mutable Logic retain comparison modules', () {
      final value = Const(0xa, width: 4);
      final mutable = Logic(width: 4)..put(0xa);

      final equal = value.eq(mutable);
      final notEqual = value.neq(mutable);

      expect(equal.parentModule, isA<Equals>());
      expect(notEqual.parentModule, isA<NotEquals>());
      expect(equal.value, LogicValue.one);
      expect(notEqual.value, LogicValue.zero);

      mutable.put(0xb);
      expect(equal.value, LogicValue.zero);
      expect(notEqual.value, LogicValue.one);
    });

    test('shifts by constant zero return the original signal', () {
      final signal = Logic(width: 4)..put(LogicValue.ofString('10z1'));

      expect(signal << 0, same(signal));
      expect(signal >> Const(0), same(signal));
      expect(signal >>> BigInt.zero, same(signal));

      final constant = Const(bin('1010'), width: 4);
      expect(constant << 0, same(constant));
      expect(constant >> BigInt.zero, same(constant));
      expect(constant >>> Const(0), same(constant));

      final left = constant << 1;
      final right = constant >>> 1;
      final arithmeticRight = constant >> 1;
      expect(left, isA<Const>());
      expect(left.value, LogicValue.ofString('0100'));
      expect(right.value, LogicValue.ofString('0101'));
      expect(arithmeticRight.value, LogicValue.ofString('1101'));
    });

    test('Const shifts by mutable Logic retain shift modules', () {
      final constant = Const(bin('1010'), width: 4);
      final amount = Logic(width: 2)..put(1);

      final left = constant << amount;
      final right = constant >>> amount;
      final arithmeticRight = constant >> amount;

      expect(left.parentModule, isA<LShift>());
      expect(right.parentModule, isA<RShift>());
      expect(arithmeticRight.parentModule, isA<ARShift>());
      expect(left.value, LogicValue.ofString('0100'));
      expect(right.value, LogicValue.ofString('0101'));
      expect(arithmeticRight.value, LogicValue.ofString('1101'));

      amount.put(2);
      expect(left.value, LogicValue.ofString('1000'));
      expect(right.value, LogicValue.ofString('0010'));
      expect(arithmeticRight.value, LogicValue.ofString('1110'));
    });

    test('mux bypasses only valid constant controls', () {
      final d0 = Logic(width: 4);
      final d1 = Logic(width: 4);

      expect(mux(Const(0), d1, d0), same(d0));
      expect(mux(Const(1), d1, d0), same(d1));

      final invalidResult = mux(Const(LogicValue.z), d1, d0);
      expect(invalidResult, isNot(anyOf(same(d0), same(d1))));
      expect(invalidResult.value, LogicValue.filled(4, LogicValue.z));

      expect(() => mux(Const(0, width: 2), d1, d0),
          throwsA(isA<PortWidthMismatchException>()));
      expect(() => mux(Const(0), Logic(width: 2), d0),
          throwsA(isA<PortWidthMismatchException>()));
    });

    test(
        'mux with all-Const data operands needs mux<Logic> for a dynamic '
        'select', () async {
      final sel = Logic(name: 'sel');

      // Inferred Const output cannot be driven by a dynamic select.
      expect(() => mux(sel, Const(1), Const(0)), throwsA(isA<Exception>()),
          reason: 'mux with inferred Const output must not be constructible');

      final mod = _ConstMuxModule(sel);
      await mod.build();
      sel.put(0);
      expect(mod.out.value, LogicValue.zero, reason: 'sel=0 selects Const(0)');
      sel.put(1);
      expect(mod.out.value, LogicValue.one, reason: 'sel=1 selects Const(1)');
    });

    test('mux<Logic> with a Const control bypasses to the selected Const', () {
      final d1 = Const(1, width: 4);
      final d0 = Const(0, width: 4);
      expect(mux<Logic>(Const(1), d1, d0), same(d1));
      expect(mux<Logic>(Const(0), d1, d0), same(d0));
    });
  });

  group('simcompare', () {
    test('NotGate single bit', () async {
      final gtm = GateTestModule(Logic(), Logic());
      await gtm.build();
      final vectors = [
        Vector({'a': 1}, {'a_bar': 0}),
        Vector({'a': 0}, {'a_bar': 1}),
      ];
      await SimCompare.checkFunctionalVector(gtm, vectors);
      SimCompare.checkIverilogVector(gtm, vectors);
    });

    test('unary and', () async {
      final gtm = UnaryGateTestModule(Logic(width: 4));
      await gtm.build();
      final vectors = [
        Vector({'a': bin('0000')}, {'a_and': 0}),
        Vector({'a': bin('1010')}, {'a_and': 0}),
        Vector({'a': bin('1111')}, {'a_and': 1}),
        Vector({'a': bin('0001')}, {'a_and': 0}),
      ];
      await SimCompare.checkFunctionalVector(gtm, vectors);
      SimCompare.checkIverilogVector(gtm, vectors);
    });

    test('unary or', () async {
      final gtm = UnaryGateTestModule(Logic(width: 4));
      await gtm.build();
      final vectors = [
        Vector({'a': bin('0000')}, {'a_or': 0}),
        Vector({'a': bin('1010')}, {'a_or': 1}),
        Vector({'a': bin('1111')}, {'a_or': 1}),
        Vector({'a': bin('0001')}, {'a_or': 1}),
      ];
      await SimCompare.checkFunctionalVector(gtm, vectors);
      SimCompare.checkIverilogVector(gtm, vectors);
    });

    test('unary xor', () async {
      final gtm = UnaryGateTestModule(Logic(width: 4));
      await gtm.build();
      final vectors = [
        Vector({'a': bin('0000')}, {'a_xor': 0}),
        Vector({'a': bin('1010')}, {'a_xor': 0}),
        Vector({'a': bin('1111')}, {'a_xor': 0}),
        Vector({'a': bin('0001')}, {'a_xor': 1}),
      ];
      await SimCompare.checkFunctionalVector(gtm, vectors);
      SimCompare.checkIverilogVector(gtm, vectors);
    });

    test('Mux single bit', () async {
      final mod = MuxWrapper(Logic(), Logic(), Logic());
      await mod.build();
      final vectors = [
        Vector({'control': 1, 'd0': 0, 'd1': 1}, {'y': 1}),
        Vector({'control': 0, 'd0': 0, 'd1': 1}, {'y': 0}),
        Vector({'control': 0, 'd0': 1, 'd1': 1}, {'y': 1}),
      ];
      await SimCompare.checkFunctionalVector(mod, vectors);
      SimCompare.checkIverilogVector(mod, vectors);
    });

    test('absolute', () async {
      final mod = Absolute(Logic(width: 4));
      await mod.build();
      final sv = mod.dumpSystemVerilog();

      expect(sv, contains('a_twosComplement'));
      expect(sv, contains('a_absolute'));

      final vectors = [
        Vector({'a': bin('1111')}, {'y': bin('0001')}),
        Vector({'a': bin('0110')}, {'y': bin('0110')}),
        Vector({'a': bin('0010')}, {'y': bin('0010')}),
        Vector({'a': bin('1011')}, {'y': bin('0101')}),
      ];
      await SimCompare.checkFunctionalVector(mod, vectors);
      SimCompare.checkIverilogVector(mod, vectors);
    });

    test('Mux bus', () async {
      final mod = MuxWrapper(Logic(), Logic(width: 8), Logic(width: 8));
      await mod.build();
      final vector1 = [
        Vector({'control': 1, 'd0': 12, 'd1': 15}, {'y': 15}),
        Vector({'control': 0, 'd0': 18, 'd1': 7}, {'y': 18}),
        Vector({'control': 0, 'd0': 3, 'd1': 6}, {'y': 3}),
        Vector({'control': 0, 'd0': 10, 'd1': LogicValue.z}, {'y': 10}),
        Vector({'control': 1, 'd0': LogicValue.z, 'd1': 6}, {'y': 6}),
      ];

      final vector2 = [
        Vector(
            {'control': 1, 'd0': 6, 'd1': LogicValue.z}, {'y': LogicValue.z}),
        Vector({'control': LogicValue.z, 'd0': 10, 'd1': 6},
            {'y': LogicValue.ofString('0000xx10')}),
        Vector(
            {'control': 0, 'd0': LogicValue.z, 'd1': 10}, {'y': LogicValue.z}),
      ];

      await SimCompare.checkVectors(
        mod,
        vector1 + vector2,
        excludedBackends: const {
          SimCompareBackend.systemc:
              'SystemC does not model four-state values.',
        },
      );
    });

    group('shift', () {
      test('lshift logic', () async {
        final gtm = ShiftTestModule(Logic(width: 3), Logic(width: 8));
        await gtm.build();
        final vectors = [
          Vector({'a': bin('010'), 'b': 0}, {'a_lshift_b': bin('010')}),
          Vector({'a': bin('010'), 'b': 1}, {'a_lshift_b': bin('100')}),
          Vector({'a': bin('010'), 'b': 2}, {'a_lshift_b': bin('000')}),
          Vector({'a': bin('010'), 'b': 6}, {'a_lshift_b': bin('000')}),
        ];
        await SimCompare.checkFunctionalVector(gtm, vectors);
        SimCompare.checkIverilogVector(gtm, vectors);
      });

      test('rshift logic', () async {
        final gtm = ShiftTestModule(Logic(width: 3), Logic(width: 8));
        await gtm.build();
        final vectors = [
          Vector({'a': bin('010'), 'b': 0}, {'a_rshift_b': bin('010')}),
          Vector({'a': bin('010'), 'b': 1}, {'a_rshift_b': bin('001')}),
          Vector({'a': bin('010'), 'b': 2}, {'a_rshift_b': bin('000')}),
          Vector({'a': bin('010'), 'b': 6}, {'a_rshift_b': bin('000')}),
        ];
        await SimCompare.checkFunctionalVector(gtm, vectors);
        SimCompare.checkIverilogVector(gtm, vectors);
      });

      test('arshift logic', () async {
        final gtm = ShiftTestModule(Logic(width: 3), Logic(width: 8));
        await gtm.build();
        final vectors = [
          Vector({'a': bin('010'), 'b': 0}, {'a_arshift_b': bin('010')}),
          Vector({'a': bin('010'), 'b': 1}, {'a_arshift_b': bin('001')}),
          Vector({'a': bin('010'), 'b': 2}, {'a_arshift_b': bin('000')}),
          Vector({'a': bin('010'), 'b': 6}, {'a_arshift_b': bin('000')}),
          Vector({'a': bin('110'), 'b': 0}, {'a_arshift_b': bin('110')}),
          Vector({'a': bin('110'), 'b': 6}, {'a_arshift_b': bin('111')}),
        ];
        await SimCompare.checkFunctionalVector(gtm, vectors);
        SimCompare.checkIverilogVector(gtm, vectors);
      });

      test('lshift int', () async {
        final gtm =
            ShiftTestModule(Logic(width: 3), Logic(width: 8), constant: 1);
        await gtm.build();
        final vectors = [
          Vector({'a': bin('010')}, {'a_lshift_const': bin('100')}),
        ];
        await SimCompare.checkFunctionalVector(gtm, vectors);
        SimCompare.checkIverilogVector(gtm, vectors);
      });

      test('rshift int', () async {
        final gtm =
            ShiftTestModule(Logic(width: 3), Logic(width: 8), constant: 1);
        await gtm.build();
        final vectors = [
          Vector({'a': bin('010')}, {'a_rshift_const': bin('001')}),
        ];
        await SimCompare.checkFunctionalVector(gtm, vectors);
        SimCompare.checkIverilogVector(gtm, vectors);
      });

      test('arshift int', () async {
        final gtm =
            ShiftTestModule(Logic(width: 3), Logic(width: 8), constant: 1);
        await gtm.build();
        final vectors = [
          Vector({'a': bin('010')}, {'a_arshift_const': bin('001')}),
        ];
        await SimCompare.checkFunctionalVector(gtm, vectors);
        SimCompare.checkIverilogVector(gtm, vectors);
      });

      test('shift by Const', () async {
        final gtm = ShiftTestModule(
          Logic(width: 3),
          Logic(width: 8),
          constant: Const(1),
        );
        await gtm.build();
        final vectors = [
          Vector({
            'a': bin('110')
          }, {
            'a_arshift_const': bin('111'),
            'a_lshift_const': bin('100'),
            'a_rshift_const': bin('011'),
          }),
        ];
        await SimCompare.checkFunctionalVector(gtm, vectors);
        SimCompare.checkIverilogVector(gtm, vectors);
      });

      test('shift by const zero', () async {
        final gtm = ShiftTestModule(
          Logic(width: 3),
          Logic(width: 8),
          constant: 0,
          useExplicitConstShiftModules: true,
        );
        await gtm.build();
        final sv = gtm.dumpSystemVerilog();

        expect(sv, isNot(contains("0'h0")));

        final vectors = [
          Vector({
            'a': bin('010')
          }, {
            'a_arshift_const': bin('010'),
            'a_lshift_const': bin('010'),
            'a_rshift_const': bin('010')
          }),
        ];
        await SimCompare.checkFunctionalVector(gtm, vectors);
        SimCompare.checkIverilogVector(gtm, vectors);
      });

      test('large logic shifted by small bus', () async {
        final gtm =
            ShiftTestModule(Logic(width: 200), Logic(width: 60), constant: 70);
        await gtm.build();
        final vectors = [
          Vector({
            'a': BigInt.one << 100,
            'b': 70
          }, {
            'a_lshift_const': BigInt.one << 170,
            'a_rshift_const': BigInt.one << 30,
            'a_arshift_const': BigInt.one << 30,
            'a_lshift_b': BigInt.one << 170,
            'a_rshift_b': BigInt.one << 30,
            'a_arshift_b': BigInt.one << 30,
          }),
        ];
        await SimCompare.checkFunctionalVector(gtm, vectors);
        SimCompare.checkIverilogVector(gtm, vectors);
      });

      test('large logic shifted by large bus', () async {
        final gtm = ShiftTestModule(Logic(width: 200), Logic(width: 200),
            constant: BigInt.from(70));
        await gtm.build();
        final vectors = [
          Vector({
            'a': BigInt.one << 100,
            'b': 70
          }, {
            'a_lshift_const': BigInt.one << 170,
            'a_rshift_const': BigInt.one << 30,
            'a_arshift_const': BigInt.one << 30,
            'a_lshift_b': BigInt.one << 170,
            'a_rshift_b': BigInt.one << 30,
            'a_arshift_b': BigInt.one << 30,
          }),
        ];
        await SimCompare.checkFunctionalVector(gtm, vectors);
        SimCompare.checkIverilogVector(gtm, vectors);
      });

      test('small logic shifted by large bus', () async {
        final gtm =
            ShiftTestModule(Logic(width: 40), Logic(width: 200), constant: 10);
        await gtm.build();
        final vectors = [
          Vector({
            'a': BigInt.one << 20,
            'b': 10
          }, {
            'a_lshift_const': BigInt.one << 30,
            'a_rshift_const': BigInt.one << 10,
            'a_arshift_const': BigInt.one << 10,
            'a_lshift_b': BigInt.one << 30,
            'a_rshift_b': BigInt.one << 10,
            'a_arshift_b': BigInt.one << 10,
          }),
        ];
        await SimCompare.checkFunctionalVector(gtm, vectors);
        SimCompare.checkIverilogVector(gtm, vectors);
      });

      test('large logic shifted by huge value on large bus', () async {
        final gtm = ShiftTestModule(Logic(width: 200), Logic(width: 200),
            constant: BigInt.one << 100);
        await gtm.build();
        final vectors = [
          Vector({
            'a': BigInt.one << 199 | BigInt.one << 100,
            'b': BigInt.one << 100
          }, {
            'a_lshift_const': 0,
            'a_rshift_const': 0,
            'a_arshift_const': LogicValue.filled(200, LogicValue.one),
            'a_lshift_b': 0,
            'a_rshift_b': 0,
            'a_arshift_b': LogicValue.filled(200, LogicValue.one),
          }),
        ];
        await SimCompare.checkFunctionalVector(gtm, vectors);
        SimCompare.checkIverilogVector(gtm, vectors);
      });

      test('small logic shifted by huge value on large bus', () async {
        final gtm = ShiftTestModule(Logic(width: 40), Logic(width: 200),
            constant: BigInt.one << 100);
        await gtm.build();
        final vectors = [
          Vector({
            'a': BigInt.one << 200 | BigInt.one << 100,
            'b': BigInt.one << 100
          }, {
            'a_lshift_const': 0,
            'a_rshift_const': 0,
            'a_arshift_const': LogicValue.filled(40, LogicValue.zero),
            'a_lshift_b': 0,
            'a_rshift_b': 0,
            'a_arshift_b': LogicValue.filled(40, LogicValue.zero),
          }),
        ];
        await SimCompare.checkFunctionalVector(gtm, vectors);
        SimCompare.checkIverilogVector(gtm, vectors);
      });

      test('very small logic shifted by huge value on large bus', () async {
        final gtm = ShiftTestModule(Logic(width: 20), Logic(width: 200),
            constant: BigInt.one << 100);
        await gtm.build();
        final vectors = [
          Vector({
            'a': BigInt.one << 200 | BigInt.one << 100,
            'b': BigInt.one << 100
          }, {
            'a_lshift_const': 0,
            'a_rshift_const': 0,
            'a_arshift_const': LogicValue.filled(20, LogicValue.zero),
            'a_lshift_b': 0,
            'a_rshift_b': 0,
            'a_arshift_b': LogicValue.filled(20, LogicValue.zero),
          }),
        ];
        await SimCompare.checkFunctionalVector(gtm, vectors);
        SimCompare.checkIverilogVector(gtm, vectors);
      });

      // A nonzero value shows whether a constant amount that does not fit in
      // the width of the value shifted is applied in full.
      for (final (constant, shiftedLeft, shiftedRight) in [
        (39, BigInt.one << 39, BigInt.one),
        (40, BigInt.zero, BigInt.zero),
        (41, BigInt.zero, BigInt.zero),
        ((BigInt.one << 40) | BigInt.one, BigInt.zero, BigInt.zero),
        (BigInt.one << 100, BigInt.zero, BigInt.zero),
      ]) {
        test('all ones of 40 bits shifted by the constant $constant', () async {
          final gtm = ShiftTestModule(Logic(width: 40), Logic(width: 8),
              constant: constant);
          await gtm.build();
          final vectors = [
            Vector({
              'a': LogicValue.filled(40, LogicValue.one),
              'b': 0
            }, {
              'a_lshift_const': shiftedLeft,
              'a_rshift_const': shiftedRight,
              'a_arshift_const': LogicValue.filled(40, LogicValue.one),
            }),
          ];
          await SimCompare.checkFunctionalVector(gtm, vectors);
          SimCompare.checkIverilogVector(gtm, vectors);
        });
      }
    });

    test('And2Gate single bit', () async {
      final gtm = GateTestModule(Logic(), Logic());
      await gtm.build();
      final vectors = [
        Vector({'a': 0, 'b': 0}, {'a_and_b': 0}),
        Vector({'a': 0, 'b': 1}, {'a_and_b': 0}),
        Vector({'a': 1, 'b': 0}, {'a_and_b': 0}),
        Vector({'a': 1, 'b': 1}, {'a_and_b': 1}),
      ];
      await SimCompare.checkFunctionalVector(gtm, vectors);
      SimCompare.checkIverilogVector(gtm, vectors);
    });

    test('Or2Gate single bit', () async {
      final gtm = GateTestModule(Logic(), Logic());
      await gtm.build();
      final vectors = [
        Vector({'a': 0, 'b': 0}, {'a_or_b': 0}),
        Vector({'a': 0, 'b': 1}, {'a_or_b': 1}),
        Vector({'a': 1, 'b': 0}, {'a_or_b': 1}),
        Vector({'a': 1, 'b': 1}, {'a_or_b': 1}),
      ];
      await SimCompare.checkFunctionalVector(gtm, vectors);
      SimCompare.checkIverilogVector(gtm, vectors);
    });

    test('Xor2Gate single bit', () async {
      final gtm = GateTestModule(Logic(), Logic());
      await gtm.build();
      final vectors = [
        Vector({'a': 0, 'b': 0}, {'a_xor_b': 0}),
        Vector({'a': 0, 'b': 1}, {'a_xor_b': 1}),
        Vector({'a': 1, 'b': 0}, {'a_xor_b': 1}),
        Vector({'a': 1, 'b': 1}, {'a_xor_b': 0}),
      ];
      await SimCompare.checkFunctionalVector(gtm, vectors);
      SimCompare.checkIverilogVector(gtm, vectors);
    });

    test('Index Logic(8bit) by Logic test', () async {
      final gtm = IndexGateTestModule(Logic(width: 8), Logic(width: 8));
      await gtm.build();
      final vectors = [
        Vector({'original': 14, 'index': 0}, {'index_output': 0}),
        Vector({'original': 14, 'index': 2}, {'index_output': 1}),
        Vector({'original': 14, 'index': LogicValue.x},
            {'index_output': LogicValue.x}),
        Vector({'original': 14, 'index': 9}, {'index_output': LogicValue.x})
      ];
      await SimCompare.checkFunctionalVector(gtm, vectors);
      SimCompare.checkIverilogVector(gtm, vectors);
    });

    test('Index Logic(1bit) by Logic test', () async {
      final gtm = IndexGateTestModule(Logic(), Logic(width: 8));
      await gtm.build();
      final vectors = [
        Vector({'original': LogicValue.x, 'index': LogicValue.x},
            {'index_output': LogicValue.x}),
        Vector({'original': LogicValue.x, 'index': 0},
            {'index_output': LogicValue.x}),
        Vector({'original': LogicValue.one, 'index': 0},
            {'index_output': LogicValue.one}),
        Vector({'original': LogicValue.zero, 'index': 0},
            {'index_output': LogicValue.zero})
      ];
      await SimCompare.checkFunctionalVector(gtm, vectors);
      SimCompare.checkIverilogVector(gtm, vectors);
    });

    test('Index Logic by an Integer test', () {
      final testLogic = Logic(width: 8)..put(14);
      final testLogicOne = Logic()..put(LogicValue.one);
      final testLogicZero = Logic()..put(LogicValue.zero);
      final testLogicInvalid = Logic()..put(LogicValue.x);

      expect(testLogic[0].value.toInt(), 0);
      expect(testLogic[2].value.toInt(), 1);

      expect(testLogicOne[0].value.toInt(), 1);
      expect(testLogicZero[0].value.toInt(), 0);
      expect(testLogicInvalid[0].value, LogicValue.x);

      expect(testLogicOne[-1].value.toInt(), 1);
      expect(testLogicZero[-1].value.toInt(), 0);
      expect(testLogicInvalid[-1].value, LogicValue.x);

      expect(() => testLogic[10], throwsA(isA<IndexError>()));
      expect(() => testLogicOne[1], throwsA(isA<IndexError>()));
      expect(() => testLogicZero[1], throwsA(isA<IndexError>()));
      expect(() => testLogicInvalid[1], throwsA(isA<IndexError>()));
    });

    test('index Logic(1bit) by Logic index out of bounds test', () {
      final testLogicOne = Logic()..put(LogicValue.one);
      final testLogicZero = Logic()..put(LogicValue.zero);
      final invalidIndex = Logic(width: 8)..put(1);

      expect(testLogicOne[invalidIndex].value, equals(LogicValue.x));
      expect(testLogicZero[invalidIndex].value, equals(LogicValue.x));
    });

    test('slice 1 bit wide Logic test', () {
      final testLogic = Logic(width: 8)..put(14);
      final testLogicOne = Logic()..put(LogicValue.one);
      final testLogicZero = Logic()..put(LogicValue.zero);
      final testLogicInvalid = Logic()..put(LogicValue.x);

      expect(testLogicOne.slice(0, 0), equals(testLogicOne));
      expect(testLogicZero.slice(0, 0), equals(testLogicZero));
      expect(testLogicInvalid.slice(0, 0), equals(testLogicInvalid));

      expect(() => testLogic.slice(0, 10), throwsA(isA<IndexError>()));
      expect(() => testLogicOne.slice(0, 1), throwsA(isA<IndexError>()));
      expect(() => testLogicZero.slice(0, 1), throwsA(isA<IndexError>()));
      expect(() => testLogicInvalid.slice(0, 1), throwsA(isA<IndexError>()));
    });

    test('Index Logic by does not accept input other than int or Logic', () {
      final testLogic = Logic(width: 8)..put(14);
      expect(() => testLogic[10.05], throwsException);
    });
  });

  group('built gates compute on bits as unbuilt gates do on values', () {
    for (final width in [1, 7, 64, 65, 130, 200]) {
      test('width $width', () async {
        final builtInputs = [Logic(width: width), Logic(width: width), Logic()];
        final unbuiltInputs = [
          Logic(width: width),
          Logic(width: width),
          Logic()
        ];
        final built =
            _BitsKernels(builtInputs[0], builtInputs[1], builtInputs[2]);
        await built.build();
        final unbuilt =
            _BitsKernels(unbuiltInputs[0], unbuiltInputs[1], unbuiltInputs[2]);

        final random = Random(width);
        LogicValue next(int width) => switch (random.nextInt(4)) {
              0 => LogicValue.filled(
                  width,
                  [
                    LogicValue.zero,
                    LogicValue.one,
                    LogicValue.x
                  ][random.nextInt(3)]),
              1 => random.nextLogicValue(width: width),
              _ =>
                random.nextLogicValue(width: width, includeInvalidBits: true),
            };

        // every change of each output, as its listeners are told of it
        final builtChanges = <String, List<String>>{};
        final unbuiltChanges = <String, List<String>>{};
        for (final name in built.outputs.keys) {
          built.output(name).glitch.listen((change) =>
              (builtChanges[name] ??= [])
                  .add('${change.previousValue} to ${change.newValue}'));
          unbuilt.output(name).glitch.listen((change) =>
              (unbuiltChanges[name] ??= [])
                  .add('${change.previousValue} to ${change.newValue}'));
        }

        for (var i = 0; i < 400; i++) {
          final a = next(width);
          final b = random.nextBool() ? a : next(width);
          final values = [a, b, next(1)];
          for (var j = 0; j < values.length; j++) {
            builtInputs[j].put(values[j]);
            unbuiltInputs[j].put(values[j]);
          }

          for (final name in built.outputs.keys) {
            expect(built.output(name).value, unbuilt.output(name).value,
                reason: '$name of $values');
            expect(builtChanges[name], unbuiltChanges[name],
                reason: 'changes of $name for $values');
          }
          builtChanges.clear();
          unbuiltChanges.clear();
        }
      });
    }
  });

  test('a loop through a built wide mux is contention, as when unbuilt',
      () async {
    final builtInputs = [Logic(), Logic(width: 70)];
    final unbuiltInputs = [Logic(), Logic(width: 70)];
    final built = _WideLoop(builtInputs[0], builtInputs[1]);
    await built.build();
    final unbuilt = _WideLoop(unbuiltInputs[0], unbuiltInputs[1]);

    for (final (select, value) in [(0, 5), (1, 5), (0, 9), (1, 3), (0, 3)]) {
      for (final inputs in [builtInputs, unbuiltInputs]) {
        inputs[1].put(value);
        inputs[0].put(select);
      }
      expect(built.output('looped').value, unbuilt.output('looped').value,
          reason: 'select $select of $value');
    }
    expect(unbuilt.output('looped').value, LogicValue.filled(70, LogicValue.x));
  });
}

/// A signal of more than 64 bits which a mux drives with its own inverse.
class _WideLoop extends Module {
  _WideLoop(Logic s, Logic a) : super(name: 'wide_loop') {
    s = addInput('s', s);
    a = addInput('a', a, width: a.width);
    final looped = Logic(name: 'loop', width: a.width);
    looped <= mux(s, ~looped, a);
    addOutput('looped', width: a.width) <= looped;
  }
}

/// Gates, and a block, whose evaluation once built is on the bits of values.
class _BitsKernels extends Module {
  _BitsKernels(Logic a, Logic b, Logic s) : super(name: 'bits_kernels') {
    final width = a.width;
    a = addInput('a', a, width: width);
    b = addInput('b', b, width: width);
    s = addInput('s', s);

    addOutput('anded', width: width) <= a & b;
    addOutput('ored', width: width) <= a | b;
    addOutput('xored', width: width) <= a ^ b;
    addOutput('inverted', width: width) <= ~a;
    addOutput('equal') <= a.eq(b);
    addOutput('unequal') <= a.neq(b);
    addOutput('selected', width: width) <= mux(s, a, b);
    addOutput('summed', width: width) <= a + b;
    addOutput('top') <= a[width - 1];
    addOutput('upper', width: width - width ~/ 2) <= a.getRange(width ~/ 2);
    addOutput('reversed', width: width) <= a.reversed;
    final joined = addOutput('joined', width: 2 * width + 1)
      ..gets([a, s, b].concat());

    // parts of what may be more than a word, within words and across them
    addOutput('middle', width: width + 1) <=
        joined.getRange(width ~/ 2, width ~/ 2 + width + 1);
    final acrossFrom = max(0, width - 5);
    final acrossTo = min(2 * width + 1, width + 6);
    addOutput('across', width: acrossTo - acrossFrom) <=
        joined.getRange(acrossFrom, acrossTo);
    addOutput('rejoined', width: 3 * width + 1) <= [joined, a].concat();

    final chosen = addOutput('chosen', width: width);
    Combinational([
      If(s, then: [chosen < a], orElse: [chosen < b]),
    ]);
  }
}
