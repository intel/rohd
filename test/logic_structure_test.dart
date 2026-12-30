// Copyright (C) 2023-2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// logic_structure_test.dart
// Tests for LogicStructure
//
// 2023 May 5
// Author: Max Korbel <max.korbel@intel.com>

import 'dart:async';

import 'package:rohd/rohd.dart';
import 'package:rohd/src/utilities/simcompare.dart';
import 'package:test/test.dart';

/// This is the struct used in the logic structures documentation.
class ReadyValidStruct extends LogicStructure {
  final Logic ready;
  final Logic valid;

  factory ReadyValidStruct({String name = 'readyValid'}) => ReadyValidStruct._(
        Logic(name: 'ready'),
        Logic(name: 'valid'),
        name: name,
      );

  ReadyValidStruct._(this.ready, this.valid, {required String name})
      : super([ready, valid], name: name);

  @override
  ReadyValidStruct clone({String? name}) =>
      ReadyValidStruct(name: name ?? this.name);
}

class MyStruct extends LogicStructure {
  final Logic ready;
  final Logic valid;

  factory MyStruct({String name = 'myStruct'}) => MyStruct._(
        Logic(name: 'ready'),
        Logic(name: 'valid'),
        name: name,
      );

  MyStruct._(this.ready, this.valid, {required super.name})
      : super([ready, valid]);

  @override
  MyStruct clone({String? name}) => MyStruct(name: name ?? this.name);
}

class MyFancyStruct extends LogicStructure {
  final LogicArray arr;
  final Logic bus;
  final LogicStructure subStruct;

  factory MyFancyStruct({int busWidth = 12, String name = 'myFancyStruct'}) =>
      MyFancyStruct._(
        LogicArray([3, 3], 8, name: 'arr'),
        Logic(name: 'bus', width: busWidth),
        MyStruct(),
        name: name,
      );

  MyFancyStruct._(this.arr, this.bus, this.subStruct,
      {super.name = 'myFancyStruct'})
      : super([arr, bus, subStruct]);

  @override
  MyFancyStruct clone({String? name}) =>
      MyFancyStruct(busWidth: bus.width, name: name ?? this.name);
}

class StructPortModule extends Module {
  StructPortModule(MyStruct struct) {
    final ready = addInput('ready', struct.ready);
    final valid = addOutput('valid');
    struct.valid <= valid;

    valid <= ready;
  }
}

class ModStructPassthrough extends Module {
  MyStruct get sOut => MyStruct()..gets(output('sOut'));

  ModStructPassthrough(MyStruct struct) {
    struct = MyStruct()..gets(addInput('sIn', struct, width: struct.width));
    addOutput('sOut', width: struct.width) <= struct;
  }
}

class FancyStructInverter extends Module {
  MyFancyStruct get sOut => MyFancyStruct()..gets(output('sOut'));

  FancyStructInverter(MyFancyStruct struct) {
    struct = MyFancyStruct()
      ..gets(addInput('sIn', struct, width: struct.width));
    addOutput('sOut', width: struct.width) <= ~struct;
  }
}

class StructModuleWithInstrumentation extends Module {
  StructModuleWithInstrumentation(Logic a) {
    a = addInput('a', a, width: 2);

    MyStruct()
      ..gets(a)
      ..value
      ..previousValue
      ..width
      ..srcConnection
      ..dstConnections
      ..parentModule
      ..parentStructure
      ..naming
      ..arrayIndex
      ..isArrayMember
      ..leafElements
      ..isInput
      ..isOutput
      ..changed
      ..glitch
      ..value.isValid
      ..value.isFloating
      ..value.toBigInt()
      ..value.toInt();

    unawaited(MyStruct().nextChanged);
  }
}

void main() {
  tearDown(() async {
    await Simulator.reset();
  });

  test('example ready valid struct', () {
    expect(
        ReadyValidStruct(name: 'hello').clone(name: 'goodbye').name, 'goodbye');
  });

  test('late previousValue', () async {
    final s = MyStruct();
    final clk = SimpleClockGenerator(10).clk;
    Simulator.setMaxSimTime(200);

    var i = 0;
    clk.posedge.listen((_) => s.inject(i++));

    unawaited(Simulator.run());

    await clk.nextPosedge;
    await clk.nextPosedge;
    await clk.nextPosedge;

    expect(s.previousValue, isNotNull);
    expect(s.previousValue!.toInt(), 1);

    s.packed;
    await clk.nextPosedge;
    await clk.nextPosedge;
    expect(s.packed.previousValue, s.previousValue);
    await clk.nextPosedge;
    expect(s.packed.previousValue, s.previousValue);

    await Simulator.endSimulation();
  });

  test('instrumentation on struct does not make hardware', () async {
    final mod = StructModuleWithInstrumentation(Const(0, width: 2));
    await mod.build();

    final sv = mod.dumpSystemVerilog();

    expect(sv.contains('concat'), isFalse,
        reason: 'Should not pack from instrumentation!');
  });

  group('LogicStructure construction', () {
    test('simple construction', () {
      final s = LogicStructure([
        Logic(),
        Logic(),
      ], name: 'structure');

      expect(s.name, 'structure');
    });

    test('hasConsts detects constants at any depth', () {
      final withoutConsts = LogicStructure([Logic()]);
      final withDirectConst = LogicStructure([Logic(), Const(0)]);
      final withNestedConst = LogicStructure([
        Logic(),
        LogicStructure([Logic(), Const(1)]),
      ]);

      expect(withoutConsts.hasConsts, isFalse);
      expect(withDirectConst.hasConsts, isTrue);
      expect(withNestedConst.hasConsts, isTrue);
    });

    test('sub logic in two structures throws exception', () {
      final s = LogicStructure([
        Logic(),
      ], name: 'structure');

      expect(() => LogicStructure([s.elements.first]),
          throwsA(isA<LogicConstructionException>()));
    });

    test('sub structure in two structures throws exception', () {
      final subS = LogicStructure([Logic()]);

      LogicStructure([
        subS,
      ], name: 'structure');

      expect(() => LogicStructure([subS]),
          throwsA(isA<LogicConstructionException>()));
    });

    test('structure clone', () {
      final orig = MyFancyStruct();
      final copy = orig.clone();

      expect(copy.name, orig.name);

      expect(copy.width, orig.width);
      expect(copy.elements[0], isA<LogicArray>());
      expect(copy.elements[0].name, orig.elements[0].name);
      expect(copy.elements[0].naming, Naming.renameable);

      expect(copy.elements[1], isA<Logic>());
      expect(copy.elements[1].name, orig.elements[1].name);
      expect(copy.elements[1].naming, Naming.renameable);

      expect(copy.elements[2], isA<MyStruct>());
      expect(copy.elements[2].name, orig.elements[2].name);
      expect(copy.elements[2].naming, orig.elements[2].naming);
      expect(
          copy.elements[2].elements[0].name, orig.elements[2].elements[0].name);

      expect(orig.clone(name: 'newName').name, 'newName');
    });

    test('whole structure conditional assignment groups leaf assignments', () {
      final receiver = MyStruct(name: 'receiver');
      final driver = MyStruct(name: 'driver');

      final assignment = receiver < driver;

      expect(assignment, isA<ConditionalGroup>());
      final group = assignment as ConditionalGroup;
      expect(group.conditionals, hasLength(receiver.leafElements.length));
    });

    test('tricky withSet', () {
      // first field has width of 72 so this is the starting point
      // second field has a width of 12
      // try a withSet of a subset of the second field
      MyFancyStruct().withSet(72, Logic(width: 4));
    });

    test('withSet range can be contained within a wide field', () {
      final structure = LogicStructure([
        Logic(name: 'wide', width: 8),
      ])
        ..put(LogicValue.ofString('10100101'));
      final update = Const(1);

      final updated = structure.withSet(3, update);

      expect(
        updated.value,
        structure.value.withSet(3, update.value),
      );
    });

    test('getRange and withSet preserve packed field ordering', () {
      final structure = LogicStructure([
        Logic(width: 2),
        Logic(width: 3),
      ]);
      final initialValue = LogicValue.ofString('10110');
      structure.put(initialValue);

      expect(structure.getRange(1, 4).value, initialValue.getRange(1, 4));

      final updated = structure.withSet(1, Const(0, width: 3));
      expect(updated.value, LogicValue.ofString('10000'));
      expect(structure.value, initialValue);
    });

    test('rejects mismatched packed assignment widths', () {
      final structure = MyStruct();

      expect(() => structure <= Const(0, width: structure.width + 1),
          throwsA(isA<SignalWidthMismatchException>()));
      expect(() => structure < Const(0, width: structure.width + 1),
          throwsA(isA<SignalWidthMismatchException>()));
    });

    test('withSet rejects out-of-range updates', () {
      final structure = MyStruct();

      expect(() => structure.withSet(-1, Const(0)), throwsRangeError);
      expect(
          () => structure.withSet(structure.width, Const(0)), throwsRangeError);
    });

    test('assignSubset rejects too many elements', () {
      final structure = MyStruct();

      expect(
          () => structure.assignSubset([
                Logic(),
                Logic(),
                Logic(),
              ]),
          throwsA(isA<SignalWidthMismatchException>()));
    });

    test('makeUnassignable applies to every element', () {
      final structure = MyStruct()..makeUnassignable(reason: 'test reason');

      expect(() => structure.ready <= Logic(),
          throwsA(isA<UnassignableException>()));
      expect(() => structure.valid <= Logic(),
          throwsA(isA<UnassignableException>()));
    });

    test('net properties inspect nested elements', () {
      final allNets = LogicStructure([
        LogicNet(name: 'netA'),
        LogicNet(name: 'netB'),
      ]);
      final mixed = LogicStructure([
        Logic(name: 'plain'),
        LogicStructure([LogicNet(name: 'nestedNet')]),
      ]);

      expect(allNets.isNet, isTrue);
      expect(allNets.hasNets, isTrue);
      expect(mixed.isNet, isFalse);
      expect(mixed.hasNets, isTrue);
    });

    test('source connection delegates aggregate element sources', () {
      final driver = Logic(width: 2)..put(3);
      final structure = MyStruct()..gets(driver);

      expect(structure.srcConnection, isNull);
      expect(structure.srcConnections.length, structure.elements.length);
      expect(structure.srcConnections, everyElement(isA<Logic>()));
    });

    test('single-bit structure delegates bit and edge streams', () async {
      final structure = LogicStructure([Logic()]);
      final clk = SimpleClockGenerator(10).clk;
      Simulator.setMaxSimTime(40);

      final posedges = <LogicValueChanged>[];
      final negedges = <LogicValueChanged>[];
      structure.posedge.listen(posedges.add);
      structure.negedge.listen(negedges.add);

      var value = 0;
      clk.posedge.listen((_) => structure.inject(value++ % 2));

      unawaited(Simulator.run());
      await structure.nextPosedge;
      expect(structure.value, LogicValue.one);
      await structure.nextNegedge;
      expect(structure.value, LogicValue.zero);
      expect(posedges, isNotEmpty);
      expect(negedges, isNotEmpty);

      await Simulator.endSimulation();
    });

    test('public helpers delegate through packed and elements', () async {
      final structure = MyStruct()..put(2);
      final renamed = structure.named('renamedStruct');

      expect(renamed.name, 'renamedStruct');
      expect(renamed.value, structure.value);
      expect(structure[1].value.toBool(), isTrue);
      expect(structure.slice(1, 0).value, structure.value);
      expect(structure.slice(0, 1).value, structure.value.reversed);

      final replacement = MyStruct()..assignSubset([Const(1), Const(0)]);
      expect(replacement.value, LogicValue.ofString('01'));

      expect(structure.incr(), isA<Conditional>());
      expect(structure.decr(), isA<Conditional>());
      expect(structure.divAssign(1), isA<Conditional>());
      expect(structure.mulAssign(1), isA<Conditional>());
      expect(structure.incr(s: (logic) => logic), isA<Conditional>());
      expect(structure.decr(s: (logic) => logic), isA<Conditional>());
      expect(structure.divAssign(1, s: (logic) => logic), isA<Conditional>());
      expect(structure.mulAssign(1, s: (logic) => logic), isA<Conditional>());

      final changed = structure.nextChanged;
      final glitched = Completer<LogicValueChanged>();
      structure.glitch.listen((args) {
        if (!glitched.isCompleted) {
          glitched.complete(args);
        }
      });
      Simulator.registerAction(10, () => structure.put(1));
      await Simulator.run();
      expect(await changed, isA<LogicValueChanged>());
      expect(await glitched.future, isA<LogicValueChanged>());
    });

    test('packed delegate operations produce expected values', () {
      final structure = MyStruct()..put(2);
      final choices = <Logic>[Const(7, width: 4), Const(9, width: 4)];

      expect((structure & Const(3, width: 2)).value.toInt(), 2);
      expect((structure | Const(1, width: 2)).value.toInt(), 3);
      expect((structure ^ Const(3, width: 2)).value.toInt(), 1);
      expect((structure * 2).value.toInt(), 0);
      expect((structure + 1).value.toInt(), 3);
      expect((structure - 1).value.toInt(), 1);
      expect((structure / 2).value.toInt(), 1);
      expect((structure % 2).value.toInt(), 0);
      expect(structure.pow(2).value.toInt(), 0);
      expect((structure << 1).value.toInt(), 0);
      expect((structure >> 1).value.toInt(), 3);
      expect((structure >>> 1).value.toInt(), 1);
      expect((structure > 1).value.toBool(), isTrue);
      expect((structure >= 2).value.toBool(), isTrue);
      expect(structure.gt(1).value.toBool(), isTrue);
      expect(structure.gte(2).value.toBool(), isTrue);
      expect(structure.lt(3).value.toBool(), isTrue);
      expect(structure.lte(2).value.toBool(), isTrue);
      expect(structure.eq(2).value.toBool(), isTrue);
      expect(structure.neq(1).value.toBool(), isTrue);
      expect(structure.and().value.toBool(), isFalse);
      expect(structure.or().value.toBool(), isTrue);
      expect(structure.xor().value.toBool(), isTrue);
      expect(structure.isIn([1, 2]).value.toBool(), isTrue);
      expect(structure.replicate(2).value.toInt(), 10);
      expect(structure.reversed.value.toInt(), 1);
      expect(structure.abs().value.toInt(), 2);
      expect(structure.signExtend(4).value.toInt(), 0xe);
      expect(structure.zeroExtend(4).value.toInt(), 2);
      structure.put(1);
      expect(structure.selectFrom(choices).value.toInt(), 9);
    });
  });

  group('LogicStructures with modules', () {
    test('simple struct bi-directional', () async {
      final struct = MyStruct();
      final mod = StructPortModule(struct);
      await mod.build();

      final vectors = [
        Vector({'ready': 0}, {'valid': 0}),
        Vector({'ready': 1}, {'valid': 1}),
      ];

      await SimCompare.checkFunctionalVector(mod, vectors);
      SimCompare.checkIverilogVector(mod, vectors);
    });

    test('simple passthrough struct', () async {
      final struct = MyStruct();
      final mod = ModStructPassthrough(struct);
      await mod.build();

      final vectors = [
        Vector({'sIn': 0}, {'sOut': 0}),
        Vector({'sIn': LogicValue.ofString('10')},
            {'sOut': LogicValue.ofString('10')}),
      ];

      await SimCompare.checkFunctionalVector(mod, vectors);
      SimCompare.checkIverilogVector(mod, vectors);
    });

    test('fancy struct inverter', () async {
      final struct = MyFancyStruct();
      final mod = FancyStructInverter(struct);
      await mod.build();

      struct.arr.elements[2].elements[1].put(0x55);
      expect(mod.sOut.arr.elements[2].elements[1].value.toInt(), 0xaa);

      struct.bus.put(0x0f0);
      expect(mod.sOut.bus.value.toInt(), 0xf0f);

      final vectors = [
        Vector({'sIn': 0},
            {'sOut': LogicValue.filled(struct.width, LogicValue.one)}),
        Vector({'sIn': LogicValue.ofString('10' * (struct.width ~/ 2))},
            {'sOut': LogicValue.ofString('01' * (struct.width ~/ 2))}),
      ];

      await SimCompare.checkFunctionalVector(mod, vectors);
      SimCompare.checkIverilogVector(mod, vectors);
    });
  });

  test('logicstructure value and previous value', () async {
    final s = MyStruct();

    final val1 = LogicValue.ofInt(1, 2);
    final val2 = LogicValue.ofInt(2, 2);

    s.put(val1);

    expect(s.value, val1);
    expect(s.previousValue, isNull);

    var checkRan = false;

    Simulator.registerAction(10, () {
      s.put(val2);
      expect(s.value, val2);
      expect(s.previousValue, val1);
      checkRan = true;
    });

    await Simulator.run();

    expect(checkRan, isTrue);
  });
}
