// Copyright (C) 2023-2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// pair_interface_test.dart
// Tests for PairInterface
//
// 2023 March 9
// Author: Max Korbel <max.korbel@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd/src/utilities/simcompare.dart';
import 'package:test/test.dart';

class SimpleInterface extends PairInterface {
  Logic get clk => port('clk');
  Logic get req => port('req');
  Logic get rsp => port('rsp');
  Logic get io => port('io');
  LogicArray get ioArr => port('io_arr') as LogicArray;

  SimpleInterface()
      : super(
          portsFromConsumer: [Logic.port('rsp')],
          portsFromProvider: [LogicArray.port('req')],
          sharedInputPorts: [Logic.port('clk')],
          commonInOutPorts: [
            LogicNet.port('io'),
            LogicArray.netPort('io_arr', [3])
          ],
        );

  @override
  SimpleInterface clone() => SimpleInterface();
}

class SubInterface extends PairInterface {
  Logic get subReq => port('sub_req');
  Logic get subRsp => port('sub_rsp');

  SubInterface()
      : super(
          portsFromConsumer: [Logic.port('sub_rsp', 8)],
          portsFromProvider: [Logic.port('sub_req', 8)],
        );

  @override
  SubInterface clone() => SubInterface();
}

class HierarchicalInterface extends PairInterface {
  Logic get mainReq => port('main_req');
  Logic get mainRsp => port('main_rsp');
  SubInterface get sub1 => subInterfaces['sub1']! as SubInterface;
  SubInterface get sub2 => subInterfaces['sub2']! as SubInterface;

  HierarchicalInterface({bool excludeSubInterfaces = false})
      : super(
          portsFromProvider: [Logic.port('main_req', 8)],
          portsFromConsumer: [Logic.port('main_rsp', 8)],
        ) {
    if (!excludeSubInterfaces) {
      addSubInterface('sub1', SubInterface(), uniquify: (orig) => 'sub1_$orig');
      addSubInterface('sub2', SubInterface(),
          uniquify: (orig) => 'sub2_$orig', reverse: true);
    }
  }

  @override
  HierarchicalInterface clone() => HierarchicalInterface();
}

class RegistrationInterface extends PairInterface {
  void addSubInterfaceForTest(String name) {
    addSubInterface(name, SubInterface());
  }

  @override
  RegistrationInterface clone() => RegistrationInterface();
}

class SimpleProvider extends Module {
  late final SimpleInterface _intf;
  SimpleProvider(SimpleInterface intf) {
    _intf = addPairInterfacePorts(
      intf,
      PairRole.provider,
      uniquify: (original) => 'simple_$original',
    );

    SimpleSubProvider(_intf);
  }
}

class SimpleSubProvider extends Module {
  SimpleSubProvider(SimpleInterface intf) {
    addPairInterfacePorts(
      intf,
      PairRole.provider,
      uniquify: (original) => 'simple_$original',
    );
  }
}

class SimpleConsumer extends Module {
  SimpleConsumer(SimpleInterface intf) {
    addPairInterfacePorts(
      intf,
      PairRole.consumer,
      uniquify: (original) => 'simple_$original',
    );
  }
}

class SimpleTop extends Module {
  SimpleTop(Logic clk) {
    clk = addInput('clk', clk);
    final intf = SimpleInterface();
    intf.clk <= clk;
    SimpleConsumer(intf);
    SimpleProvider(intf);
  }
}

class _PairHarness extends Module {}

class PassthroughPairIntfModule extends Module {
  PassthroughPairIntfModule(SimpleInterface intf1, SimpleInterface intf2,
      {required bool useConditional, required bool useConnectApi}) {
    intf1 = useConnectApi
        ? addPairInterfacePorts(
            intf1,
            PairRole.consumer,
            uniquify: (original) => 'simple_${original}_1',
          )
        : (intf1.clone()
          ..pairConnectIO(
            this,
            intf1,
            PairRole.consumer,
            uniquify: (original) => 'simple_${original}_1',
          ));
    intf2 = useConnectApi
        ? addInterfacePorts(
            intf2,
            inputTags: {PairDirection.fromConsumer},
            outputTags: {PairDirection.fromProvider},
            inOutTags: {PairDirection.commonInOuts},
            uniquify: (original) => 'simple_${original}_2',
          )
        : (intf2.clone()
          ..connectIO(
            this,
            intf2,
            inputTags: {PairDirection.fromConsumer},
            outputTags: {PairDirection.fromProvider},
            inOutTags: {PairDirection.commonInOuts},
            uniquify: (original) => 'simple_${original}_2',
          ));

    if (useConditional) {
      Combinational([
        intf1.conditionalDriveOther(intf2, {PairDirection.fromProvider}),
        intf1.conditionalReceiveOther(intf2, {PairDirection.fromConsumer}),
      ]);
    } else {
      intf1
        ..driveOther(intf2, {PairDirection.fromProvider})
        ..receiveOther(intf2, {PairDirection.fromConsumer});
    }

    intf1.io <= intf2.io;
    intf1.ioArr <= intf2.ioArr;
  }
}

class SubInterfaceTestModule extends Module {
  SubInterfaceTestModule(
      HierarchicalInterface intf1, HierarchicalInterface intf2,
      {required bool useConditional}) {
    intf1 = addPairInterfacePorts(
      intf1,
      PairRole.consumer,
      uniquify: (original) => 'intf1_$original',
    );
    intf2 = addPairInterfacePorts(
      intf2,
      PairRole.provider,
      uniquify: (original) => 'intf2_$original',
    );

    if (useConditional) {
      Combinational([
        intf1.conditionalDriveOther(intf2, {PairDirection.fromProvider}),
        intf1.conditionalReceiveOther(intf2, {PairDirection.fromConsumer}),
      ]);
    } else {
      intf1
        ..driveOther(intf2, {PairDirection.fromProvider})
        ..receiveOther(intf2, {PairDirection.fromConsumer});
    }
  }
}

class _PairSample extends LogicStructure {
  final Logic low;
  final Logic high;

  factory _PairSample({String? name}) => _PairSample._(
        Logic(name: 'low'),
        Logic(name: 'high', width: 2),
        name: name ?? 'sample',
      );

  _PairSample._(this.low, this.high, {required String name})
      : super([low, high], name: name);

  @override
  _PairSample clone({String? name}) => _PairSample(name: name ?? this.name);
}

class _PairValue {
  final LogicValue value;

  _PairValue(this.value);
}

_PairValue _decodePairValue(LogicValue value) => _PairValue(value);

LogicValue _encodePairValue(_PairValue value) => value.value;

const _pairValueCodec = LogicValueCodec<_PairValue>(
  decode: _decodePairValue,
  encode: _encodePairValue,
);

class _TypedPairConsumer extends Module {
  late final TypedLogicArray<_PairSample, _PairValue> samples;

  _TypedPairConsumer(PairInterface source) {
    final internal = addPairInterfacePorts(source, PairRole.consumer);
    samples =
        internal.port('samples') as TypedLogicArray<_PairSample, _PairValue>;
    addOutput('selected', width: samples.elementWidth) <= samples.at([1, 1]);
  }
}

class _EndpointPair extends PairInterface {
  Logic get data => port('data');
  Logic get request => port('request');
  Logic get response => port('response');

  _EndpointPair()
      : super(
          portsFromConsumer: [Logic.port('response', 4)],
          portsFromProvider: [Logic.port('request', 4)],
          sharedInputPorts: [Logic.port('data', 4)],
        );

  @override
  _EndpointPair clone() => _EndpointPair();
}

class _EndpointProvider extends Module {
  _EndpointProvider(
    PairProvider<_EndpointPair> endpoint, {
    required bool useAddFrom,
  }) : super(
          definitionName:
              useAddFrom ? 'EndpointProviderFrom' : 'EndpointProviderPorts',
        ) {
    final pair = useAddFrom
        ? addPairProviderFrom(_EndpointPair(), endpoint)
        : addPairProviderPorts(endpoint);
    pair.request <= pair.data + 1;
  }
}

class _EndpointConsumer extends Module {
  _EndpointConsumer(
    PairConsumer<_EndpointPair> endpoint, {
    required bool useAddFrom,
  }) : super(
          definitionName:
              useAddFrom ? 'EndpointConsumerFrom' : 'EndpointConsumerPorts',
        ) {
    final pair = useAddFrom
        ? addPairConsumerFrom(_EndpointPair(), endpoint)
        : addPairConsumerPorts(endpoint);
    pair.response <= pair.request + 1;
  }
}

class _EndpointTop extends Module {
  Logic get response => output('response');

  _EndpointTop(
    Logic data, {
    required bool useAddFrom,
  }) : super(
          definitionName: useAddFrom ? 'EndpointTopFrom' : 'EndpointTopPorts',
        ) {
    data = addInput('data', data, width: 4);
    final response = addOutput('response', width: 4);
    final pair = _EndpointPair();
    pair.data <= data;

    final (provider, consumer) = pair.split();
    _EndpointProvider(provider, useAddFrom: useAddFrom);
    _EndpointConsumer(consumer, useAddFrom: useAddFrom);

    response <= pair.response;
  }
}

void main() {
  tearDown(() async {
    await Simulator.reset();
  });

  test('simple pair interface', () async {
    final mod = SimpleTop(Logic());
    await mod.build();

    // Make sure the port uniquification went through:
    final sv = mod.dumpSystemVerilog();
    expect(sv, contains('input logic simple_clk'));
  });

  test('cloned pair interface connects with uniquified ports', () async {
    String legacyPrefix(String original) => 'legacy_$original';
    final source = PairInterface(
      portsFromConsumer: [Logic(name: 'response')],
      portsFromProvider: [Logic(name: 'request')],
      // Exercise the deprecated callback during the compatibility window.
      // ignore: deprecated_member_use_from_same_package
      modify: legacyPrefix,
    );
    final destination = source.clone();
    // Exercise the deprecated clone constructor for compatibility.
    // ignore: deprecated_member_use_from_same_package
    final legacyDestination = PairInterface.clone(source);
    final module = _PairHarness();

    // Verify that cloning preserves the deprecated callback for consumers.
    // ignore: deprecated_member_use_from_same_package
    expect(destination.modify, same(legacyPrefix));
    // Verify that the deprecated constructor also preserves the callback.
    // ignore: deprecated_member_use_from_same_package
    expect(legacyDestination.modify, same(legacyPrefix));
    expect(
      legacyDestination.ports.keys,
      unorderedEquals(['response', 'request']),
    );
    destination.pairConnectIO(
      module,
      source,
      PairRole.provider,
      uniquify: (original) => 'outer_$original',
    );
    await module.build();

    expect(module.inputs.keys, ['outer_legacy_response']);
    expect(module.outputs.keys, ['outer_legacy_request']);
  });

  test('split preserves the interface type for each endpoint', () {
    final pair = _EndpointPair();
    final (provider, consumer) = pair.split();

    expect(provider, isA<PairProvider<_EndpointPair>>());
    expect(consumer, isA<PairConsumer<_EndpointPair>>());
    expect(provider.interface, same(pair));
    expect(consumer.interface, same(pair));
  });

  for (final useAddFrom in [false, true]) {
    test(
        'typed endpoints connect the roles through hierarchy '
        'with useAddFrom: $useAddFrom', () async {
      final dut = _EndpointTop(Logic(width: 4), useAddFrom: useAddFrom);
      await dut.build();

      expect(dut.inputs.keys, contains('data'));
      expect(dut.outputs.keys, contains('response'));

      final sv = dut.dumpSystemVerilog();
      expect(
        sv,
        contains(
          useAddFrom
              ? 'module EndpointProviderFrom'
              : 'module EndpointProviderPorts',
        ),
      );
      expect(
        sv,
        contains(
          useAddFrom
              ? 'module EndpointConsumerFrom'
              : 'module EndpointConsumerPorts',
        ),
      );

      final vectors = [
        Vector({'data': 0}, {'response': 2}),
        Vector({'data': 5}, {'response': 7}),
        Vector({'data': 15}, {'response': 1}),
      ];
      await SimCompare.checkFunctionalVector(dut, vectors);
      SimCompare.checkIverilogVector(dut, vectors);
    });
  }

  test('clone preserves typed arrays through pair interface ports', () async {
    final samples = TypedLogicArray<_PairSample, _PairValue>(
      [2, 2],
      _PairSample.new,
      valueCodec: _pairValueCodec,
      dimensionNames: const ['row_', 'column_'],
      name: 'samples',
    );
    final source = PairInterface(portsFromProvider: [samples]);
    final clone = source.clone();
    final clonedSamples =
        clone.port('samples') as TypedLogicArray<_PairSample, _PairValue>;

    expect(clonedSamples, isNot(same(samples)));
    expect(clonedSamples.dimensions, [2, 2]);
    expect(clonedSamples.arrayElements, everyElement(isA<_PairSample>()));
    expect(clonedSamples.at([1, 1]).high.width, 2);
    expect(identical(clonedSamples.valueCodec, _pairValueCodec), isTrue);
    expect(clonedSamples.value, isA<TypedLogicValueArray<_PairValue>>());

    final module = _TypedPairConsumer(source);
    await module.build();

    expect(module.samples.dimensions, [2, 2]);
    expect(module.samples.at([1, 1]), isA<_PairSample>());
    expect(module.samples.at([1, 1]).high.width, 2);
    expect(identical(module.samples.valueCodec, _pairValueCodec), isTrue);
    expect(module.samples.value, isA<TypedLogicValueArray<_PairValue>>());

    final vectors = [
      Vector({'samples': 0xabc}, {'selected': 5}),
      Vector({'samples': 0xe00}, {'selected': 7}),
    ];
    await SimCompare.checkFunctionalVector(module, vectors);
    SimCompare.checkIverilogVector(module, vectors);
  });

  group('drive and receive other', () {
    Future<void> testDriveAndReceive(
        {required bool useConditional, required bool useConnectApi}) async {
      final mod = PassthroughPairIntfModule(
        SimpleInterface(),
        SimpleInterface(),
        useConditional: useConditional,
        useConnectApi: useConnectApi,
      );
      await mod.build();

      final vectors = [
        Vector({
          'simple_req_1': 1,
          'simple_rsp_2': 1,
          'simple_io_1': 1,
          'simple_io_arr_2': 2
        }, {
          'simple_req_2': 1,
          'simple_rsp_1': 1,
          'simple_io_2': 1,
          'simple_io_arr_1': 2
        }),
        Vector({
          'simple_req_1': 0,
          'simple_rsp_2': 1,
          'simple_io_1': 0,
          'simple_io_arr_2': 5
        }, {
          'simple_req_2': 0,
          'simple_rsp_1': 1,
          'simple_io_2': 0,
          'simple_io_arr_1': 5
        }),
        Vector({'simple_req_1': 1, 'simple_rsp_2': 0},
            {'simple_req_2': 1, 'simple_rsp_1': 0}),
      ];

      await SimCompare.checkFunctionalVector(mod, vectors);
      SimCompare.checkIverilogVector(mod, vectors);
    }

    for (final useConditional in [false, true]) {
      for (final useConnectApi in [false, true]) {
        test(
            'with useConnectApi: $useConnectApi, '
            'with useConditional: $useConditional', () async {
          await testDriveAndReceive(
            useConditional: useConditional,
            useConnectApi: useConnectApi,
          );
        });
      }
    }
  });

  group('sub-interface drive and receive other', () {
    for (final useConditional in [false, true]) {
      test('with useConditional: $useConditional', () async {
        final mod = SubInterfaceTestModule(
          HierarchicalInterface(),
          HierarchicalInterface(),
          useConditional: useConditional,
        );
        await mod.build();

        final vectors = [
          Vector({
            'intf1_main_req': 0x01,
            'intf2_main_rsp': 0x12,
            'intf1_sub1_sub_req': 0x23,
            'intf2_sub1_sub_rsp': 0x34,
            'intf1_sub2_sub_rsp': 0x45,
            'intf2_sub2_sub_req': 0x56
          }, {
            'intf2_main_req': 0x01,
            'intf1_main_rsp': 0x12,
            'intf2_sub1_sub_req': 0x23,
            'intf1_sub1_sub_rsp': 0x34,
            'intf2_sub2_sub_rsp': 0x45,
            'intf1_sub2_sub_req': 0x56
          }),
        ];

        await SimCompare.checkFunctionalVector(mod, vectors);
        SimCompare.checkIverilogVector(mod, vectors);
      });
    }
  });

  test('hierarchical interface creation and access', () {
    final intf = HierarchicalInterface();

    // Test that sub-interfaces were created properly
    expect(intf.subInterfaces.containsKey('sub1'), isTrue);
    expect(intf.subInterfaces.containsKey('sub2'), isTrue);
    expect(intf.subInterfaces.length, equals(2));

    // Test access to sub-interface ports
    expect(intf.sub1.subReq.width, equals(8));
    expect(intf.sub1.subRsp.width, equals(8));
    expect(intf.sub2.subReq.width, equals(8));
    expect(intf.sub2.subRsp.width, equals(8));
  });

  test('sub-interface missing error handling', () {
    expect(
      () => HierarchicalInterface().driveOther(
          HierarchicalInterface(excludeSubInterfaces: true),
          {PairDirection.fromProvider}),
      throwsA(isA<InterfaceTypeException>()),
    );
    expect(
      () => HierarchicalInterface().receiveOther(
          HierarchicalInterface(excludeSubInterfaces: true),
          {PairDirection.fromConsumer}),
      throwsA(isA<InterfaceTypeException>()),
    );
    expect(
      () => HierarchicalInterface().conditionalDriveOther(
          HierarchicalInterface(excludeSubInterfaces: true),
          {PairDirection.fromProvider}),
      throwsA(isA<InterfaceTypeException>()),
    );
    expect(
      () => HierarchicalInterface().conditionalReceiveOther(
          HierarchicalInterface(excludeSubInterfaces: true),
          {PairDirection.fromConsumer}),
      throwsA(isA<InterfaceTypeException>()),
    );
  });

  test('duplicate sub-interface names are rejected', () {
    final interface = RegistrationInterface()..addSubInterfaceForTest('sub');

    expect(
      () => interface.addSubInterfaceForTest('sub'),
      throwsA(isA<InterfaceNameException>()),
    );
  });
}
