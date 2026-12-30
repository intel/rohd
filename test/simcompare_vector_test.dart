// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// simcompare_vector_test.dart
// Tests for SimCompare vector utilities and optional Icarus execution.
//
// 2026 August 5
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:async';

import 'package:rohd/rohd.dart';
import 'package:rohd/src/utilities/simcompare.dart';
import 'package:test/test.dart';

void main() {
  tearDown(() async {
    await Simulator.reset();
  });

  test('Vector rejects unsupported expected output types', () {
    final module = _VectorUtilityModule();

    expect(
      () => Vector({'a': 0}, {'y': true}).toTbVerilog(module),
      throwsA(isA<NonSupportedTypeException>()),
    );
  });

  test('Vector emits checks for BigInt and string expected values', () {
    final module = _VectorUtilityModule();

    expect(
      Vector({'a': 0}, {'y': BigInt.from(3)}).toTbVerilog(module),
      contains('Expected y=0x3'),
    );
    expect(
      Vector({'a': 0}, {'y': '10'}).toTbVerilog(module),
      contains('Expected y=10'),
    );
  });

  test('SimCompare can dump and clean temporary waves', () async {
    if (!SimCompare.canRunIcarus()) {
      return;
    }
    final module = _VectorUtilityModule();
    await module.build();

    expect(
      _runWithoutConsoleOutput(
        () => SimCompare.iverilogVector(
          module,
          [
            Vector({'a': 2}, {'y': 2})
          ],
          dumpWaves: true,
        ),
      ),
      isTrue,
    );
  }, testOn: 'vm');

  test('SimCompare reports Icarus compile failures as false', () async {
    if (!SimCompare.canRunIcarus()) {
      return;
    }
    final module = _VectorUtilityModule();
    await module.build();

    expect(
      _runWithoutConsoleOutput(
        () => SimCompare.iverilogVector(
          module,
          [
            Vector({'a': 2}, {'y': 2})
          ],
          moduleName: 'MissingTopModule',
        ),
      ),
      isFalse,
    );
  }, testOn: 'vm');

  test('SimCompare reports Icarus simulation mismatches as false', () async {
    if (!SimCompare.canRunIcarus()) {
      return;
    }
    final module = _VectorUtilityModule();
    await module.build();

    expect(
      _runWithoutConsoleOutput(
        () => SimCompare.iverilogVector(
          module,
          [
            Vector({'a': 2}, {'y': 1})
          ],
        ),
      ),
      isFalse,
    );
  }, testOn: 'vm');
}

class _VectorUtilityModule extends Module {
  _VectorUtilityModule() : super(name: 'vectorUtility') {
    final a = addInput('a', Logic(width: 2), width: 2);
    addOutput('y', width: 2) <= a;
  }
}

T _runWithoutConsoleOutput<T>(T Function() action) => runZoned(
      action,
      zoneSpecification: ZoneSpecification(
        print: (self, parent, zone, line) {},
      ),
    );
