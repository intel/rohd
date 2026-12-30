// Copyright (C) 2021-2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// synth_builder_test.dart
// Unit tests for generation of the system verilog using synth builder.
//
// 2023 April 10
// Author: Yao Jing Quek <yao.jing.quek@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd/src/synthesizers/systemverilog/systemverilog_synth_module_definition.dart';
import 'package:rohd/src/synthesizers/systemverilog/systemverilog_synth_sub_module_instantiation.dart';
import 'package:rohd/src/synthesizers/utilities/utilities.dart';
import 'package:rohd/src/utilities/simcompare.dart';
import 'package:test/test.dart';

class TopModule extends Module {
  TopModule(Logic a, Logic b) : super(name: 'topmodule') {
    a = addInput('a', a, width: a.width);
    b = addInput('b', b, width: b.width);

    final y = addOutput('y', width: a.width);
    final z = addOutput('z', width: b.width);
    final z2 = addOutput('z2', width: b.width);

    y <= AModule(a).y;
    z <= BModule(b).zz;
    z2 <= BModule(b).zz;
  }
}

class AModule extends Module {
  Logic get y => output('y');

  AModule(Logic a) : super(name: 'amodule') {
    a = addInput('a', a, width: a.width);
    final y = addOutput('y', width: a.width);

    final tmp = Logic(width: a.width);
    y <= tmp;
    tmp <= a;
  }
}

class BModule extends Module {
  Logic get zz => output('zz');
  BModule(Logic bb) : super(name: 'bmodule') {
    bb = addInput('bb', bb, width: bb.width);
    final zz = addOutput('zz', width: bb.width);

    zz <= ~bb;
  }
}

enum _InlineLookupState { idle, starting, busy, done }

class _InlineLookupModule extends Module {
  final int laneCount;

  _InlineLookupModule(Logic source, {required this.laneCount})
      : super(
            name: 'inline_lookup',
            definitionName: 'InlineLookup_L${laneCount}_W${source.width}'
                '_E${source is LogicEnum}') {
    source = addTypedInput('source', source);
    for (var index = 0; index < laneCount; index++) {
      addOutput('result_$index', width: source.width) <=
          ~((source ^ Const(index % 4, width: source.width)) &
              Const(1, width: source.width));
    }
  }
}

class _InlineLookupTop extends Module {
  final int laneCount;

  _InlineLookupTop(Logic source, {required this.laneCount})
      : super(
            name: 'inline_lookup_top',
            definitionName: 'InlineLookupTop_L${laneCount}_W${source.width}'
                '_E${source is LogicEnum}') {
    source = addTypedInput('source', source);
    final child = _InlineLookupModule(source, laneCount: laneCount);
    for (var index = 0; index < laneCount; index++) {
      addOutput('result_$index', width: source.width) <=
          child.output('result_$index');
    }
  }
}

class _InlineLookupNetHarness extends Module {
  _InlineLookupNetHarness() : super(name: 'inline_lookup_nets') {
    final a = addInOut('a', LogicNet(width: 2), width: 2);
    final b = addInOut('b', LogicNet(width: 2), width: 2);
    addInOut('forward', LogicNet(width: 4), width: 4) <= [a, b].concat();
    addInOut('reversed', LogicNet(width: 4), width: 4) <= [b, a].concat();
    addOutput('observed', width: 2) <= ~((a ^ b) & Const(1, width: 2));
  }
}

class _ConcatScalingModule extends Module {
  final int count;

  _ConcatScalingModule(Logic a, Logic b, {required this.count})
      : super(definitionName: 'ConcatScaling_C$count') {
    a = addInput('a', a, width: 2);
    b = addInput('b', b, width: 2);
    for (var index = 0; index < count; index++) {
      addOutput('result_$index', width: 4) <= [a, b].concat();
    }
  }
}

class _ConcatScalingTop extends Module {
  final int count;

  _ConcatScalingTop({required this.count})
      : super(definitionName: 'ConcatScalingTop_C$count') {
    final a = addInput('a', Logic(width: 2), width: 2);
    final b = addInput('b', Logic(width: 2), width: 2);
    final child = _ConcatScalingModule(a, b, count: count);
    for (var index = 0; index < count; index++) {
      addOutput('result_$index', width: 4) <= child.output('result_$index');
    }
  }
}

class _CountingSynthDefinition extends SystemVerilogSynthModuleDefinition {
  int submoduleVisits = 0;

  _CountingSynthDefinition(super.module);

  @override
  Iterable<SynthSubModuleInstantiation> get subModuleInstantiations sync* {
    for (final instantiation in super.subModuleInstantiations) {
      submoduleVisits++;
      yield instantiation;
    }
  }
}

class _SynthMappingStruct extends LogicStructure {
  final bool asNet;

  factory _SynthMappingStruct(
          {String name = 'mappingStruct', bool asNet = false}) =>
      _SynthMappingStruct._(
        (asNet ? LogicNet.new : Logic.new)(name: 'low', width: 2),
        (asNet ? LogicNet.new : Logic.new)(name: 'high', width: 3),
        name: name,
        asNet: asNet,
      );

  _SynthMappingStruct._(
    Logic low,
    Logic high, {
    required super.name,
    required this.asNet,
  }) : super([low, high]);

  @override
  _SynthMappingStruct clone({String? name}) =>
      _SynthMappingStruct(name: name ?? this.name, asNet: asNet);
}

enum _SynthMappingTag { input, output, inOut }

class _SynthMappingInterface extends Interface<_SynthMappingTag> {
  Logic get ifInput => port('ifInput');
  Logic get ifOutput => port('ifOutput');
  Logic get ifInOut => port('ifInOut');

  _SynthMappingInterface() {
    setPorts([
      Logic.port('ifInput', 2),
      LogicArray.port('ifArrayInput', [2], 3),
    ], {
      _SynthMappingTag.input,
    });
    setPorts([Logic.port('ifOutput', 2)], {_SynthMappingTag.output});
    setPorts([LogicNet.port('ifInOut', 2)], {_SynthMappingTag.inOut});
  }

  @override
  _SynthMappingInterface clone() => _SynthMappingInterface();
}

class _SynthMappingSubModule extends Module {
  late final Logic scalarOut;
  late final LogicArray arrayOut;
  late final _SynthMappingStruct structOut;

  _SynthMappingSubModule({
    required Logic scalarIn,
    required LogicArray arrayIn,
    required _SynthMappingStruct structIn,
    required LogicNet scalarInOut,
    required LogicArray arrayInOut,
    required _SynthMappingStruct structInOut,
    required _SynthMappingInterface interface,
  }) : super(name: 'mappingSub') {
    scalarIn = addInput('scalarIn', scalarIn, width: scalarIn.width);
    arrayIn = addInputArray(
      'arrayIn',
      arrayIn,
      dimensions: arrayIn.dimensions,
      elementWidth: arrayIn.elementWidth,
    );
    structIn = addTypedInput('structIn', structIn);

    addInOut('scalarInOut', scalarInOut, width: scalarInOut.width);
    addInOutArray(
      'arrayInOut',
      arrayInOut,
      dimensions: arrayInOut.dimensions,
      elementWidth: arrayInOut.elementWidth,
    );
    addTypedInOut('structInOut', structInOut);

    scalarOut = addOutput('scalarOut', width: scalarIn.width)..gets(scalarIn);
    arrayOut = addOutputArray(
      'arrayOut',
      dimensions: arrayIn.dimensions,
      elementWidth: arrayIn.elementWidth,
    )..gets(arrayIn);
    structOut = addTypedOutput('structOut', structIn.clone)..gets(structIn);

    interface = _SynthMappingInterface()
      ..connectIO(
        this,
        interface,
        inputTags: {_SynthMappingTag.input},
        outputTags: {_SynthMappingTag.output},
        inOutTags: {_SynthMappingTag.inOut},
      );
    interface.ifOutput <= interface.ifInput;
  }
}

class _SynthMappingTopModule extends Module {
  late final _SynthMappingSubModule mappingSubModule;

  _SynthMappingTopModule() : super(name: 'mappingTop') {
    final scalarIn = addInput('scalarIn', Logic(width: 4), width: 4);
    final arrayIn = addInputArray(
      'arrayIn',
      LogicArray([2], 3),
      dimensions: [2],
      elementWidth: 3,
    );
    final structIn = addTypedInput('structIn', _SynthMappingStruct());

    final scalarInOut = addInOut('scalarInOut', LogicNet(width: 4), width: 4);
    final arrayInOut = addInOutArray(
      'arrayInOut',
      LogicArray.net([2], 3),
      dimensions: [2],
      elementWidth: 3,
    );
    final structInOut = addTypedInOut(
      'structInOut',
      _SynthMappingStruct(asNet: true),
    );

    final externalInterface = _SynthMappingInterface();
    final topInterface = _SynthMappingInterface()
      ..connectIO(
        this,
        externalInterface,
        inputTags: {_SynthMappingTag.input},
        outputTags: {_SynthMappingTag.output},
        inOutTags: {_SynthMappingTag.inOut},
      );

    mappingSubModule = _SynthMappingSubModule(
      scalarIn: scalarIn,
      arrayIn: arrayIn,
      structIn: structIn,
      scalarInOut: scalarInOut,
      arrayInOut: arrayInOut,
      structInOut: structInOut,
      interface: topInterface,
    );

    addOutput('scalarOut', width: scalarIn.width) <= mappingSubModule.scalarOut;
    addOutputArray(
          'arrayOut',
          dimensions: arrayIn.dimensions,
          elementWidth: arrayIn.elementWidth,
        ) <=
        mappingSubModule.arrayOut;
    addTypedOutput('structOut', structIn.clone) <= mappingSubModule.structOut;
  }
}

class _SynthCustomDefinitionTop extends Module {
  late final _SynthCustomDefinitionLeaf leaf;

  _SynthCustomDefinitionTop() : super(name: 'customDefTop') {
    final a = addInput('a', Logic(width: 4), width: 4);
    leaf = _SynthCustomDefinitionLeaf(a);
    addOutput('y', width: 4) <= leaf.y;
  }
}

class _SynthCustomDefinitionLeaf extends Module with SystemVerilog {
  Logic get y => output('y');

  _SynthCustomDefinitionLeaf(Logic a)
      : super(name: 'customDefLeaf', definitionName: 'CustomDefLeaf') {
    a = addInput('a', a, width: 4);
    addOutput('y', width: 4) <= a;
  }

  @override
  String? definitionVerilog(String definitionType) => '''
module $definitionType (
  input logic [3:0] a,
  output logic [3:0] y
);
  assign y = a;
endmodule
''';
}

class _SynthBadInlineTop extends Module {
  _SynthBadInlineTop() : super(name: 'badInlineTop') {
    final a = addInput('a', Logic());
    final badInline = _SynthBadInlineLeaf(a);
    addOutput('y0') <= badInline.y0;
    addOutput('y1') <= badInline.y1;
  }
}

class _SynthBadInlineLeaf extends Module with InlineSystemVerilog {
  Logic get y0 => output('y0');
  Logic get y1 => output('y1');

  _SynthBadInlineLeaf(Logic a) : super(name: 'badInlineLeaf') {
    a = addInput('a', a);
    addOutput('y0') <= a;
    addOutput('y1') <= ~a;
  }

  @override
  String inlineVerilog(Map<String, String> inputs) => '~${inputs['a']}';
}

class _SynthParameterizedInOutTop extends Module {
  _SynthParameterizedInOutTop() : super(name: 'parameterizedInOutTop') {
    final bus = addInOut('bus', LogicNet(width: 4), width: 4);
    final enable = addInput('enable', Logic());
    _SynthParameterizedInOutLeaf(bus, enable);
  }
}

class _SynthParameterizedInOutLeaf extends Module with SystemVerilog {
  @override
  final List<SystemVerilogParameterDefinition> definitionParameters = const [
    SystemVerilogParameterDefinition('WIDTH', type: 'int', defaultValue: '4'),
    SystemVerilogParameterDefinition(
      'RESET_VALUE',
      type: 'logic [3:0]',
      defaultValue: "4'h0",
    ),
  ];

  _SynthParameterizedInOutLeaf(LogicNet bus, Logic enable)
      : super(name: 'parameterizedInOutLeaf') {
    bus = addInOut('bus', bus, width: 4);
    enable = addInput('enable', enable);

    bus <= TriStateBuffer(Const(0xa, width: 4), enable: enable).out;
  }

  @override
  String? definitionVerilog(String definitionType) => null;
}

class _SynthUtilityTop extends Module {
  late final Logic a;
  late final Logic y;
  late final Logic internal;
  late final LogicArray words;

  _SynthUtilityTop() : super(name: 'synthUtilityTop') {
    a = addInput('a', Logic(width: 4), width: 4);
    y = addOutput('y', width: 4);
    internal = Logic(width: 4, name: 'internal', naming: Naming.mergeable);
    words = LogicArray([2], 2, name: 'words');

    internal <= a;
    words.elements[0] <= internal.getRange(0, 2);
    words.elements[1] <= internal.getRange(2, 4);
    y <= words.elements.rconcat();
  }
}

void main() {
  tearDown(() async {
    await Simulator.reset();
  });

  group('synth builder', () {
    test('should throw exception if module is not built', () {
      final mod = TopModule(Logic(width: 4), Logic());
      expect(() {
        SynthBuilder(mod, SystemVerilogSynthesizer());
      }, throwsA((dynamic e) => e is ModuleNotBuiltException));
    });

    test('should able to create submodule in system verilog rtl', () async {
      final mod = TopModule(Logic(width: 4), Logic());
      await mod.build();

      for (final submod in mod.subModules) {
        final synth = SynthBuilder(submod, SystemVerilogSynthesizer());
        final firstSynthFileContents = synth.getSynthFileContents()[0];
        expect(
            firstSynthFileContents.contents, contains(submod.definitionName));
        expect(firstSynthFileContents.name, submod.definitionName);

        expect(
            synth.synthesisResults.first.toSynthFileContents().first.contents,
            firstSynthFileContents.contents);

        expect(firstSynthFileContents.description,
            contains(submod.definitionName));
      }
    });

    test('multi-top synthbuilder works', () async {
      final top1 = TopModule(Logic(), Logic());
      final top2 = TopModule(Logic(width: 8), Logic());

      await top1.build();
      await top2.build();

      final synthBuilder =
          SynthBuilder.multi([top1, top2], SystemVerilogSynthesizer());
      final synthResults = synthBuilder.synthesisResults;

      expect(synthResults.where((e) => e.module == top1).length, 1);
      expect(synthResults.where((e) => e.module == top2).length, 1);
      expect(synthResults.where((e) => e.module is AModule).length, 2);
      expect(synthResults.where((e) => e.module is BModule).length, 1);
    });

    test('synth utility objects expose range and reference metadata', () async {
      final top = _SynthUtilityTop();
      await top.build();

      final definition = SynthModuleDefinition(top);
      final aSynth = definition.getSynthLogic(top.a)!;
      final ySynth = definition.getSynthLogic(top.y)!;
      final internalSynth = definition.getSynthLogic(top.internal)!;
      final wordsSynth = definition.getSynthLogic(top.words)!;
      final word0Synth = definition.getSynthLogic(top.words.elements[0])!;

      expect(definition.toString(), "module name: 'synthUtilityTop'");
      expect(aSynth.definitionName(), '[3:0] a');
      expect(wordsSynth.definitionName(), '[1:0][1:0] words');
      expect(word0Synth.name, 'words[0]');
      expect(word0Synth.toString(), contains('element 0'));

      final bitReference = SynthLogicPackedBitReference(
        aSynth,
        2,
        parentSynthModuleDefinition: definition,
      );
      expect(bitReference.needsDeclaration, isFalse);
      expect(bitReference.mergeable, isFalse);
      expect(bitReference.isPort(top), isTrue);
      expect(bitReference.hasDstConnectionsPresent(),
          aSynth.hasDstConnectionsPresent());
      expect(bitReference.hasSrcConnectionsPresent(),
          aSynth.hasSrcConnectionsPresent());
      expect(bitReference.name, 'a[2]');

      final fullAssignment = SynthAssignment(aSynth, ySynth);
      expect(fullAssignment.width, 4);
      expect(fullAssignment.toString(), contains(' <= '));
      expect(fullAssignment.toString(), contains('logics contained: [y'));
      expect(fullAssignment.toString(), contains('logics contained: [a'));

      final partialAssignment = PartialSynthAssignment(
        word0Synth,
        ySynth,
        dstUpperIndex: 1,
        dstLowerIndex: 0,
      );
      expect(partialAssignment.dstUpperIndex, 1);
      expect(partialAssignment.dstLowerIndex, 0);
      expect(partialAssignment.toString(), contains('[1:0] <= '));
      expect(partialAssignment.toString(), contains('element 0'));

      final rangeAssignment = RangeSynthAssignment(
        aSynth,
        ySynth,
        srcUpperIndex: 3,
        srcLowerIndex: 2,
        dstUpperIndex: 1,
        dstLowerIndex: 0,
      );
      expect(rangeAssignment.width, 2);
      expect(rangeAssignment.toString(), contains('[1:0] <= '));
      expect(rangeAssignment.toString(), contains('[3:2]'));

      final constantSynth = SynthLogic(
        Const(0, width: 2),
        parentSynthModuleDefinition: definition,
        constNameDisallowed: true,
      );
      expect(constantSynth.constNameDisallowed, isTrue);
      expect(constantSynth.needsDeclaration, isTrue);

      final mergeableSynth = SynthLogic(
        Logic(width: 4, naming: Naming.mergeable),
        parentSynthModuleDefinition: definition,
      );
      final mergeTarget = SynthLogic(
        Logic(width: 4, naming: Naming.mergeable),
        parentSynthModuleDefinition: definition,
      );
      final merged = SynthLogic.tryMerge(mergeTarget, mergeableSynth);
      expect(merged, isNotNull);
      expect(merged!.removed, same(mergeableSynth));
      expect(mergeableSynth.resolved, same(mergeTarget));

      final netSynth = SynthLogic(
        LogicNet(width: 4, naming: Naming.mergeable),
        parentSynthModuleDefinition: definition,
      );
      expect(SynthLogic.tryMerge(internalSynth, netSynth), isNull);
    });

    test('systemverilog synthesis records submodule port mappings', () async {
      final top = _SynthMappingTopModule();
      await top.build();

      final synthBuilder = SynthBuilder(top, SystemVerilogSynthesizer());
      final sv = synthBuilder
          .getSynthFileContents()
          .map((file) => file.contents)
          .join('\n');

      expect(sv, contains('mappingSub'));
      expect(sv, contains('.scalarIn('));
      expect(sv, contains('.scalarOut('));
      expect(sv, contains('.scalarInOut('));
      expect(sv, contains('.arrayIn('));
      expect(sv, contains('.arrayOut('));
      expect(sv, contains('.arrayInOut('));
      expect(sv, contains('.structIn('));
      expect(sv, contains('.structOut('));
      expect(sv, contains('.structInOut('));
      expect(sv, contains('.ifInput('));
      expect(sv, contains('.ifOutput('));
      expect(sv, contains('.ifInOut('));

      final definition = SynthModuleDefinition(top);
      final instantiation = definition.subModuleInstantiations.singleWhere(
        (instantiation) => instantiation.module == top.mappingSubModule,
      );

      expect(instantiation.needsInstantiation, isTrue);
      expect(instantiation.toString(), contains('mappingSub'));
      expect(
          instantiation.inputMapping.keys,
          containsAll({
            'scalarIn',
            'arrayIn',
            'structIn',
            'ifInput',
            'ifArrayInput',
          }));
      expect(
          instantiation.outputMapping.keys,
          containsAll({
            'scalarOut',
            'arrayOut',
            'structOut',
            'ifOutput',
          }));
      expect(
          instantiation.inOutMapping.keys,
          containsAll({
            'scalarInOut',
            'arrayInOut',
            'structInOut',
            'ifInOut',
          }));

      final inputSynthLogic = instantiation.inputMapping.values.first;
      final outputSynthLogic = instantiation.outputMapping.values.first;
      final inOutSynthLogic = instantiation.inOutMapping.values.first;

      expect(
        () => instantiation.setInputMapping('missingInput', inputSynthLogic),
        throwsA(isA<AssertionError>()),
      );
      expect(
        () => instantiation.setInputMapping('scalarIn', inputSynthLogic),
        throwsA(isA<AssertionError>()),
      );
      expect(
        () => instantiation.setOutputMapping('missingOutput', outputSynthLogic),
        throwsA(isA<AssertionError>()),
      );
      expect(
        () => instantiation.setOutputMapping('scalarOut', outputSynthLogic),
        throwsA(isA<AssertionError>()),
      );
      expect(
        () => instantiation.setInOutMapping('missingInOut', inOutSynthLogic),
        throwsA(isA<AssertionError>()),
      );
      expect(
        () => instantiation.setInOutMapping('scalarInOut', inOutSynthLogic),
        throwsA(isA<AssertionError>()),
      );
    });

    test('systemverilog synthesis emits custom definition files', () async {
      final top = _SynthCustomDefinitionTop();
      await top.build();

      final sv = top.dumpSystemVerilog();
      expect(sv, contains(RegExp(r'CustomDefLeaf\s+customDefLeaf')));
      expect(sv, contains('module CustomDefLeaf'));

      final synthBuilder = SynthBuilder(top, SystemVerilogSynthesizer());
      final customDefinitionResult = synthBuilder.synthesisResults.singleWhere(
        (result) => result.module == top.leaf,
      );

      final synthFile = customDefinitionResult.toSynthFileContents().single;
      expect(synthFile.name, 'CustomDefLeaf');
      expect(synthFile.contents, contains('module CustomDefLeaf'));
    });

    test('inline systemverilog requires one result signal', () async {
      final top = _SynthBadInlineTop();
      await top.build();

      expect(top.dumpSystemVerilog, throwsException);
    });

    test('systemverilog synthesis emits parameterized inout modules', () async {
      final top = _SynthParameterizedInOutTop();
      await top.build();

      final sv = top.dumpSystemVerilog();

      expect(sv, contains('parameter int WIDTH = 4'));
      expect(sv, contains("parameter logic [3:0] RESET_VALUE = 4'h0"));
      expect(sv, contains('inout wire [3:0] bus'));
      expect(
          sv,
          contains(RegExp(
              r'_SynthParameterizedInOutLeaf\s+parameterizedInOutLeaf')));
    });

    group('synthesis scaling', () {
      for (final laneCount in [8, 128]) {
        // A shared input has one alias per consumer, but only one snapshot.
        test('high-fanout alias snapshots are shared: lanes=$laneCount',
            () async {
          final dut = _InlineLookupTop(Logic(width: 2), laneCount: laneCount);
          await dut.build();
          final child = dut.subModules.whereType<_InlineLookupModule>().single;
          final definition = SystemVerilogSynthModuleDefinition(child);
          final source = definition.getSynthLogic(child.input('source'))!;
          final snapshots = Set<List<Logic>>.identity();
          for (var index = 0; index < laneCount; index++) {
            snapshots.add(source.logics);
          }
          expect(source.logics.length, greaterThanOrEqualTo(laneCount));
          expect(snapshots.length, 1);
        });
      }

      for (final count in [64, 256]) {
        // Count actual traversals rather than applying a wall-clock threshold.
        test('scalar concat driver checks stay linear: count=$count', () async {
          final dut = _ConcatScalingTop(count: count);
          await dut.build();
          final child = dut.subModules.whereType<_ConcatScalingModule>().single;
          final definition = _CountingSynthDefinition(child);
          expect(
              definition.moduleToSubModuleInstantiationMap, hasLength(count));
          expect(definition.submoduleVisits, lessThanOrEqualTo(64 * count),
              reason:
                  'Synthesis must not rescan all modules for every concat.');
        });
      }

      // Exhaust both two-bit inputs and observe every nested child output.
      test('scalar concat indexing preserves generated behavior', () async {
        final dut = _ConcatScalingTop(count: 4);
        await dut.build();
        final vectors = [
          for (var a = 0; a < 4; a++)
            for (var b = 0; b < 4; b++)
              Vector(
                {'a': a, 'b': b},
                {
                  for (var index = 0; index < 4; index++)
                    'result_$index': (a << 2) | b,
                },
              ),
        ];
        await SimCompare.checkFunctionalVector(dut, vectors);
        SimCompare.checkIverilogVector(dut, vectors);
      });
    });

    group('inline lookup maps', () {
      for (final enumPorts in [false, true]) {
        Logic source() =>
            enumPorts ? LogicEnum(_InlineLookupState.values) : Logic(width: 2);

        for (final generateEnums in [false, true]) {
          for (final laneCount in [8, 128]) {
            // Count distinct maps rather than relying on noisy heap samples.
            // Exercise multiple inline levels, including after enum lowering.
            test(
                'storage is bounded by mapped ports: lanes=$laneCount'
                ' enumPorts=$enumPorts generateEnums=$generateEnums', () async {
              final dut = _InlineLookupTop(source(), laneCount: laneCount);
              await dut.build();
              final child =
                  dut.subModules.whereType<_InlineLookupModule>().single;
              final definition = SystemVerilogSynthModuleDefinition(child,
                  generateEnums: generateEnums);
              final uniqueMaps = Set<
                  Map<SynthLogic,
                      SystemVerilogSynthSubModuleInstantiation>>.identity();
              var retainedEntries = 0;
              var mappedPorts = 0;
              for (final instantiation in definition.subModuleInstantiations
                  .cast<SystemVerilogSynthSubModuleInstantiation>()) {
                final map =
                    instantiation.synthLogicToInlineableSynthSubmoduleMap!;
                if (uniqueMaps.add(map)) {
                  retainedEntries += map.length;
                }
                mappedPorts += instantiation.inputMapping.length +
                    instantiation.outputMapping.length +
                    instantiation.inOutMapping.length;
              }

              expect(definition.inputs.single.isEnum, enumPorts);
              expect(retainedEntries, greaterThan(0),
                  reason: 'The fixture must exercise recursive inlining.');
              expect(retainedEntries, lessThanOrEqualTo(mappedPorts),
                  reason: 'Inline lookup storage must scale with port'
                      ' references, counting shared maps only once.');
              expect(uniqueMaps, hasLength(1),
                  reason: 'All instances must share one inline lookup table,'
                      ' including after enum-port lowering.');
              expect(() => uniqueMaps.single.clear(), throwsUnsupportedError);
            });
          }

          // Exhaust two-bit inputs through nested, three-operation lanes.
          test(
              'recursive expressions preserve values: enumPorts=$enumPorts'
              ' generateEnums=$generateEnums', () async {
            final dut = _InlineLookupTop(source(), laneCount: 4);
            await dut.build();
            final vectors = [
              for (var value = 0; value < 4; value++)
                Vector(
                  {'source': value},
                  {
                    for (var index = 0; index < 4; index++)
                      'result_$index': ~((value ^ index) & 1) & 3,
                  },
                ),
            ];
            await SimCompare.checkFunctionalVector(dut, vectors);
            SimCompare.checkIverilogVector(dut, vectors,
                synthesizerConfiguration: SystemVerilogSynthesizerConfiguration(
                    generateEnums: generateEnums));
          });
        }
      }

      // Separate bidirectional concats need private helper mappings while
      // sharing the inline producers used by the observed output.
      test('net-helper mappings stay isolated from the shared lookup',
          () async {
        final dut = _InlineLookupNetHarness();
        await dut.build();
        final definition = SystemVerilogSynthModuleDefinition(dut);
        final instantiations = definition.subModuleInstantiations
            .cast<SystemVerilogSynthSubModuleInstantiation>();
        final shared = instantiations
            .firstWhere(
                (instantiation) => instantiation.module is InlineSystemVerilog)
            .synthLogicToInlineableSynthSubmoduleMap!;
        expect(shared, isNotEmpty);
        final helpers = instantiations
            .where((instantiation) => !identical(
                instantiation.synthLogicToInlineableSynthSubmoduleMap, shared))
            .toList();
        expect(helpers.length, greaterThanOrEqualTo(2));
        for (final helper in helpers) {
          final map = helper.synthLogicToInlineableSynthSubmoduleMap!;
          final privateKeys =
              map.keys.where((key) => !shared.containsKey(key)).toList();
          expect(privateKeys, hasLength(1));
          for (final other
              in helpers.where((other) => !identical(other, helper))) {
            expect(other.synthLogicToInlineableSynthSubmoduleMap,
                isNot(contains(privateKeys.single)));
          }
          expect(map.clear, throwsUnsupportedError);
        }

        final vectors = [
          for (var a = 0; a < 4; a++)
            for (var b = 0; b < 4; b++)
              Vector({
                'a': a,
                'b': b
              }, {
                'forward': (a << 2) | b,
                'reversed': (b << 2) | a,
                'observed': ~((a ^ b) & 1) & 3,
              }),
        ];
        await SimCompare.checkFunctionalVector(dut, vectors);
        SimCompare.checkIverilogVector(dut, vectors);
      });
    });
  });
}
