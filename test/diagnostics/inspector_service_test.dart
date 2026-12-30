// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// inspector_service_test.dart
// Unit tests for the module-tree diagnostics payload consumed by DevTools.
//
// 2026 July 17
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:convert';

import 'package:rohd/rohd.dart';
import 'package:rohd/src/diagnostics/inspector_service.dart';
import 'package:test/test.dart';

void main() {
  tearDown(() async {
    await Simulator.reset();
    ModuleServices.instance.reset();
    WaveformDataService.instance.clear();
  });

  group('ModuleTree.hierarchyJson', () {
    test('reports a failure payload before a root module is built', () {
      ModuleServices.instance.reset();

      final payload =
          jsonDecode(ModuleTree.instance.hierarchyJson) as Map<String, dynamic>;

      expect(payload, {
        'status': 'fail',
        'reason': 'module not yet build',
      });
    });

    test('serializes the built hierarchy consumed by DevTools', () async {
      final top = _DiagnosticTop(Logic(width: 4));
      await top.build();

      final payload =
          jsonDecode(ModuleTree.instance.hierarchyJson) as Map<String, dynamic>;
      final inputs = payload['inputs'] as Map<String, dynamic>;
      final outputs = payload['outputs'] as Map<String, dynamic>;
      final subModules = payload['subModules'] as List<dynamic>;
      final child = subModules.single as Map<String, dynamic>;

      expect(payload['name'], 'top');
      expect(inputs['a'], {
        'name': 'a',
        'width': 4,
        'value': isA<String>(),
      });
      expect(outputs['y'], {
        'name': 'y',
        'width': 4,
        'value': isA<String>(),
      });
      expect(child['name'], 'child');
      expect(
        ((child['inputs'] as Map<String, dynamic>)['a']
            as Map<String, dynamic>)['width'],
        4,
      );
      expect(
        ((child['outputs'] as Map<String, dynamic>)['y']
            as Map<String, dynamic>)['width'],
        4,
      );
      expect(child['subModules'], isEmpty);
    });
  });

  group('design session protocol', () {
    // Drive the same real in-process session through transport and debugger
    // dispatch so both clients are required to preserve the protocol contract.
    test('dispatches every asynchronous and synchronous method', () async {
      final input = Logic(name: 'input', width: 4)..put(3);
      final top = _DiagnosticTop(input);
      await top.build();
      final netlist = NetlistService(top);
      WaveformDataService.init(top);

      final session =
          InProcessRohdDesignSession(netlist, epoch: const RohdDesignEpoch(7));
      final handler = RohdDesignSessionProtocolHandler(session);
      final root = session.hierarchy.root;
      final port = root.portByName('a')!;
      final rootHandle = <String, Object?>{
        'address': root.address!.toDotString(),
        'kind': 'cell'
      };
      final portHandle = <String, Object?>{
        'address': port.address!.toDotString(),
        'kind': 'port'
      };
      final waveform = WaveformDataService.instance;
      final signalId =
          waveform.debugGetAddressToIdMap()[port.address!.toDotString()]!;
      waveform.recordChange(signalId, 4, '0x3');

      final requests = <(String, Map<String, Object?>)>[
        (RohdDesignSessionProtocol.status, const <String, Object?>{}),
        (RohdDesignSessionProtocol.findCell, {'path': root.path()}),
        (RohdDesignSessionProtocol.findCell, {'path': 'missing'}),
        (RohdDesignSessionProtocol.findSignal, {'path': port.path()}),
        (RohdDesignSessionProtocol.findSignal, {'path': 'missing'}),
        (RohdDesignSessionProtocol.findPort, {'path': port.path()}),
        (RohdDesignSessionProtocol.findPort, {'path': 'missing'}),
        (
          RohdDesignSessionProtocol.completeCellPaths,
          {'prefix': root.name, 'limit': 10}
        ),
        (
          RohdDesignSessionProtocol.completeSignalPaths,
          {'prefix': root.name, 'limit': 10}
        ),
        (
          RohdDesignSessionProtocol.completePortPaths,
          {'prefix': root.name, 'limit': 10}
        ),
        (
          RohdDesignSessionProtocol.findCells,
          {'pattern': '.*', 'root': rootHandle, 'pageSize': 10}
        ),
        (
          RohdDesignSessionProtocol.findSignals,
          {'pattern': '.*', 'root': rootHandle, 'pageSize': 10}
        ),
        (
          RohdDesignSessionProtocol.findPorts,
          {'pattern': '.*', 'root': rootHandle, 'pageSize': 10}
        ),
        (
          RohdDesignSessionProtocol.findPorts,
          {'pattern': '.*', 'root': rootHandle, 'pageSize': 1}
        ),
        (RohdDesignSessionProtocol.fanin, {'signal': portHandle}),
        (RohdDesignSessionProtocol.fanout, {'signal': portHandle}),
        (
          RohdDesignSessionProtocol.getSignalValue,
          {'signal': portHandle, 'time': 4}
        ),
        (RohdDesignSessionProtocol.name, {'occurrence': rootHandle}),
        (RohdDesignSessionProtocol.name, {'occurrence': portHandle})
      ];

      for (final (method, parameters) in requests) {
        final asynchronous = await handler.call(method, parameters);
        final synchronous = handler.callSynchronously(method, parameters);
        expect(asynchronous['ok'], isTrue, reason: 'async $method');
        expect(synchronous['ok'], isTrue, reason: 'sync $method');
      }

      final status = await handler
          .call(RohdDesignSessionProtocol.status, const <String, Object?>{});
      final statusResult = status['result']! as Map<String, Object?>;
      expect(statusResult['epoch'], 7);
      expect(statusResult['capabilities'],
          contains(RohdDesignCapability.waveform.name));
      expect(RohdDesignSessionProtocol.methods, hasLength(14));

      expect(session.findSignalNow(''), isNull);
      expect(session.findPortNow(''), isNull);
      expect(
          session.completeCellPathsNow(root.definition!), isA<List<String>>());
      final firstPage = session.findPortsNow(
        '.*',
        options: const RohdQueryOptions(pageSize: 1),
      );
      expect(firstPage.items, hasLength(1));
      expect(firstPage.nextPageToken, isNotNull);
      expect(
        session
            .findPortsNow(
              '.*',
              options: RohdQueryOptions(
                pageSize: 1,
                pageToken: firstPage.nextPageToken,
              ),
            )
            .items,
        hasLength(1),
      );
      expect(
        () => session.findPortsNow(
          '.*',
          options: const RohdQueryOptions(pageSize: 0),
        ),
        throwsArgumentError,
      );
      expect(
        () => session.findPortsNow(
          '.*',
          options: const RohdQueryOptions(pageToken: 'bad'),
        ),
        throwsArgumentError,
      );
      expect(
        () => session.findPortsNow(
          '.*',
          options: const RohdQueryOptions(pageToken: '99'),
        ),
        throwsArgumentError,
      );
    });

    // Invalid transport values must remain data errors rather than exceptions.
    test('returns structured protocol argument errors', () async {
      final top = _DiagnosticTop(Logic(width: 4));
      await top.build();
      final session = InProcessRohdDesignSession(NetlistService(top));
      final handler = RohdDesignSessionProtocolHandler(session);
      final port = session.hierarchy.root.portByName('a')!;
      final portHandle = <String, Object?>{
        'address': port.address!.toDotString(),
        'kind': 'port'
      };
      final invalidRequests = <(String, Map<String, Object?>)>[
        ('unknown', const <String, Object?>{}),
        (RohdDesignSessionProtocol.findCell, {'path': ''}),
        (
          RohdDesignSessionProtocol.completeCellPaths,
          {'prefix': 'top', 'limit': 0}
        ),
        (
          RohdDesignSessionProtocol.completeCellPaths,
          {'prefix': 'top', 'limit': 101}
        ),
        (
          RohdDesignSessionProtocol.findCells,
          {'pattern': '.*', 'transparent': 'yes'}
        ),
        (
          RohdDesignSessionProtocol.findSignals,
          {'pattern': '.*', 'pageSize': 'many'}
        ),
        (RohdDesignSessionProtocol.findCells, {'pattern': '.*', 'pageSize': 0}),
        (
          RohdDesignSessionProtocol.findSignals,
          {'pattern': '.*', 'pageToken': '-1'}
        ),
        (
          RohdDesignSessionProtocol.findPorts,
          {'pattern': '.*', 'pageToken': 1}
        ),
        (
          RohdDesignSessionProtocol.name,
          {
            'occurrence': <String, Object?>{'address': 'bad', 'kind': 'cell'}
          }
        ),
        (
          RohdDesignSessionProtocol.name,
          {
            'occurrence': <String, Object?>{'address': '999', 'kind': 'cell'}
          }
        ),
        (
          RohdDesignSessionProtocol.name,
          {
            'occurrence': <String, Object?>{'address': '999', 'kind': 'signal'}
          }
        ),
        (
          RohdDesignSessionProtocol.name,
          {
            'occurrence': <String, Object?>{
              'address': port.address!.toDotString(),
              'kind': 'invalid'
            }
          }
        ),
        (
          RohdDesignSessionProtocol.name,
          {
            'occurrence': <String, Object?>{
              'address': port.address!.toDotString(),
              'kind': 'signal'
            }
          }
        ),
        (
          RohdDesignSessionProtocol.getSignalValue,
          {'signal': portHandle, 'time': -1}
        )
      ];

      for (final (method, parameters) in invalidRequests) {
        final asynchronous = await handler.call(method, parameters);
        final synchronous = handler.callSynchronously(method, parameters);
        expect((asynchronous['error']! as Map)['code'], 'invalidArgument');
        expect((synchronous['error']! as Map)['code'], 'invalidArgument');
      }

      final asynchronous = await handler.call(
        RohdDesignSessionProtocol.getSignalValue,
        {'signal': portHandle},
      );
      final synchronous = handler.callSynchronously(
        RohdDesignSessionProtocol.getSignalValue,
        {'signal': portHandle},
      );
      expect((asynchronous['error']! as Map)['code'], 'failedPrecondition');
      expect((synchronous['error']! as Map)['code'], 'failedPrecondition');
    });
  });
}

class _DiagnosticTop extends Module {
  _DiagnosticTop(Logic a) : super(name: 'top') {
    a = addInput('a', a, width: a.width);
    final y = addOutput('y', width: a.width);
    y <= _DiagnosticChild(a).y;
  }
}

class _DiagnosticChild extends Module {
  Logic get y => output('y');

  _DiagnosticChild(Logic a) : super(name: 'child') {
    a = addInput('a', a, width: a.width);
    final y = addOutput('y', width: a.width);
    y <= a;
  }
}
