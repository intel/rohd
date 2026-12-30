// Copyright (C) 2023-2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// module_test.dart
// Unit tests for Module APIs
//
// 2023 September 11
// Author: Max Korbel <max.korbel@intel.com>

import 'dart:async';

import 'package:collection/collection.dart';
import 'package:rohd/rohd.dart';
import 'package:rohd/src/utilities/sv_cleaner.dart';
import 'package:test/test.dart';

class ModuleWithMaybePorts extends Module {
  Logic? get i => tryInput('i');
  Logic? get o => tryOutput('o');
  Logic? get io => tryInOut('io');
  ModuleWithMaybePorts(
      {bool addIn = false, bool addOut = false, bool addIo = false}) {
    if (addIn) {
      addInput('i', Logic());
    }
    if (addOut) {
      addOutput('o');
    }
    if (addIo) {
      addInOut('io', LogicNet());
    }
  }
}

class FlexibleModule extends Module {
  FlexibleModule({super.name});
}

class WidthCheckedInputModule extends Module {
  WidthCheckedInputModule(Logic source) {
    addInput('data', source, width: 8);
  }
}

class TypedPortModule extends Module {
  TypedPortModule({required String mode}) {
    switch (mode) {
      case 'netInput':
        addTypedInput('data', LogicNet(name: 'netData'));
      case 'logicInOut':
        addTypedInOut('data', Logic(name: 'logicData'));
      case 'netOutput':
        addTypedOutput('data', ({name = 'data'}) => LogicNet(name: name));
      case 'badOutputName':
        addTypedOutput<Logic>(
          'data',
          ({name = 'data'}) => Logic(name: 'wrongData'),
        );
      case 'constInputBadType':
        addTypedInput<Const>('data', Const(1));
      case 'constOutputAsLogic':
        addTypedOutput<Logic>(
          'data',
          ({name = 'data'}) => Const(1, width: 2),
        );
      case 'structureInput':
        addTypedInput('data', NamedLogicStructure());
      case 'badStructureInputName':
        addTypedInput('data', SimpleLogicStructure());
      case 'constStructureInput':
        addTypedInput('data', ConstLogicStructure());
      case 'structureOutput':
        addTypedOutput(
          'data',
          ({name = 'data'}) => NamedLogicStructure(name: name),
        );
      case 'structureInOut':
        addTypedInOut('data', NetLogicStructure());
      case 'badStructureInOutName':
        addTypedInOut('data', BadNetLogicStructure());
      default:
        throw UnimplementedError(mode);
    }
  }
}

class SelfContainingHier extends Module {
  SelfContainingHier() : super(name: 'self_containing_hier') {
    final aDriver = Logic();
    final a = addInput('a', aDriver);

    final mid = FlexibleModule(name: 'mid');
    final aMid = mid.addInput('a', a);

    final sub = FlexibleModule(name: 'sub');
    final aSub = sub.addInput('a', aMid);

    aDriver <= aSub.and();
  }
}

class MultipleLocation extends Module {
  MultipleLocation() {
    final a = addInput('a', Logic());
    final b = addInput('b', Logic());

    final sub1 = FlexibleModule(name: 'sub1');
    final subA = sub1.addInput('a', a);
    final sub2 = FlexibleModule(name: 'sub2');
    final subB = sub2.addInput('b', b);

    subA & subB;
  }
}

class DuplicateHierarchyModule extends Module {
  final Module child = FlexibleModule(name: 'shared_child');

  @override
  Iterable<Module> get subModules => [child, child];
}

class StrangeParentModule extends Module {
  int _parentReads = 0;

  Logic get y => output('y');

  @override
  Module? get parent => _parentReads++ == 0 ? null : FlexibleModule();

  StrangeParentModule(Logic a) : super(name: 'strange_parent') {
    a = addInput('a', a);
    addOutput('y') <= a;
  }
}

class StrangeParentTopModule extends Module {
  StrangeParentTopModule() : super(name: 'strange_parent_top') {
    final a = addInput('a', Logic());

    addOutput('y') <= StrangeParentModule(a).y;
  }
}

class ArrayConcatMod extends Module {
  ArrayConcatMod() {
    final a = addInput('a', Logic());
    final en = addInput('en', Logic());
    final b = addOutput('b');

    final aBar = Logic(name: 'a_bar');
    final orOut = Logic(name: 'or_out');

    final t0 = Logic(name: 't0');
    final t2 = Logic(name: 't2');
    final t3 = Logic(name: 't3');
    final aConcat = LogicArray([4], 1, name: 'a_concat');

    aConcat.elements[3] <= t3;
    aConcat.elements[2] <= t2;
    aConcat.elements[1] <= a;
    aConcat.elements[0] <= t0;

    aBar <= ~aConcat.elements[1];

    orOut <= aBar | en;

    b <= aConcat.elements[1] & orOut;
  }
}

class UnconnectedArraySig extends Module {
  UnconnectedArraySig(Logic a) : super(name: 'unconnected_array_sig') {
    a = addInput('a', a);

    final aArr = LogicArray([2], 1, name: 'a_arr');
    aArr.elements[0] <= a;
    aArr.elements[1] <= Logic(name: 'unconnected');

    SubModWithArray(aArr);
  }
}

class SubModWithArray extends Module {
  SubModWithArray(LogicArray aArr) : super(name: 'sub_mod_with_array') {
    aArr = addInputArray('a_arr', aArr, dimensions: aArr.dimensions);
  }
}

class SimpleLogicStructure extends LogicStructure {
  SimpleLogicStructure(
      {Logic? a, Logic? b, super.name = 'simple_logic_structure'})
      : super([a ?? Logic(), b ?? Logic()]);

  @override
  SimpleLogicStructure clone({String? name}) => SimpleLogicStructure();
}

class NamedLogicStructure extends LogicStructure {
  NamedLogicStructure({super.name = 'named_logic_structure'})
      : super([Logic(name: 'a'), Logic(name: 'b')]);

  @override
  NamedLogicStructure clone({String? name}) =>
      NamedLogicStructure(name: name ?? this.name);
}

class ConstLogicStructure extends LogicStructure {
  ConstLogicStructure({super.name = 'const_logic_structure'})
      : super([Const(1)]);

  @override
  ConstLogicStructure clone({String? name}) =>
      ConstLogicStructure(name: name ?? this.name);
}

class NetLogicStructure extends LogicStructure {
  NetLogicStructure({super.name = 'net_logic_structure'})
      : super([LogicNet(name: 'a'), LogicNet(name: 'b')]);

  @override
  NetLogicStructure clone({String? name}) =>
      NetLogicStructure(name: name ?? this.name);
}

class BadNetLogicStructure extends LogicStructure {
  BadNetLogicStructure({super.name = 'bad_net_logic_structure'})
      : super([LogicNet(name: 'a'), LogicNet(name: 'b')]);

  @override
  BadNetLogicStructure clone({String? name}) => BadNetLogicStructure();
}

class StructWithOutputAsElementMod extends Module {
  Logic get o => SimpleLogicStructure()..gets(output('o'));
  StructWithOutputAsElementMod(Logic a, Logic b,
      {bool disconnectOutputs = false})
      : super(name: 'structwportaselem_outp') {
    a = addInput('a', a);
    b = addInput('b', b);

    final s = SimpleLogicStructure(
      a: mux<Logic>(a, Const(0), Const(1)),
      b: Const(1),
    );

    final o_ = addOutput('o', width: s.width);

    if (!disconnectOutputs) {
      o_ <= s;
    }
  }
}

class TopStructOutputWrap extends Module {
  TopStructOutputWrap(Logic a, Logic b, {bool disconnectOutputs = false})
      : super(name: 'top_struct_wrap_outp') {
    a = addInput('a', a);
    b = addInput('b', b);

    addOutput('o', width: 2) <=
        StructWithOutputAsElementMod(a, b, disconnectOutputs: disconnectOutputs)
            .o;
  }
}

class StructWithInputAsElementMod extends Module {
  Logic get o => SimpleLogicStructure()..gets(output('o'));
  StructWithInputAsElementMod(Logic a, Logic b,
      {bool disconnectOutputs = false})
      : super(name: 'structwportaselem_inp') {
    a = addInput('a', a);
    b = addInput('b', b);

    final s = SimpleLogicStructure(
      a: a,
      b: Const(1),
    );

    final o_ = addOutput('o', width: s.width);

    if (!disconnectOutputs) {
      o_ <= s;
    } else {
      Logic(name: 'bogus').gets(s.and());
    }
  }
}

class TopStructInputWrap extends Module {
  TopStructInputWrap(Logic a, Logic b, {bool disconnectOutputs = false})
      : super(name: 'top_struct_wrap_inp') {
    a = addInput('a', a);
    b = addInput('b', b);

    addOutput('o', width: 2) <=
        StructWithInputAsElementMod(a, b, disconnectOutputs: disconnectOutputs)
            .o;
  }
}

class StructWithInoutAsElementMod extends Module {
  Logic get o => SimpleLogicStructure()..gets(output('o'));
  StructWithInoutAsElementMod(LogicNet a, LogicNet b, LogicNet o)
      : super(name: 'structwportaselem_inout') {
    a = addInOut('a', a);
    b = addInOut('b', b);

    final s = SimpleLogicStructure(
      a: a,
      b: LogicNet(name: 'floaty_mc_float_face'), // floating net
    );

    addInOut('o', o, width: s.width) <= s;
  }
}

class TopStructInoutWrap extends Module {
  TopStructInoutWrap(LogicNet a, LogicNet b, LogicNet o)
      : super(name: 'top_struct_wrap_inout') {
    a = addInOut('a', a);
    b = addInOut('b', b);

    o = addInOut('o', o, width: 2);

    StructWithInoutAsElementMod(a, b, o);
  }
}

class MissingInputRegistrationModule extends Module {
  Logic get b => output('b');
  MissingInputRegistrationModule(Logic a) : super(name: 'missing_input_mod') {
    addOutput('b');

    b <= ~a;
  }
}

class MissingInputRegistrationTopModule extends Module {
  MissingInputRegistrationTopModule(Logic a) : super(name: 'top') {
    a = addInput('a', a);
    final b = MissingInputRegistrationModule(a).b;
    addOutput('b') <= b;
  }
}

class LateDrivenModule extends Module {
  Logic get b => output('b');

  /// A signal within this module which nothing drives.
  final Logic undriven = Logic(name: 'undriven');

  LateDrivenModule(Logic a) : super(name: 'late_driven') {
    a = addInput('a', a);
    addOutput('b') <= a & undriven;
  }
}

/// A flop of its input.
class LateFlopModule extends Module {
  Logic get q => output('q');

  LateFlopModule(Logic clk, Logic a) : super(name: 'late_flop') {
    clk = addInput('clk', clk);
    a = addInput('a', a);
    addOutput('q') <= flop(clk, a);
  }
}

void main() {
  group('output convenience methods', () {
    test('dumpSystemVerilog generates in-memory output', () async {
      final mod = FlexibleModule();
      await mod.build();

      final output = mod.dumpSystemVerilog();

      expect(output, isA<String>());
      expect(output, isNotEmpty);
      expect(SystemVerilogService.current, isNull);
    });
  });

  group('try ports', () {
    test('tryInput, exists', () {
      final mod = ModuleWithMaybePorts(addIn: true);
      expect(mod.i, isNotNull);
    });

    test('tryInput, doesnt exist', () {
      final mod = ModuleWithMaybePorts();
      expect(mod.i, null);
    });

    test('tryOutput, exists', () {
      final mod = ModuleWithMaybePorts(addOut: true);
      expect(mod.o, isNotNull);
    });

    test('tryOutput, doesnt exist', () {
      final mod = ModuleWithMaybePorts();
      expect(mod.o, null);
    });

    test('tryInOut, exists', () {
      final mod = ModuleWithMaybePorts(addIo: true);
      expect(mod.io, isNotNull);
    });

    test('tryInOut, doesnt exist', () {
      final mod = ModuleWithMaybePorts();
      expect(mod.io, null);
    });

    test('direct missing port access throws descriptive exceptions', () {
      final mod = ModuleWithMaybePorts();

      expect(() => mod.input('missing'),
          throwsA(isA<PortDoesNotExistException>()));
      expect(() => mod.output('missing'),
          throwsA(isA<PortDoesNotExistException>()));
      expect(() => mod.inOut('missing'),
          throwsA(isA<PortDoesNotExistException>()));
      expect(() => mod.inputSource('missing'),
          throwsA(isA<PortDoesNotExistException>()));
      expect(() => mod.inOutSource('missing'),
          throwsA(isA<PortDoesNotExistException>()));
    });
  });

  group('port sources', () {
    test('unbuilt module access reports missing build context', () {
      final mod = FlexibleModule(name: 'unbuilt');

      expect(
        () => mod.uniqueInstanceName,
        throwsA(
          isA<ModuleNotBuiltException>().having(
            (exception) => exception.message,
            'message',
            contains('Module must be built to access uniquified name.'),
          ),
        ),
      );
      expect(
        mod.hierarchy,
        throwsA(
          isA<ModuleNotBuiltException>().having(
            (exception) => exception.message,
            'message',
            contains('Module must be built before accessing hierarchy.'),
          ),
        ),
      );
    });

    test('generateSynth rejects unbuilt modules', () {
      final mod = FlexibleModule(name: 'unbuilt');

      expect(
        mod.dumpSystemVerilog,
        throwsA(
          isA<ModuleNotBuiltException>().having(
            (exception) => exception.message,
            'message',
            contains('has not yet built! Must call build() first.'),
          ),
        ),
      );
    });

    test('module build cannot run twice', () async {
      final mod = FlexibleModule(name: 'built_once');

      await mod.build();

      expect(mod.build, throwsA(isA<Exception>()));
    });

    test('input registration rejects a source with the wrong declared width',
        () {
      expect(
        () => WidthCheckedInputModule(Logic(name: 'narrow', width: 4)),
        throwsA(
          isA<PortWidthMismatchException>().having(
            (exception) => exception.message,
            'message',
            'Port narrow has the wrong width. Expected 8 but found 4. ',
          ),
        ),
      );
    });

    test('typed input rejects nets', () {
      expect(
        () => TypedPortModule(mode: 'netInput'),
        throwsA(
          isA<PortTypeException>().having(
            (exception) => exception.message,
            'message',
            contains('Typed inputs cannot have nets in them.'),
          ),
        ),
      );
    });

    test('typed inout rejects non-nets', () {
      expect(
        () => TypedPortModule(mode: 'logicInOut'),
        throwsA(
          isA<PortTypeException>().having(
            (exception) => exception.message,
            'message',
            contains('Typed inOuts must be nets.'),
          ),
        ),
      );
    });

    test('typed output rejects nets', () {
      expect(
        () => TypedPortModule(mode: 'netOutput'),
        throwsA(
          isA<PortTypeException>().having(
            (exception) => exception.message,
            'message',
            contains('Typed outputs cannot have nets in them.'),
          ),
        ),
      );
    });

    test('typed output rejects generators that ignore the port name', () {
      expect(
        () => TypedPortModule(mode: 'badOutputName'),
        throwsA(
          isA<PortTypeException>().having(
            (exception) => exception.message,
            'message',
            allOf(
              contains('Port data has an incompatible type.'),
              contains('failed to update the signal name'),
            ),
          ),
        ),
      );
    });

    test('typed input rejects Const when Const is the requested type', () {
      expect(
        () => TypedPortModule(mode: 'constInputBadType'),
        throwsA(
          isA<PortTypeException>().having(
            (exception) => exception.message,
            'message',
            contains('Cannot use `Const`'),
          ),
        ),
      );
    });

    test('typed output converts Consts through Logic', () {
      final mod = TypedPortModule(mode: 'constOutputAsLogic');

      expect(mod.output('data'), isA<Logic>());
      expect(mod.output('data'), isNot(isA<Const>()));
      expect(mod.output('data').name, 'data');
      expect(mod.output('data').width, 2);
    });

    test('typed structure ports validate names and consts', () {
      final inputMod = TypedPortModule(mode: 'structureInput');
      final outputMod = TypedPortModule(mode: 'structureOutput');
      final inOutMod = TypedPortModule(mode: 'structureInOut');

      expect(inputMod.input('data'), isA<NamedLogicStructure>());
      expect(outputMod.output('data'), isA<NamedLogicStructure>());
      expect(inOutMod.inOut('data'), isA<NetLogicStructure>());

      expect(
        () => TypedPortModule(mode: 'badStructureInputName'),
        throwsA(isA<PortTypeException>()),
      );
      expect(
        () => TypedPortModule(mode: 'badStructureInOutName'),
        throwsA(isA<PortTypeException>()),
      );
      expect(
        () => TypedPortModule(mode: 'constStructureInput'),
        throwsA(
          isA<PortTypeException>().having(
            (exception) => exception.message,
            'message',
            contains('must produce a driveable structure without nets'),
          ),
        ),
      );
    });

    test('input port source', () {
      final src = Logic();
      final mod = FlexibleModule()..addInput('a', src);
      expect(mod.inputSource('a'), src);
    });

    test('duplicate port names are rejected across directions', () {
      final mod = FlexibleModule()..addInput('a', Logic());

      expect(() => mod.addOutput('a'),
          throwsA(isA<UnavailableReservedNameException>()));
      expect(() => mod.addInOut('a', LogicNet()),
          throwsA(isA<UnavailableReservedNameException>()));
    });

    test('typed input accepts logic and consts through Logic', () {
      final src = Logic(name: 'src', width: 4);
      final mod = FlexibleModule();

      final logicPort = mod.addTypedInput<Logic>('logicData', src);
      final constPort = mod.addTypedInput<Logic>(
        'constData',
        Const(3, width: 2),
      );

      expect(logicPort.name, 'logicData');
      expect(logicPort.parentModule, mod);
      expect(mod.inputSource('logicData'), src);
      expect(constPort.name, 'constData');
      expect(constPort.parentModule, mod);
      expect(constPort.value, LogicValue.ofInt(3, 2));
    });

    test('typed inout accepts nets', () {
      final src = LogicNet(name: 'src', width: 4);
      final mod = FlexibleModule();

      final port = mod.addTypedInOut<LogicNet>('data', src);

      expect(port.name, 'data');
      expect(port.parentModule, mod);
      expect(mod.inOutSource('data'), src);
    });

    test('inout registration rejects wrong declared width', () {
      expect(
        () => FlexibleModule().addInOut('io', LogicNet(width: 4), width: 8),
        throwsA(isA<PortWidthMismatchException>()),
      );
    });

    test('inout port source', () {
      final src = LogicNet();
      final mod = FlexibleModule()..addInOut('a', src);
      expect(mod.inOutSource('a'), src);
    });

    test('input array port source', () {
      final src = LogicArray([1], 1);
      final mod = FlexibleModule()..addInputArray('a', src);
      expect(mod.inputSource('a'), src);
    });

    test('inout array port source', () {
      final src = LogicArray([1], 1);
      final mod = FlexibleModule()..addInOutArray('a', src);
      expect(mod.inOutSource('a'), src);
    });
  });

  test('self-containing hierarchy', () {
    final mod = SelfContainingHier();
    expect(mod.build, throwsA(isA<InvalidHierarchyException>()));
  });

  group('logic structure with ports', () {
    for (final disconnectOutputs in [false, true]) {
      test(
          'output port as struct element trace,'
          ' disconnectOutputs=$disconnectOutputs', () async {
        final mod = TopStructOutputWrap(Logic(), Logic(),
            disconnectOutputs: disconnectOutputs);
        await mod.build();

        final sv =
            SvCleaner.removeConcatAnnotationComments(mod.dumpSystemVerilog());

        if (!disconnectOutputs) {
          expect(sv, contains("assign o = {1'h1,(a ? 1'h0 : 1'h1)}"));
        } else {
          expect(sv, contains("assign _out = a ? 1'h0 : 1'h1;"));
        }
      });

      test(
          'input port as struct element trace,'
          ' disconnectOutputs=$disconnectOutputs', () async {
        final mod = TopStructInputWrap(Logic(), Logic(),
            disconnectOutputs: disconnectOutputs);
        await mod.build();

        final sv =
            SvCleaner.removeConcatAnnotationComments(mod.dumpSystemVerilog());

        if (!disconnectOutputs) {
          expect(sv, contains("assign o = {1'h1,a}"));
        } else {
          expect(sv, contains("bogus = &({1'h1,a});"));
        }
      });
    }

    test('inout port as struct element trace', () async {
      final mod =
          TopStructInoutWrap(LogicNet(), LogicNet(), LogicNet(width: 2));
      await mod.build();

      final sv =
          SvCleaner.removeConcatAnnotationComments(mod.dumpSystemVerilog());

      expect(
          sv,
          contains('net_connect (o, '
              '({simple_logic_structure_floaty_mc_float_face,a}));'));
    });
  });

  test('array concat per element builds and finds sigs', () async {
    final mod = ArrayConcatMod();
    await mod.build();

    expect(
        mod.internalSignals.firstWhereOrNull((e) => e.name == 't0'), isNotNull);

    final sv = mod.dumpSystemVerilog();
    expect(sv, contains('assign a_concat[0] = t0;'));
  });

  test('array unconnected input port found', () async {
    final mod = UnconnectedArraySig(Logic());
    await mod.build();

    expect(mod.internalSignals.firstWhereOrNull((e) => e.name == 'unconnected'),
        isNotNull);

    final sv = mod.dumpSystemVerilog();
    expect(sv, contains('assign a_arr[1] = unconnected;'));
  });

  group('trace errors', () {
    test('multiple location hierarchy', () {
      final mod = MultipleLocation();
      expect(mod.build, throwsA(isA<PortRulesViolationException>()));
    });

    test('duplicate hierarchy location is rejected', () {
      final mod = DuplicateHierarchyModule();

      expect(mod.build, throwsA(isA<InvalidHierarchyException>()));
    });

    test('module adoption fails if parent changes during tracing', () {
      final mod = StrangeParentTopModule();

      expect(
        mod.build,
        throwsA(
          isA<Exception>().having(
            (exception) => exception.toString(),
            'message',
            contains('already has a parent'),
          ),
        ),
      );
    });

    test('correct description of path', () async {
      final mod = MissingInputRegistrationTopModule(Logic());

      try {
        await mod.build();
        fail('Expected an exception');
      } on PortRulesViolationException catch (e) {
        expect(
            e.message,
            contains(RegExp(
                r'Module "missing_input_mod".*\n.*'
                r'input\s*port.*: a.*\n.*of sub-module\s*"top"',
                multiLine: true)));
      }
    });
  });

  test('hierarchicalName', () async {
    final topInput = Logic();
    final top = FlexibleModule(name: 'top')..addInput('a', topInput);
    final mid = FlexibleModule(name: 'mid')..addInput('a', top.input('a'));
    final sub = FlexibleModule(name: 'sub')..addInput('a', mid.input('a'));

    await top.build();

    expect(sub.hierarchicalName, 'top.mid.sub');
    expect(top.hierarchyString(), contains('> "top"'));
    expect(top.hierarchyString(), contains('> "mid"'));
    expect(top.hierarchyString(), contains('> "sub"'));
  });

  test('module toString includes registered port directions', () {
    final mod = ModuleWithMaybePorts(addIn: true, addOut: true, addIo: true);

    expect(mod.toString(), contains('(i)'));
    expect(mod.toString(), contains('=> (o)'));
    expect(mod.toString(), contains('; (io)'));
  });

  group('design is fixed by build', () {
    test('a signal in a built module cannot be driven', () async {
      final mod = LateDrivenModule(Logic());
      await mod.build();

      expect(() => mod.undriven <= Const(1),
          throwsA(isA<ModuleAlreadyBuiltException>()));
    });

    test('the source of an input of a built module can be driven', () async {
      final a = Logic();
      final mod = LateDrivenModule(a);
      await mod.build();
      mod.undriven.put(1);

      final driver = Logic()..put(1);
      a <= driver;
      expect(a.srcConnection, driver);
      expect(mod.b.value, LogicValue.one);

      driver.put(0);
      expect(mod.b.value, LogicValue.zero);
      driver.put(1);
      expect(mod.b.value, LogicValue.one);
    });

    test('what drove the source of an input before build can be driven',
        () async {
      final before = Logic();
      final a = Logic()..gets(before);
      final mod = LateDrivenModule(a);
      await mod.build();
      mod.undriven.put(1);

      final driver = Logic()..put(1);
      before <= driver;
      expect(mod.b.value, LogicValue.one);

      driver.put(0);
      expect(mod.b.value, LogicValue.zero);
    });

    test('what drives the source of an input can be driven in turn', () async {
      final a = Logic();
      final mod = LateDrivenModule(a);
      await mod.build();
      mod.undriven.put(1);

      final between = Logic();
      final driver = Logic()..put(0);
      a <= between;
      between <= driver;
      expect(mod.b.value, LogicValue.zero);

      driver.put(1);
      expect(mod.b.value, LogicValue.one);
    });

    test('the source of an input can be driven by another built module',
        () async {
      final a = Logic();
      final mod = LateDrivenModule(a);
      await mod.build();
      mod.undriven.put(1);

      final otherA = Logic()..put(1);
      final other = LateDrivenModule(otherA);
      await other.build();
      other.undriven.put(1);

      a <= other.b;
      expect(mod.b.value, LogicValue.one);

      otherA.put(0);
      expect(mod.b.value, LogicValue.zero);
    });

    test('the source of an input can be driven by a flop defined afterwards',
        () async {
      final clk = SimpleClockGenerator(10).clk;
      final a = Logic();
      final mod = LateFlopModule(clk, a);
      await mod.build();

      final d = Logic()..put(0);
      a <= flop(clk, d);

      unawaited(Simulator.run());
      await clk.nextNegedge;
      d.inject(1);
      await clk.nextPosedge;
      await clk.nextNegedge;
      d.inject(0);
      expect(mod.q.value, LogicValue.zero);
      await clk.nextNegedge;
      expect(mod.q.value, LogicValue.one);
      await clk.nextNegedge;
      expect(mod.q.value, LogicValue.zero);

      await Simulator.endSimulation();
      await Simulator.reset();
    });

    test('a port cannot be added to a built module', () async {
      final mod = FlexibleModule()..addInput('a', Logic());
      await mod.build();

      expect(() => mod.addInput('b', Logic()),
          throwsA(isA<ModuleAlreadyBuiltException>()));
      expect(() => mod.addOutput('c'),
          throwsA(isA<ModuleAlreadyBuiltException>()));
    });

    test('new logic can read a built module', () async {
      final a = Logic();
      final mod = LateDrivenModule(a);
      await mod.build();

      final observed = ~mod.b;

      a.put(1);
      mod.undriven.put(1);
      expect(observed.value, LogicValue.zero);

      a.put(0);
      expect(observed.value, LogicValue.one);
    });
  });
}
