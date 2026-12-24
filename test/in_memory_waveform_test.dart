// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// in_memory_waveform_test.dart
// Tests VCD waveform capture without filesystem output.
//
// 2026 November
// Author: Desmond Kirkpatrick <desmond.kirkpatrick@intel.com>

import 'dart:convert';

import 'package:rohd/rohd.dart';
import 'package:rohd/src/utilities/vcd_parser.dart';
import 'package:test/test.dart';

class _InMemoryWaveformModule extends Module {
  _InMemoryWaveformModule(Logic data) {
    data = addInput('data', data, width: data.width);
    addOutput('out', width: data.width) <= data;
  }
}

void main() {
  tearDown(() async {
    await Simulator.reset();
    ModuleServices.instance.reset();
  });

  test('retains VCD output without filesystem writes', () async {
    final data = Logic(name: 'data');
    final module = _InMemoryWaveformModule(data);
    await module.build();

    final waveform = WaveformService(
      module,
      register: false,
    );

    data.inject(1);
    Simulator.registerAction(10, () => data.put(0));
    await Simulator.run();

    final output = waveform.inMemoryOutput;
    expect(output, isNotNull);
    expect(output, contains(r'$enddefinitions $end'));
    expect(output, contains('#10'));

    final artifact = waveform.artifacts.single;
    final artifactOutput = await utf8.decoder.bind(artifact.openRead()).join();
    expect(artifactOutput, equals(output));
  });

  for (final width in [1, 8, 32, 63, 64, 65, 128]) {
    test('captures compact VCD values at width $width', () async {
      final data = Logic(name: 'data', width: width);
      final module = _InMemoryWaveformModule(data);
      await module.build();

      final highBit = LogicValue.ofBigInt(BigInt.one << (width - 1), width);
      final one = LogicValue.ofBigInt(BigInt.one, width);
      final zero = LogicValue.ofBigInt(BigInt.zero, width);
      final ones =
          LogicValue.ofBigInt((BigInt.one << width) - BigInt.one, width);
      final unknown = LogicValue.ofString(
        width == 1 ? 'x' : '10xz'.padLeft(width, '0'),
      );
      final floating = LogicValue.ofString('z' * width);
      data.put(highBit);
      final waveform = WaveformService(module, register: false);

      Simulator.registerAction(10, () => data.put(one));
      Simulator.registerAction(20, () => data.put(zero));
      Simulator.registerAction(30, () => data.put(ones));
      Simulator.registerAction(40, () => data.put(unknown));
      Simulator.registerAction(50, () => data.put(floating));
      await Simulator.run();

      final output = waveform.inMemoryOutput!;
      for (final (time, value) in [
        (0, highBit),
        (10, one),
        (20, zero),
        (30, ones),
        (40, unknown),
        (50, floating),
      ]) {
        expect(VcdParser.confirmValue(output, 'data', time, value), isTrue);
      }

      if (width > 1) {
        final marker = RegExp(r'\$var wire \d+ (\S+) data \$end')
            .firstMatch(output)!
            .group(1)!;
        expect(output, contains('\nb1 $marker\n'));
        expect(output, contains('\nb0 $marker\n'));
        expect(
          output,
          contains('\nb${unknown.toString(includeWidth: false)} $marker\n'),
        );
        expect(output, contains('\nb${'z' * width} $marker\n'));
      }
    });
  }

  test('window-entry snapshot uses compact VCD values', () async {
    final data = Logic(name: 'data', width: 64);
    final module = _InMemoryWaveformModule(data);
    await module.build();
    data.put(0);
    final waveform = WaveformService(
      module,
      startTime: 10,
      signalFilter: (signal) => signal.name == 'data',
      register: false,
    );

    Simulator.registerAction(5, () => data.put(1));
    Simulator.registerAction(10, () {});
    await Simulator.run();

    final output = waveform.inMemoryOutput!;
    final marker = RegExp(r'\$var wire \d+ (\S+) data \$end')
        .firstMatch(output)!
        .group(1)!;
    expect(output, contains('#10\nb1 $marker\n'));
    expect(
      VcdParser.confirmValue(output, 'data', 10, LogicValue.ofInt(1, 64)),
      isTrue,
    );
  });
}
