// Copyright (C) 2025-2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// logic_test.dart
// Unit tests for `Logic` functionality.
//
// 2025 July 24
// Author: Max Korbel <max.korbel@intel.com>

import 'package:rohd/rohd.dart';
import 'package:test/test.dart';

class _LogicToStringModule extends Module {
  Logic get result => output('result');

  _LogicToStringModule(Logic data) : super(name: 'logicToStringModule') {
    data = addInput('data', data, width: data.width);
    final result = addOutput('result', width: data.width);
    result <= data;
  }
}

void main() {
  tearDown(Simulator.reset);

  group('Logic.from', () {
    for (final isNet in [false, true]) {
      test('creates a connected plain Logic alias with isNet=$isNet', () async {
        final driver = Logic(width: 4)..inject(0xa);
        await Simulator.tick();
        final source = isNet ? (LogicNet(width: 4)..gets(driver)) : driver;
        final alias = Logic.from(source);

        expect(alias, isNot(same(source)));
        expect(alias.runtimeType, Logic);
        expect(alias.isNet, isFalse);
        expect(alias.width, source.width);
        expect(alias.srcConnection, same(source));
        expect(alias.value, LogicValue.ofInt(0xa, 4));

        for (final value in [
          LogicValue.ofInt(0x5, 4),
          LogicValue.ofString('10xz'),
        ]) {
          driver.inject(value);
          await Simulator.tick();
          expect(alias.value, value);
        }

        expect(() => alias.gets(Logic(width: 4)), throwsException);
        expect(() => alias < 0, throwsA(isA<UnassignableException>()));
      });
    }

    test('preserves constant values and immutability', () {
      final source = Const(LogicValue.ofString('10xz'));
      final alias = Logic.from(source);

      expect(alias.runtimeType, Logic);
      expect(alias.width, source.width);
      expect(alias.srcConnection, same(source));
      expect(alias.value, source.value);
      expect(() => alias.put(0), throwsA(isA<UnassignableException>()));
      expect(() => alias.inject(0), throwsA(isA<UnassignableException>()));
      expect(source.value, LogicValue.ofString('10xz'));
    });

    test('packs structures while preserving live connectivity', () async {
      final data = Logic(name: 'data', width: 4);
      final valid = Logic(name: 'valid');
      final source = LogicStructure([data, valid], name: 'payload');
      final alias = Logic.from(source);

      expect(alias.runtimeType, Logic);
      expect(alias.width, 5);
      expect(alias.srcConnection, same(source.packed));

      data.inject(0xa);
      valid.inject(1);
      await Simulator.tick();
      expect(alias.value, LogicValue.ofInt(0x1a, 5));

      data.inject(0x5);
      valid.inject(0);
      await Simulator.tick();
      expect(alias.value, LogicValue.ofInt(0x5, 5));
    });

    test('reuses the source name with mergeable naming by default', () {
      final source = Logic(name: 'source', naming: Naming.reserved);
      final alias = Logic.from(source);

      expect(alias.name, source.name);
      expect(alias.naming, Naming.mergeable);
      expect(source.naming, Naming.reserved);
    });

    test('honors explicit name and naming overrides', () {
      final source = Logic(name: 'source');
      final renamed = Logic.from(source, name: 'source_alias');
      final reserved =
          Logic.from(source, name: 'reserved_alias', naming: Naming.reserved);
      final unnamed = Logic.from(source, naming: Naming.unnamed);

      expect(renamed.name, 'source_alias');
      expect(renamed.naming, Naming.renameable);
      expect(reserved.name, 'reserved_alias');
      expect(reserved.naming, Naming.reserved);
      expect(unnamed.name, source.name);
      expect(unnamed.naming, Naming.unnamed);
    });
  });

  test('rejects invalid widths and multi-bit edge helpers', () {
    expect(() => Logic(width: -1), throwsA(isA<LogicConstructionException>()));

    final multiBit = Logic(width: 2);
    expect(() => multiBit.negedge, throwsException);
    expect(() => multiBit.posedge, throwsException);
    expect(() => multiBit.nextNegedge, throwsException);
    expect(() => multiBit.nextPosedge, throwsException);
  });

  test('packed simple logic returns itself', () {
    final logic = Logic();
    expect(logic.packed, logic);
  });

  test('toString includes current value and built hierarchy', () async {
    final standalone = Logic(name: 'standalone', width: 4)..put(0xa);
    expect(standalone.toString(), "Logic(4): standalone, value: 4'ha");

    final data = Logic(name: 'data', width: 4);
    final module = _LogicToStringModule(data);
    await module.build();
    data.inject(0x5);
    await Simulator.tick();

    expect(
      module.result.toString(),
      "Logic(4): result, value: 4'h5, "
      'hierarchy: logicToStringModule.result',
    );
  });

  test('isEmpty identifies zero-width signals and values', () {
    final empty = Logic(width: 0);
    final nonEmpty = Logic();
    final structure = LogicStructure([Logic(width: 0)], name: 'emptyStruct');

    expect(empty.isEmpty, isTrue);
    expect(nonEmpty.isEmpty, isFalse);
    expect(structure.isEmpty, isTrue);
    expect(LogicValue.empty.isEmpty, isTrue);
    expect(LogicValue.zero.isEmpty, isFalse);
    expect((~empty).isEmpty, isTrue);
    expect(empty.abs(), same(empty));
  });

  test('zero-width absolute value returns itself', () {
    final logic = Logic(width: 0);
    expect(logic.abs(), same(logic));
  });

  test('nextChanged reports the next simulator-tick value change', () async {
    final logic = Logic()..put(0);
    final nextChange = logic.nextChanged;

    Simulator.registerAction(10, () => logic.put(1));
    await Simulator.run();

    final event = await nextChange;
    expect(event.previousValue, LogicValue.zero);
    expect(event.newValue, LogicValue.one);
  });

  test('put truncates wider values to the signal width', () {
    final logic = Logic(width: 2)..put(LogicValue.ofString('101'));

    expect(logic.value, LogicValue.ofString('01'));
  });

  test('recursive glitch puts resolve as contention', () {
    final logic = Logic();

    logic.glitch.listen((_) => logic.put(0));
    logic.put(1);

    expect(logic.value, LogicValue.x);
  });

  test('rejects duplicate drivers and invalid conditional assignments', () {
    final driven = Logic()..gets(Logic());
    expect(() => driven <= Logic(), throwsException);

    expect(() => Const(0) < Logic(), throwsException);
  });

  test('rejects width mismatches and self-connections', () {
    expect(
      () => Logic(width: 2) <= Logic(width: 3),
      throwsA(isA<SignalWidthMismatchException>()),
    );

    final logic = Logic();
    expect(() => logic <= logic, throwsA(isA<SelfConnectingLogicException>()));
  });

  test('net constant shifts expand to net-friendly logic', () {
    final net = LogicNet(width: 4);
    final constShift = Const(1, width: 2);

    expect(net >> constShift, isA<Logic>());
    expect(net << constShift, isA<Logic>());
    expect(net >>> constShift, isA<Logic>());
  });

  test('conditional arithmetic shorthands create conditionals', () {
    final logic = Logic(width: 4);
    final shifted = Logic(width: 4);

    expect(logic.incr(), isA<Conditional>());
    expect(logic.incr(s: (_) => shifted), isA<Conditional>());
    expect(logic.decr(), isA<Conditional>());
    expect(logic.decr(s: (_) => shifted), isA<Conditional>());
    expect(logic.mulAssign(2), isA<Conditional>());
    expect(logic.mulAssign(2, s: (_) => shifted), isA<Conditional>());
    expect(logic.divAssign(2), isA<Conditional>());
    expect(logic.divAssign(2, s: (_) => shifted), isA<Conditional>());
  });

  test('rejects invalid indexes and invalid extension widths', () {
    expect(Logic(width: 4)[Logic(width: 2)], isA<Logic>());
    expect(() => Logic(width: 4)[Object()], throwsException);
    expect(() => Logic(width: 4).zeroExtend(3), throwsException);
    expect(() => Logic(width: 4).signExtend(3), throwsException);
  });

  test('sign extension and net replication preserve expected widths', () {
    expect(Logic().signExtend(4).width, 4);
    expect(Logic(width: 4).signExtend(4).width, 4);
    expect(LogicNet(width: 2).replicate(3).width, 6);
  });

  test('withSet rejects negative start index', () {
    expect(
      () => Logic(width: 4).withSet(-1, Logic()),
      throwsA(isA<RangeError>()),
    );
  });

  test('getRange on filled constants returns a constant', () {
    for (final fillValue in [
      LogicValue.zero,
      LogicValue.one,
      LogicValue.x,
      LogicValue.z,
    ]) {
      final range = Const(LogicValue.filled(8, fillValue)).getRange(2, 5);

      expect(range, isA<Const>());
      expect(range.value, LogicValue.filled(3, fillValue));
      expect(range.parentModule, isNull);
    }
  });

  test('getRange on mixed constants still uses BusSubset', () {
    final range = Const(LogicValue.ofString('10101010')).getRange(2, 5);

    expect(range, isNot(isA<Const>()));
    expect(range.parentModule, isA<BusSubset>());
  });

  test('PutException includes signal context and failure reason', () {
    final exception = PutException('data', 'width mismatch');

    expect(
      exception.toString(),
      'Failed to put value on signal (data): width mismatch',
    );
  });
}
