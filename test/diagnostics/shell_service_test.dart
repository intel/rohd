// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// shell_service_test.dart
// Tests cached design command shell invalidation.
//
// 2026 October
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

@TestOn('vm')
library;

import 'dart:convert';

import 'package:rohd/rohd.dart';
import 'package:test/test.dart';

class _OldDesign extends Module {
  _OldDesign() : super(name: 'old_design') {
    final oldSignal = addInput('old_signal', Logic());
    addOutput('out') <= ~oldSignal;
  }
}

class _NewDesign extends Module {
  _NewDesign() : super(name: 'new_design') {
    final newSignal = addInput('new_signal', Logic());
    addOutput('out') <= ~newSignal;
  }
}

Map<String, Object?> _decodeResponse(String response) =>
    Map<String, Object?>.from(jsonDecode(response) as Map);

void main() {
  tearDown(() async {
    await Simulator.reset();
    ModuleServices.instance.reset();
    WaveformDataService.instance.clear();
  });

  test('invalidates command sessions when the netlist changes or disappears',
      () async {
    final oldDesign = _OldDesign();
    await oldDesign.build();
    NetlistService(oldDesign);

    const sessionId = 'shell-service-netlist-invalidation';
    final assignment = _decodeResponse(
      RohdShellService.executeDesignCommandNow(
        sessionId,
        'let old = find-ports .*',
      ),
    );
    expect(assignment['ok'], isTrue);
    expect(
      _decodeResponse(
        RohdShellService.completeDesignCommandNow(sessionId, r'$', 1),
      )['items'],
      [r'$old'],
    );

    final newDesign = _NewDesign();
    await newDesign.build();
    NetlistService(newDesign);

    expect(
      _decodeResponse(
        RohdShellService.completeDesignCommandNow(sessionId, r'$', 1),
      )['items'],
      isEmpty,
    );
    final newSignal = _decodeResponse(
      RohdShellService.executeDesignCommandNow(sessionId, 'find-ports .*'),
    );
    expect(newSignal['result'], isA<Map<Object?, Object?>>());
    expect(
      _decodeResponse(
        RohdShellService.executeDesignCommandNow(sessionId, r'$old'),
      )['error'],
      isA<Map<Object?, Object?>>(),
    );

    ModuleServices.instance.reset();
    expect(
      _decodeResponse(
        RohdShellService.completeDesignCommandNow(sessionId, r'$', 1),
      )['error'],
      isA<Map<Object?, Object?>>(),
    );

    final replacement = _NewDesign();
    await replacement.build();
    NetlistService(replacement);
    expect(
      _decodeResponse(
        RohdShellService.executeDesignCommandNow(sessionId, r'$old'),
      )['error'],
      isA<Map<Object?, Object?>>(),
    );
  });

  test('executes command aliases, traversal, values, and completions',
      () async {
    final design = _OldDesign();
    await design.build();
    NetlistService(design);
    WaveformDataService.init(design);
    WaveformDataService.instance.recordLogicChange(
      design.input('old_signal'),
      0,
    );

    const sessionId = 'shell-service-command-workflow';
    RohdShellService.register();
    RohdShellService.register();
    Map<String, Object?> execute(String input) => _decodeResponse(
          RohdShellService.executeDesignCommandNow(sessionId, input),
        );
    List<Object?> complete(String input, int cursor) =>
        (_decodeResponse(RohdShellService.completeDesignCommandNow(
          sessionId,
          input,
          cursor,
        ))['items']! as List)
            .cast<Object?>();

    expect(execute('help')['commands'], isNotEmpty);
    expect(execute('status')['ok'], isTrue);
    expect(
      _decodeResponse(
        await RohdShellService.executeDesignSession('status', '{}'),
      )['ok'],
      isTrue,
    );
    expect(execute('let root = find-cell old_design')['alias'], 'root');
    expect(execute('let ports = find-ports .*')['alias'], 'ports');
    expect((execute(r'$ports')['result']! as Map)['items'], isNotEmpty);
    expect(execute(r'$ports.length')['result'], greaterThan(0));
    expect(execute(r'name $ports[0]')['ok'], isTrue);
    expect(execute(r'find-ports .* $root transparent')['ok'], isTrue);
    expect(execute(r'find-cells .* $root transparent')['ok'], isTrue);
    expect(execute(r'find-signals .* $root transparent')['ok'], isTrue);
    expect(execute(r'fanin $ports[0] transparent')['ok'], isTrue);
    expect(execute(r'fanout $ports[0] transparent')['ok'], isTrue);
    expect(execute(r'get-value $ports[0] 0')['ok'], isTrue);
    expect((execute(r'send $ports')['result']! as Map)['paths'], isNotEmpty);

    expect(complete('', 0), contains('status'));
    expect(complete('let result = ', 999), contains('find-ports'));
    expect(complete(r'$p', -1), isNotNull);
    expect(complete(r'$p', 2), contains(r'$ports'));
    expect(complete('find-ports t', 12), ['transparent']);
    expect(complete('find-cell old', 13), isA<List<Object?>>());
    expect(complete('find-signal old', 15), isA<List<Object?>>());
    expect(complete('find-port old', 13), isA<List<Object?>>());
  });

  test('returns structured errors for malformed design commands', () async {
    final design = _OldDesign();
    await design.build();
    NetlistService(design);

    const sessionId = 'shell-service-command-errors';
    Map<String, Object?> execute(String input) => _decodeResponse(
          RohdShellService.executeDesignCommandNow(sessionId, input),
        );

    expect(execute('let root = find-cell old_design')['ok'], isTrue);
    expect(execute('let ports = find-ports .*')['ok'], isTrue);
    for (final input in [
      '',
      'unknown',
      'status extra',
      'find-signal *',
      'find-ports',
      r'find-ports .* $root opaque',
      'fanin',
      r'fanin $ports[0] opaque',
      'get-value',
      r'get-value $ports[0] -1',
      'name not-an-alias',
      r'$missing',
      r'$root.length',
      r'$root[0]',
      r'$ports[999]',
      'let invalid = status',
      r'send $root',
    ]) {
      final response = execute(input);
      expect((response['error']! as Map)['code'], 'invalidArgument',
          reason: input);
    }

    expect(
      _decodeResponse(
          RohdShellService.executeDesignCommandNow('', 'status'))['ok'],
      isFalse,
    );
    expect(
      _decodeResponse(RohdShellService.executeDesignCommandNow(
        List.filled(201, 'x').join(),
        'status',
      ))['ok'],
      isFalse,
    );
    expect(
      _decodeResponse(
          RohdShellService.executeDesignSessionNow('status', '[]'))['ok'],
      isFalse,
    );
    expect(
      _decodeResponse(
          RohdShellService.executeDesignSessionNow('status', '{'))['ok'],
      isFalse,
    );
    ModuleServices.instance.reset();
    expect(
      _decodeResponse(
        await RohdShellService.executeDesignSession('status', '{}'),
      )['ok'],
      isFalse,
    );
  });
}
