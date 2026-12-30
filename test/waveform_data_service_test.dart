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
import 'package:rohd_hierarchy/rohd_hierarchy.dart';
import 'package:test/test.dart';

class _WaveformDataServiceModule extends Module {
  _WaveformDataServiceModule(Logic data) {
    data = addInput('data', data, width: data.width);
    addOutput('result', width: data.width) <= ~data;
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
  // Exercise validation and listener ownership independently of file dumping.
  test('validates addresses and owns recording listeners', () async {
    final service = WaveformDataService.instance;
    final uninitialized =
        jsonDecode(service.structureJSON) as Map<String, dynamic>;
    expect(uninitialized['status'], 'fail');
    expect(
        () => service.valueAtAddress(OccurrenceAddress.root), throwsStateError);

    final input = Logic(name: 'input', width: 4)..put(3);
    final module = _WaveformDataServiceModule(input);
    await module.build();
    WaveformDataService.init(module);

    final signalId =
        service.signalAddressMap.keys.firstWhere((id) => id.endsWith('/data'));
    final address =
        OccurrenceAddress.fromDotString(service.signalAddressMap[signalId]!);
    expect(service.valueAtAddress(address).value, '0x3');
    expect(
        () => service.valueAtAddress(address, time: -1), throwsArgumentError);
    expect(() => service.valueAtAddress(OccurrenceAddress.fromDotString('999')),
        throwsStateError);

    expect(service.startRecording(), isTrue);
    expect(service.startRecording(), isFalse);
    expect(service.isRecording, isTrue);
    expect(service.debugGetSignalLogicMap()[signalId], isNotNull);
    expect(service.debugGetAddressToIdMap()[address.toDotString()], signalId);
    service
      ..stopRecording()
      ..stopRecording();
    expect(service.isRecording, isFalse);
  });

  // Use deterministic manual samples to cover every in-memory query shape.
  test('serves full and compact in-memory waveform queries', () async {
    final input = Logic(name: 'input', width: 4)..put(3);
    final module = _WaveformDataServiceModule(input);
    await module.build();
    WaveformDataService.init(module);

    final service = WaveformDataService.instance;
    final signalId =
        service.signalAddressMap.keys.firstWhere((id) => id.endsWith('/data'));
    final address = service.signalAddressMap[signalId]!;
    service
      ..recordChange(signalId, 10, '0xA')
      ..recordChange(signalId, 10, '0xB')
      ..recordChange(signalId, 20, '0xC')
      ..recordChange('orphan', 12, '1')
      ..recordLogicChange(Logic(), 30);

    expect(service.currentTime, 20);
    expect(service.totalValueChanges, 3);
    expect(
        service
            .valueAtAddress(OccurrenceAddress.fromDotString(address), time: 5)
            .value,
        'x');
    final sampled = service
        .valueAtAddress(OccurrenceAddress.fromDotString(address), time: 15);
    expect(sampled.value, '0xB');
    expect(sampled.sampleTime, 10);

    final structure = jsonDecode(service.structureJSON) as Map<String, dynamic>;
    expect(structure['modules'], isNotEmpty);
    expect(jsonDecode(service.signalIdsJSON), contains(signalId));
    expect(jsonDecode(service.signalMetadataJSON), isNotEmpty);

    final waveformsJson =
        service.getWaveformsJSON(jsonEncode([signalId, 'missing']), 10, -1);
    final waveforms = jsonDecode(waveformsJson) as List<dynamic>;
    expect((waveforms.first as Map<String, dynamic>)['data'], hasLength(2));
    expect((waveforms.last as Map<String, dynamic>)['data'], isEmpty);

    final since =
        jsonDecode(service.getDataSinceJSON(jsonEncode([signalId]), 20))
            as List<dynamic>;
    final sinceData =
        (since.single as Map<String, dynamic>)['data'] as List<dynamic>;
    expect(sinceData, hasLength(1));
    final timepoints = jsonDecode(service.getDataWithTimepointsJSON(
        jsonEncode({signalId: '10', 'orphan': 0}))) as List<dynamic>;
    expect((timepoints.first as Map<String, dynamic>)['data'], hasLength(1));

    final snapshot =
        jsonDecode(service.getSnapshotJSON(15)) as Map<String, dynamic>;
    final snapshotSignals = snapshot['signals'] as Map<String, dynamic>;
    expect((snapshotSignals[signalId] as Map<String, dynamic>)['value'], '0xB');
    expect(
        (snapshotSignals['orphan'] as Map<String, dynamic>)['name'], 'orphan');

    final dictionary =
        jsonDecode(service.getSignalDictionaryJSON()) as Map<String, dynamic>;
    expect(dictionary['signals'], isNotEmpty);
    final compactSnapshot =
        jsonDecode(service.getSnapshotCompactJSON(15)) as Map<String, dynamic>;
    expect((compactSnapshot['v'] as Map<String, dynamic>)[address], '0xB');

    final compact = jsonDecode(service.getWaveformsCompactJSON(
        jsonEncode([address, '999']), 10, -1)) as List<dynamic>;
    expect(compact, hasLength(1));
    expect((compact.single as Map<String, dynamic>)['d'], hasLength(2));
    final compactTimepoints = jsonDecode(
        service.getDataWithTimepointsCompactJSON(
            jsonEncode({address: '10', '999': 0}))) as List<dynamic>;
    expect(compactTimepoints, hasLength(1));
    expect(
        (compactTimepoints.single as Map<String, dynamic>)['d'], hasLength(1));
    expect(service.debugGetSignalData()[signalId], hasLength(2));
  });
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
