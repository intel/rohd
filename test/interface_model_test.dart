// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// interface_model_test.dart
// Unit tests for interface model helpers and interface-specific exceptions.
//
// 2026 July 17
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:test/test.dart';

enum _PortTag { input, output }

void main() {
  group('Interface model helpers', () {
    test('looks up, filters, and clones tagged ports', () {
      final interface = _TestInterface();

      expect(interface.ports.keys, ['source', 'result']);
      expect(interface.port('source'), same(interface.tryPort('source')));
      expect(interface.tryPort('missing'), isNull);
      expect(
        () => interface.port('missing'),
        throwsA(isA<PortDoesNotExistException>()),
      );
      expect(interface.getPorts({_PortTag.input}).keys, ['source']);
      expect(interface.getPorts({_PortTag.output}).keys, ['result']);
      expect(interface.getPorts().keys, ['source', 'result']);

      final clone = interface.clone();
      expect(clone, isA<_TestInterface>());
      expect(clone.port('source'), isNot(same(interface.port('source'))));
      expect(clone.port('source').width, 4);
      expect(
        () => clone.ports['extra'] = Logic(),
        throwsUnsupportedError,
      );
    });

    test('PairInterface clones all tagged port kinds', () {
      final interface = PairInterface(
        portsFromConsumer: [Logic.port('response')],
        portsFromProvider: [LogicArray.port('request')],
        sharedInputPorts: [Logic.port('clock')],
        commonInOutPorts: [
          LogicNet.port('io'),
          LogicArray.netPort('io_array'),
        ],
      );

      final clone = interface.clone();

      expect(
        clone.getPorts({PairDirection.fromConsumer}).keys,
        ['response'],
      );
      expect(
        clone.getPorts({PairDirection.fromProvider})['request'],
        isA<LogicArray>(),
      );
      expect(clone.getPorts({PairDirection.sharedInputs}).keys, ['clock']);
      expect(
          clone.getPorts({PairDirection.commonInOuts})['io'], isA<LogicNet>());
      expect(
        clone.getPorts({PairDirection.commonInOuts})['io_array'],
        isA<LogicArray>(),
      );
    });

    test('base Interface clone copies tagged ports', () {
      final interface = _DefaultCloneInterface();

      final clone = interface.cloneBase();

      expect(clone, isA<Interface<_PortTag>>());
      expect(clone.port('source'), isNot(same(interface.port('source'))));
      expect(clone.port('source').width, 4);
      expect(clone.getPorts({_PortTag.input}).keys, ['source']);
      expect(clone.getPorts({_PortTag.output}).keys, ['result']);
    });
  });

  group('Interface exceptions', () {
    test('rejects duplicate port names', () {
      expect(
        _DuplicatePortInterface.new,
        throwsA(isA<DuplicatePortNameException>()),
      );
    });

    test('reports invalid sub-interface names', () {
      final interface = _HierarchicalTestPairInterface();

      expect(
        () => interface.addChild('not a valid name'),
        throwsA(isA<InterfaceNameException>()),
      );
      expect(
        InterfaceNameException('bad name', 'not sanitary').message,
        'Interface name "bad name" is invalid: not sanitary',
      );
    });

    test('rejects a non-pair source for a hierarchical pair interface', () {
      final interface = _HierarchicalTestPairInterface()..addChild('child');

      expect(
        () => interface.connectIO(_EmptyModule(), Interface<PairDirection>()),
        throwsA(isA<InterfaceTypeException>()),
      );
      expect(
        InterfaceTypeException(interface, 'wrong type').message,
        contains('cannot be used in this context: wrong type'),
      );
    });

    test('reports missing sub-interface on connectIO', () {
      final interface = _HierarchicalTestPairInterface()..addChild('child');

      expect(
        () => interface.connectIO(
          _EmptyModule(),
          _HierarchicalTestPairInterface(),
        ),
        throwsA(isA<InterfaceTypeException>()),
      );
    });
  });
}

class _DefaultCloneInterface extends Interface<_PortTag> {
  _DefaultCloneInterface() {
    setPorts([Logic.port('source', 4)], {_PortTag.input});
    setPorts([Logic.port('result', 8)], {_PortTag.output});
  }

  Interface<_PortTag> cloneBase() => super.clone();

  @override
  _DefaultCloneInterface clone() => _DefaultCloneInterface();
}

class _TestInterface extends Interface<_PortTag> {
  _TestInterface() {
    setPorts([Logic.port('source', 4)], {_PortTag.input});
    setPorts([Logic.port('result', 4)], {_PortTag.output});
  }

  @override
  _TestInterface clone() => _TestInterface();
}

class _DuplicatePortInterface extends Interface<_PortTag> {
  _DuplicatePortInterface() {
    setPorts([Logic.port('same')], {_PortTag.input});
    setPorts([Logic.port('same')], {_PortTag.output});
  }

  @override
  _DuplicatePortInterface clone() => _DuplicatePortInterface();
}

class _HierarchicalTestPairInterface extends PairInterface {
  void addChild(String name) => addSubInterface(name, PairInterface());

  @override
  _HierarchicalTestPairInterface clone() => _HierarchicalTestPairInterface();
}

class _EmptyModule extends Module {}
