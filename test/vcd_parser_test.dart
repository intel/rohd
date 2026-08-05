// Copyright (C) 2023-2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// vcd_parser_test.dart
// Tests for the VcdParser
//
// 2023 February 7
// Author: Max Korbel <max.korbel@intel.com>

@TestOn('vm')
library;

import 'dart:io';

import 'package:rohd/rohd.dart';
import 'package:rohd/src/utilities/vcd_parser.dart';
import 'package:test/test.dart';

void main() {
  for (final simulator in ['icarus', 'verilator']) {
    for (final lineEnding in ['\n', '\r\n']) {
      test(
          'parses $simulator VCD with '
          '${lineEnding == '\n' ? 'LF' : 'CRLF'} line endings', () {
        final vcdContents = File('test/example_${simulator}_waves.vcd')
            .readAsStringSync()
            .replaceAll('\r\n', '\n')
            .replaceAll('\n', lineEnding);
        for (var countI = 1; countI < 10; countI++) {
          expect(
            VcdParser.confirmValue(
              vcdContents,
              'sampled',
              (10 * countI + 5) * 1000,
              LogicValue.ofInt(countI.isEven ? countI - 2 : countI - 1, 8),
            ),
            isTrue,
          );
        }
      });
    }
  }

  test('VCD parser handles final values and missing signals', () {
    const vcdContents = r'''
$var wire 1 ! a $end
$dumpvars
0!
$end
#5
1!
''';

    expect(
      VcdParser.confirmValue(vcdContents, 'a', 10, LogicValue.one),
      isTrue,
    );
    expect(
      () => VcdParser.confirmValue(vcdContents, 'missing', 0, LogicValue.zero),
      throwsException,
    );
  });
}
