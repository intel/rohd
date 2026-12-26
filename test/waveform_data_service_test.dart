// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// waveform_data_service_test.dart
// Tests for the in-memory DevTools waveform data service.
//
// 2026 November 6
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:rohd/rohd.dart';
import 'package:test/test.dart';

class _WaveformDataServiceModule extends Module {
  _WaveformDataServiceModule(Logic data) {
    data = addInput('data', data);
    addOutput('result') <= ~data;
  }
}

/// Inverts its input; instantiated twice under one name.
class _SameNamedChild extends Module {
  _SameNamedChild(Logic a) : super(name: 'child') {
    a = addInput('a', a);
    addOutput('y') <= ~a & Const(1);
  }
}

class _SameNamedChildrenModule extends Module {
  _SameNamedChildrenModule(Logic a, Logic b) {
    a = addInput('a', a);
    b = addInput('b', b);
    addOutput('ya') <= _SameNamedChild(a).output('y');
    addOutput('yb') <= _SameNamedChild(b).output('y');
  }
}

void main() {
  tearDown(() async {
    await Simulator.reset();
    WaveformDataService.instance.clear();
  });

  test('initializes and records waveform data without VM extensions', () async {
    final input = Logic(name: 'input');
    final module = _WaveformDataServiceModule(input);
    await module.build();

    WaveformDataService.init(module);
    expect(WaveformDataService.instance.startRecording(), isTrue);

    input.inject(1);
    await Simulator.tick();

    final snapshot = jsonDecode(
      WaveformDataService.instance.getSnapshotJSON(Simulator.time),
    ) as Map<String, dynamic>;
    expect(WaveformDataService.instance.isInitialized, isTrue);
    expect(snapshot['signals'], isNotEmpty);
  });

  // Two sibling submodules share a name and are driven differently, so each
  // child's output must keep its own ID and history in the debugger data.
  for (final format in WaveOutputFormat.values) {
    test('same-named submodules keep separate signals in ${format.name}',
        // writes the waveform file
        testOn: 'vm', () async {
      final a = Logic(name: 'a');
      final b = Logic(name: 'b');
      final module = _SameNamedChildrenModule(a, b);
      await module.build();
      a.put(0);
      b.put(0);

      Directory('tmp_test').createSync(recursive: true);
      final path = 'tmp_test/same_named_children.${format.fileExtension}';
      WaveformService.fromOutputPath(module,
          outputPath: path,
          format: format,
          register: false,
          enableDevToolsStreaming: true);

      // Record every tracked signal's actual value at each time.
      final data = WaveformDataService.instance;
      final valuesAt = <int, Map<String, LogicValue>>{};
      void sample() => valuesAt[Simulator.time] = {
            for (final MapEntry(key: id, value: logic)
                in data.debugGetSignalLogicMap().entries)
              id: logic.value,
          };
      sample();
      Simulator.registerAction(10, () => a.put(1));
      Simulator.registerAction(20, () => b.put(1));
      Simulator.registerAction(30, () {});
      for (final time in [10, 20, 30]) {
        Simulator.registerAction(time, () {
          unawaited(Simulator.postTick.first.then((_) => sample()));
        });
      }
      await Simulator.run();

      final children = module.subModules.whereType<_SameNamedChild>().toList();
      final ids = [
        for (final child in children)
          data
              .debugGetSignalLogicMap()
              .entries
              .singleWhere((entry) => identical(entry.value, child.output('y')))
              .key,
      ];
      expect(ids.toSet(), hasLength(2), reason: '$ids');

      for (final (id, expected) in [
        (ids[0], {0: '1', 10: '0', 20: '0', 30: '0'}),
        (ids[1], {0: '1', 10: '1', 20: '0', 30: '0'}),
      ]) {
        for (final MapEntry(key: time, :value) in expected.entries) {
          final snapshot =
              jsonDecode(data.getSnapshotJSON(time)) as Map<String, dynamic>;
          final signals = snapshot['signals'] as Map<String, dynamic>;
          expect((signals[id] as Map)['value'], value, reason: '$id at $time');
        }
      }

      // Every tracked signal, including constants and ports of inline gates
      // that the waveform itself omits, reports its actual value.
      final logics = data.debugGetSignalLogicMap();
      expect(logics.values.whereType<Const>(), isNotEmpty);
      for (final time in [0, 10, 20, 30]) {
        final snapshot =
            jsonDecode(data.getSnapshotJSON(time)) as Map<String, dynamic>;
        final signals = snapshot['signals'] as Map<String, dynamic>;
        for (final MapEntry(key: id, value: logic) in logics.entries) {
          expect(signals[id], isNotNull, reason: '$id at $time');
          final shown = (signals[id] as Map)['value'] as String;
          expect(_readings(shown, logic.width), contains(valuesAt[time]![id]),
              reason: '$id at $time showed $shown');
        }
      }

      File(path).deleteSync();
    });
  }
}

/// The values a debugger string can denote: valid multi-bit values are shown
/// in hexadecimal and others as bits, so a string such as `0x0` is ambiguous.
List<LogicValue> _readings(String shown, int width) => [
      if (shown.startsWith('0x') &&
          RegExp(r'^[0-9A-F]+$').hasMatch(shown.substring(2)))
        LogicValue.ofBigInt(BigInt.parse(shown.substring(2), radix: 16), width),
      if (RegExp(r'^[01xz]+$').hasMatch(shown) && shown.length <= width)
        LogicValue.ofString(shown.padLeft(width, shown[0])),
    ];
