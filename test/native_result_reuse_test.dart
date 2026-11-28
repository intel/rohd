// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// native_result_reuse_test.dart
// Tests that a check made in another simulator is made again only when
// something it depends on has changed.
//
// 2026 November 27
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

@TestOn('vm')
library;

import 'dart:io';

import 'package:rohd/rohd.dart';
import 'package:rohd/src/utilities/result_store.dart';
import 'package:rohd/src/utilities/simcompare.dart';
import 'package:test/test.dart';

class _Adder extends Module {
  _Adder(Logic a, Logic b, {int extra = 0})
      : super(name: 'adder', definitionName: 'ReuseAdder$extra') {
    a = addInput('a', a, width: a.width);
    b = addInput('b', b, width: b.width);
    addOutput('sum', width: a.width) <= a + b + extra;
  }
}

Future<Module> _adder({int extra = 0}) async {
  final module = _Adder(Logic(name: 'a', width: 8), Logic(name: 'b', width: 8),
      extra: extra);
  await module.build();
  return module;
}

List<Vector> _vectors({int offset = 0}) => [
      Vector({'a': 1, 'b': 2}, {'sum': 3 + offset}),
      Vector({'a': 200, 'b': 100}, {'sum': (300 + offset) & 0xff}),
    ];

bool _installed(String executable, List<String> arguments) {
  try {
    return Process.runSync(executable, arguments).exitCode == 0;
  } on ProcessException {
    return false;
  }
}

void main() {
  late Directory root;

  int reused(String tool) => ResultStore.reused[tool] ?? 0;

  setUp(() {
    root = Directory.systemTemp.createTempSync('rohd_native_reuse_');
    ResultStore.rootOverride = root;
  });

  tearDown(() async {
    ResultStore.rootOverride = null;
    root.deleteSync(recursive: true);
    await Simulator.reset();
  });

  group('Icarus', () {
    setUp(() {
      if (!_installed('iverilog', const ['-V'])) {
        markTestSkipped('Icarus Verilog is not installed.');
      }
    });

    test('a passing check is made once', () async {
      if (!_installed('iverilog', const ['-V'])) {
        return;
      }
      final before = reused('icarus');
      expect(SimCompare.iverilogVector(await _adder(), _vectors()), isTrue);
      expect(reused('icarus'), before);
      expect(SimCompare.iverilogVector(await _adder(), _vectors()), isTrue);
      expect(reused('icarus'), before + 1);
    });

    test('different hardware or vectors are a different check', () async {
      if (!_installed('iverilog', const ['-V'])) {
        return;
      }
      expect(SimCompare.iverilogVector(await _adder(), _vectors()), isTrue);
      final before = reused('icarus');
      // The same vectors on hardware that adds one more: they must fail,
      // which they could not if the earlier result were reused.
      expect(SimCompare.iverilogVector(await _adder(extra: 1), _vectors()),
          isFalse);
      expect(
          SimCompare.iverilogVector(
              await _adder(extra: 1), _vectors(offset: 1)),
          isTrue);
      expect(reused('icarus'), before);
    });

    test('a failing check is made every time', () async {
      if (!_installed('iverilog', const ['-V'])) {
        return;
      }
      final before = reused('icarus');
      for (var i = 0; i < 2; i++) {
        expect(SimCompare.iverilogVector(await _adder(), _vectors(offset: 1)),
            isFalse);
      }
      expect(reused('icarus'), before);
    });

    test('a check asked for waves is made every time', () async {
      if (!_installed('iverilog', const ['-V'])) {
        return;
      }
      final before = reused('icarus');
      for (var i = 0; i < 2; i++) {
        expect(
            SimCompare.iverilogVector(await _adder(), _vectors(),
                dumpWaves: true),
            isTrue);
      }
      expect(reused('icarus'), before);
      expect(root.listSync(recursive: true).whereType<File>(), isEmpty);
    });
  });

  test('a Verilator check that passed is made once', () async {
    if (!_installed('verilator', const ['--version'])) {
      markTestSkipped('Verilator is not installed.');
      return;
    }
    final before = reused('verilator');
    for (var i = 0; i < 2; i++) {
      expect(
          SimCompare.checkVerilatorVector(await _adder(), _vectors(),
              buildOnly: true),
          isTrue);
    }
    expect(reused('verilator'), before + 1);
    // Elaboration only and a simulation are different checks.
    expect(SimCompare.checkVerilatorVector(await _adder(), _vectors()), isTrue);
    expect(reused('verilator'), before + 1);
  });

  test('what a reused check printed is printed again', () async {
    if (!_installed('verilator', const ['--version'])) {
      markTestSkipped('Verilator is not installed.');
      return;
    }
    final module = await _adder();
    final before = reused('verilator');
    for (var i = 0; i < 2; i++) {
      expect(
          () => expect(
              SimCompare.checkVerilatorVector(module, const [],
                  buildOnly: true, verilatorExtraArgs: const ['-Wall']),
              isTrue),
          prints(contains('%Warning')));
    }
    expect(reused('verilator'), before + 1);
  });

  test('a SystemC check that passed is neither compiled nor run again',
      () async {
    var skipped = false;
    bool check(Module module, {int offset = 0}) =>
        SimCompare.checkSystemCVector(module, _vectors(offset: offset),
            onSkip: (_) => skipped = true);
    final first = check(await _adder());
    if (skipped) {
      markTestSkipped('SystemC is not installed.');
      return;
    }
    expect(first, isTrue);
    final before = reused('systemc');
    expect(check(await _adder()), isTrue);
    // The compilation and the run were both found.
    expect(reused('systemc'), before + 2);
    // Other vectors on the same source: the compilation is found, the run
    // is not, so it is compiled after all and run, and fails.
    final again = await _adder();
    expect(() => check(again, offset: 1), throwsA(isA<TestFailure>()));
    expect(reused('systemc'), before + 3);
  });
}
