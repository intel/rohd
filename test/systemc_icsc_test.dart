// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// systemc_icsc_test.dart
// Tests Intel SystemC synthesis and simulation of the emitted RTL.
//
// 2026 December 28
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

@TestOn('vm')
library;

import 'dart:io';

import 'package:rohd/rohd.dart';
import 'package:rohd/src/utilities/simcompare.dart';
import 'package:test/test.dart';

import '../example/fir_filter.dart' show FirFilter;

class _Gate extends Module {
  _Gate() : super(definitionName: 'IcscGate') {
    final a = addInput('a', Logic());
    final b = addInput('b', Logic());
    addOutput('y') <= a & b;
    addOutput('either') <= a | b;
    addOutput('inverted') <= ~a;
    addOutput('different') <= a ^ b;
    addOutput('copies', width: 3) <= a.replicate(3);
  }
}

class _Register extends Module {
  _Register() : super(definitionName: 'IcscRegister') {
    final clk = addInput('clk', Logic());
    final data = addInput('data', Logic());
    addOutput('q') <= flop(clk, data);
  }
}

class _InternalClockRegister extends Module {
  _InternalClockRegister({bool fallingWithReset = false})
      : super(definitionName: 'IcscInternalClock') {
    final clk = addInput('clk', Logic());
    final enable = addInput('enable', Logic());
    final data = addInput('data', Logic());
    final gatedClock = (clk & enable).named('gatedClock');
    final q = addOutput('q');
    if (fallingWithReset) {
      final reset = addInput('reset', Logic());
      Sequential(~gatedClock, [q < data], reset: reset, asyncReset: true);
    } else {
      q <= flop(gatedClock, data);
    }
  }
}

class _Adder extends Module {
  _Adder(int width) : super(definitionName: 'IcscAdder$width') {
    final a = addInput('a', Logic(width: width), width: width);
    final b = addInput('b', Logic(width: width), width: width);
    final add = Add(a, b);
    addOutput('sum', width: width) <= add.sum;
    addOutput('carry') <= add.carry;
  }
}

class _ResetRegister extends Module {
  _ResetRegister({required bool asyncReset, int width = 1, BigInt? resetValue})
      : super(definitionName: 'IcscResetRegister') {
    final clk = addInput('clk', Logic());
    final reset = addInput('reset', Logic());
    final data = addInput('data', Logic(width: width), width: width);
    addOutput('q', width: width) <=
        flop(clk, data,
            reset: reset, resetValue: resetValue, asyncReset: asyncReset);
  }
}

class _ResetSequential extends Module {
  _ResetSequential() : super(definitionName: 'IcscResetSequential') {
    final clk = addInput('clk', Logic());
    final reset = addInput('reset', Logic());
    final data = addInput('data', Logic(width: 8), width: 8);
    final state = Logic(name: 'state', width: 8);
    Sequential(clk, [state < data],
        reset: reset, asyncReset: true, resetValues: {state: 0xab});
    addOutput('q', width: 8) <= state;
  }
}

class _BitOperations extends Module {
  _BitOperations() : super(definitionName: 'IcscBitOperations') {
    final data = addInput('data', Logic(width: 8), width: 8);
    final index = addInput('index', Logic(width: 3), width: 3);
    final enable = addInput('enable', Logic());
    addOutput('bitOut') <= data[index];
    addOutput('sliceOut', width: 4) <= data.getRange(2, 6);
    addOutput('reversedOut', width: 4) <= data.getRange(2, 6).reversed;
    addOutput('concatOut', width: 9) <= [data, enable].concat();
    addOutput('shiftOut', width: 8) <= ARShift(data, index).out;
  }
}

class _Power extends Module {
  _Power() : super(definitionName: 'IcscPower') {
    final base = addInput('base', Logic(width: 8), width: 8);
    final exponent = addInput('exponent', Logic(width: 8), width: 8);
    addOutput('result', width: 8) <= base.pow(exponent);
  }
}

class _Datapath extends Module {
  _Datapath(int width) : super(definitionName: 'IcscDatapath$width') {
    final left = addInput('left', Logic(width: width), width: width);
    final right = addInput('right', Logic(width: width), width: width);
    final select = addInput('select', Logic());
    addOutput('difference', width: width) <= left - right;
    addOutput('product', width: width) <= left * right;
    addOutput('quotient', width: width) <= left / right;
    addOutput('remainder', width: width) <= left % right;
    addOutput('shiftLeft', width: width) <= LShift(left, right).out;
    addOutput('shiftRight', width: width) <= RShift(left, right).out;
    addOutput('signedShiftRight', width: width) <= ARShift(left, right).out;
    addOutput('less') <= left.lt(right);
    addOutput('equal') <= left.eq(right);
    addOutput('notEqual') <= left.neq(right);
    addOutput('greater') <= left.gt(right);
    addOutput('atMost') <= left.lte(right);
    addOutput('atLeast') <= left.gte(right);
    addOutput('bitAnd', width: width) <= left & right;
    addOutput('bitOr', width: width) <= left | right;
    addOutput('bitXor', width: width) <= left ^ right;
    addOutput('inverted', width: width) <= ~left;
    addOutput('allBits') <= left.and();
    addOutput('anyBits') <= left.or();
    addOutput('parity') <= left.xor();
    addOutput('chosen', width: width) <= mux(select, left, right);
    addOutput('replicated', width: 2 * width) <= left.replicate(2);
  }
}

class _ByteLeaf extends Module {
  _ByteLeaf(Logic data) : super(definitionName: 'IcscByteLeaf') {
    final value = addInput('data', data, width: 8);
    addOutput('q', width: 8) <= ~value;
  }
}

class _ArrayHierarchy extends Module {
  _ArrayHierarchy() : super(definitionName: 'IcscArrayHierarchy') {
    final data = addInputArray('data', LogicArray([2], 8),
        dimensions: [2], elementWidth: 8);
    final result = addOutputArray('result', dimensions: [2], elementWidth: 8);
    for (final (index, element) in data.elements.indexed) {
      result.elements[index] <= _ByteLeaf(element).output('q');
    }
  }
}

void main() {
  final icscHome = Platform.environment['ICSC_HOME'];
  final skipIntel =
      icscHome == null ? 'Set ICSC_HOME to enable Intel synthesis' : false;

  Future<void> checkSynthesis(
    Module dut, {
    String? expectedVerilog,
    List<Vector> vectors = const [],
  }) async {
    if (!dut.hasBuilt) {
      await dut.build();
    }
    final service = SystemCService(dut, register: false);
    final temp = Directory.systemTemp.createTempSync('rohd_icsc_');
    final environment = {...Platform.environment, 'ICSC_HOME': icscHome!};
    final signals = {...dut.inputs, ...dut.outputs};
    final ports = signals.keys;
    try {
      File('${temp.path}/CMakeLists.txt').writeAsStringSync('''
cmake_minimum_required(VERSION 3.12)
project(rohd_icsc LANGUAGES CXX)
set(CMAKE_CXX_STANDARD 20)
enable_testing()
find_package(SVC REQUIRED)
add_executable(dut main.cpp)
target_compile_options(dut PRIVATE -O0)
svc_target(dut ELAB_TOP tb.dut NO_FUNC_THREAD)
target_compile_options(dut_sctool PRIVATE -O0)
''');
      File('${temp.path}/main.cpp').writeAsStringSync('''
${service.output}
SC_MODULE(Testbench) {
${ports.map((port) {
        final width = signals[port]!.width;
        final type = width == 1
            ? 'bool'
            : width <= 64
                ? 'sc_uint<$width>'
                : 'sc_biguint<$width>';
        return '  sc_signal<$type> $port{"$port"};';
      }).join('\n')}
  ${service.instanceTypeOf(dut)} dut{"dut"};
  SC_CTOR(Testbench) {
${ports.map((port) => '    dut.$port($port);').join('\n')}
  }
};
int sc_main(int argc, char **argv) {
  Testbench tb{"tb"};
  sc_start(SC_ZERO_TIME);
  return 0;
}
''');

      void run(String executable, List<String> arguments) {
        final result = Process.runSync(
          executable,
          arguments,
          workingDirectory: temp.path,
          environment: environment,
        );
        expect(result.exitCode, 0,
            reason: '$executable ${arguments.join(' ')}\n'
                '${result.stdout}\n${result.stderr}');
      }

      run('cmake', [
        '-S',
        '.',
        '-B',
        'build',
        '-DCMAKE_PREFIX_PATH=$icscHome',
        '-DCMAKE_BUILD_TYPE=Debug',
      ]);
      run('ctest', ['--test-dir', 'build', '--output-on-failure']);
      final verilog =
          File('${temp.path}/build/sv_out/dut.sv').readAsStringSync();
      if (expectedVerilog != null) {
        expect(verilog, contains(expectedVerilog));
      }
      if (vectors.isNotEmpty) {
        expect(
            SimCompare.iverilogVector(dut, vectors,
                moduleName: service.instanceTypeOf(dut),
                verilogSource: verilog,
                requireTool: true),
            isTrue,
            reason: verilog);
      }
    } finally {
      temp.deleteSync(recursive: true);
    }
  }

  for (final width in [1, 8, 64, 65]) {
    test('Intel RTL implements a $width-bit datapath', () async {
      final mask = (BigInt.one << width) - BigInt.one;
      final highBit = BigInt.one << (width - 1);
      final vectors = [
        (BigInt.zero, BigInt.one, false),
        (mask, BigInt.one, true),
        (highBit, highBit, false),
        (mask, BigInt.zero, true),
        if (width > 1) (mask - BigInt.one, BigInt.two, false),
      ].map((sample) {
        final (left, right, select) = sample;
        final shift = right >= BigInt.from(width) ? width : right.toInt();
        return Vector({
          'left': left,
          'right': right,
          'select': select ? 1 : 0
        }, {
          'difference': (left - right) & mask,
          'product': (left * right) & mask,
          'quotient': right == BigInt.zero ? BigInt.zero : left ~/ right,
          'remainder': right == BigInt.zero ? BigInt.zero : left % right,
          'shiftLeft': (left << shift) & mask,
          'shiftRight': left >> shift,
          'signedShiftRight': (left.toSigned(width) >> shift) & mask,
          'less': left < right ? 1 : 0,
          'equal': left == right ? 1 : 0,
          'notEqual': left != right ? 1 : 0,
          'greater': left > right ? 1 : 0,
          'atMost': left <= right ? 1 : 0,
          'atLeast': left >= right ? 1 : 0,
          'bitAnd': left & right,
          'bitOr': left | right,
          'bitXor': left ^ right,
          'inverted': mask ^ left,
          'allBits': left == mask ? 1 : 0,
          'anyBits': left == BigInt.zero ? 0 : 1,
          'parity': '1'.allMatches(left.toRadixString(2)).length % 2,
          'chosen': select ? left : right,
          'replicated': (left << width) | left,
        });
      }).toList();
      await checkSynthesis(_Datapath(width), vectors: vectors);
    }, skip: skipIntel);
  }

  test('Intel compiler synthesizes packed arrays across hierarchy', () async {
    await checkSynthesis(_ArrayHierarchy(),
        expectedVerilog: 'module IcscByteLeaf',
        vectors: [
          Vector({'data': 0x9435}, {'result': 0x6bca}),
          Vector({'data': 0x00ff}, {'result': 0xff00}),
        ]);
  }, skip: skipIntel);

  test('Intel compiler synthesizes the 32-tap FIR example', () async {
    await checkSynthesis(
      FirFilter(Logic(), Logic(), Logic(), Logic(width: 16),
          List.generate(32, (index) => index + 1)),
      expectedVerilog: 'always_ff @(posedge clk)',
      vectors: [
        Vector({'clk': 0, 'en': 1, 'resetB': 0, 'inputVal': 0}, {}),
        Vector({'clk': 1}, {'out': 0}),
        Vector({'clk': 0, 'resetB': 1, 'inputVal': 7}, {'out': 0}),
        Vector({'clk': 1}, {'out': 0}),
        for (var tap = 1; tap <= 33; tap++) ...[
          Vector({'clk': 0, 'inputVal': 0}, {'out': 7 * (tap - 1)}),
          Vector({'clk': 1}, {'out': tap <= 32 ? 7 * tap : 0}),
        ],
      ],
    );
  }, skip: skipIntel);

  test('bit operations and power match in SystemC and Intel RTL', () async {
    for (final (dut, vectors) in <(Module, List<Vector>)>[
      (
        _BitOperations(),
        [
          Vector({
            'data': 0x94,
            'index': 7,
            'enable': 1
          }, {
            'bitOut': 1,
            'sliceOut': 5,
            'reversedOut': 10,
            'concatOut': 0x129,
            'shiftOut': 0xff
          }),
          Vector({
            'data': 0x6a,
            'index': 0,
            'enable': 0
          }, {
            'bitOut': 0,
            'sliceOut': 10,
            'reversedOut': 5,
            'concatOut': 0xd4,
            'shiftOut': 0x6a
          }),
        ]
      ),
      (
        _Power(),
        [
          Vector({'base': 0, 'exponent': 0}, {'result': 1}),
          Vector({'base': 3, 'exponent': 5}, {'result': 243}),
          Vector({'base': 3, 'exponent': 128}, {'result': 1}),
        ]
      ),
    ]) {
      await dut.build();
      SimCompare.checkSystemCVector(dut, vectors,
          systemcHome: '$icscHome/include',
          systemcLib: '$icscHome/lib',
          requireTool: true);
      await checkSynthesis(dut, vectors: vectors);
    }
  }, skip: skipIntel);

  test('Intel compiler synthesizes a register on an internal clock', () async {
    await checkSynthesis(_InternalClockRegister(),
        expectedVerilog: 'always_ff @(posedge gatedClock)',
        vectors: [
          Vector({'clk': 0, 'enable': 1, 'data': 1}, {}),
          Vector({'clk': 1}, {'q': 1}),
          Vector({'clk': 0, 'enable': 0, 'data': 0}, {'q': 1}),
          Vector({'clk': 1}, {'q': 1}),
          Vector({'enable': 1}, {'q': 0}),
        ]);
  }, skip: skipIntel);

  test('Intel compiler synthesizes a falling internal edge with reset',
      () async {
    await checkSynthesis(_InternalClockRegister(fallingWithReset: true),
        expectedVerilog: 'always_ff @(negedge gatedClock or posedge reset)',
        vectors: [
          Vector({'clk': 1, 'enable': 1, 'reset': 1, 'data': 1}, {'q': 0}),
          Vector({'reset': 0}, {'q': 0}),
          Vector({'clk': 0}, {'q': 1}),
          Vector({'reset': 1}, {'q': 0}),
          Vector({'clk': 1}, {'q': 0}),
          Vector({'clk': 0}, {'q': 0}),
          Vector({'reset': 0}, {'q': 0}),
          Vector({'clk': 1}, {'q': 0}),
          Vector({'enable': 0}, {'q': 1}),
        ]);
  }, skip: skipIntel);

  test('Intel compiler synthesizes grouped gates', () async {
    await checkSynthesis(_Gate(), vectors: [
      for (final left in [0, 1])
        for (final right in [0, 1])
          Vector({
            'a': left,
            'b': right
          }, {
            'y': left & right,
            'either': left | right,
            'inverted': 1 - left,
            'different': left ^ right,
            'copies': 7 * left,
          }),
    ]);
  },
      skip:
          icscHome == null ? 'Set ICSC_HOME to enable Intel synthesis' : false);

  test('Intel compiler synthesizes a register', () async {
    await checkSynthesis(_Register());
  },
      skip:
          icscHome == null ? 'Set ICSC_HOME to enable Intel synthesis' : false);

  for (final width in [1, 8, 64, 65]) {
    test('$width-bit adder carry matches in SystemC and Intel RTL', () async {
      final dut = _Adder(width);
      final mask = (BigInt.one << width) - BigInt.one;
      final vectors = [
        Vector({'a': 0, 'b': 0}, {'sum': 0, 'carry': 0}),
        Vector({'a': 0, 'b': mask}, {'sum': mask, 'carry': 0}),
        Vector({'a': mask, 'b': 1}, {'sum': 0, 'carry': 1}),
      ];
      await dut.build();
      SimCompare.checkSystemCVector(dut, vectors,
          systemcHome: '$icscHome/include',
          systemcLib: '$icscHome/lib',
          requireTool: true);
      await checkSynthesis(dut, vectors: vectors);
    }, skip: skipIntel);
  }

  for (final asyncReset in [false, true]) {
    test(
        'Intel compiler synthesizes a register with '
        '${asyncReset ? 'asynchronous' : 'synchronous'} reset', () async {
      await checkSynthesis(
        _ResetRegister(asyncReset: asyncReset),
        expectedVerilog: asyncReset
            ? 'always_ff @(posedge clk or posedge reset)'
            : 'always_ff @(posedge clk)',
        vectors: [
          Vector({'clk': 0, 'reset': 0, 'data': 1}, {}),
          Vector({'clk': 1}, {'q': 1}),
          Vector({'clk': 0}, {'q': 1}),
          Vector({'reset': 1}, {'q': asyncReset ? 0 : 1}),
          Vector({'clk': 1}, {'q': 0}),
          Vector({'reset': 0}, {'q': 0}),
          Vector({'clk': 0}, {'q': 0}),
          Vector({'clk': 1}, {'q': 1}),
        ],
      );
    },
        skip: icscHome == null
            ? 'Set ICSC_HOME to enable Intel synthesis'
            : false);
  }

  test('Intel RTL preserves a 65-bit asynchronous flip-flop reset', () async {
    final resetValue = (BigInt.one << 64) | BigInt.from(0xab);
    await checkSynthesis(
      _ResetRegister(asyncReset: true, width: 65, resetValue: resetValue),
      vectors: [
        Vector({'clk': 0, 'reset': 0, 'data': 0x37}, {}),
        Vector({'clk': 1}, {'q': 0x37}),
        Vector({'reset': 1}, {'q': resetValue}),
        Vector({'reset': 0}, {'q': resetValue}),
        Vector({'clk': 0}, {'q': resetValue}),
        Vector({'clk': 1}, {'q': 0x37}),
      ],
    );
  }, skip: skipIntel);

  test('Intel compiler synthesizes an asynchronous Sequential reset', () async {
    await checkSynthesis(
      _ResetSequential(),
      expectedVerilog: 'always_ff @(posedge clk or posedge reset)',
      vectors: [
        Vector({'clk': 0, 'reset': 0, 'data': 0x37}, {}),
        Vector({'clk': 1}, {'q': 0x37}),
        Vector({'reset': 1}, {'q': 0xab}),
        Vector({'clk': 0, 'data': 0x52}, {'q': 0xab}),
        Vector({'clk': 1}, {'q': 0xab}),
        Vector({'reset': 0}, {'q': 0xab}),
        Vector({'clk': 0}, {'q': 0xab}),
        Vector({'clk': 1}, {'q': 0x52}),
      ],
    );
  },
      skip:
          icscHome == null ? 'Set ICSC_HOME to enable Intel synthesis' : false);

  test('register captures data on the first clock edge', () async {
    final dut = _Register();
    await dut.build();
    SimCompare.checkSystemCVector(
      dut,
      [
        Vector({'clk': 0, 'data': 1}, {'q': 0}),
        Vector({'clk': 1}, {'q': 1}),
        Vector({'clk': 0, 'data': 0}, {'q': 1}),
        Vector({'clk': 1}, {'q': 0}),
      ],
      systemcHome: '$icscHome/include',
      systemcLib: '$icscHome/lib',
      requireTool: true,
    );
  },
      skip:
          icscHome == null ? 'Set ICSC_HOME to enable Intel synthesis' : false);

  test('asynchronous reset acts between clock edges', () async {
    final dut = _ResetRegister(asyncReset: true);
    await dut.build();
    SimCompare.checkSystemCVector(
      dut,
      [
        Vector({'clk': 0, 'reset': 0, 'data': 1}, {'q': 0}),
        Vector({'clk': 1}, {'q': 1}),
        Vector({'clk': 0}, {'q': 1}),
        Vector({'reset': 1}, {'q': 0}),
        Vector({'reset': 0}, {'q': 0}),
        Vector({'clk': 1}, {'q': 1}),
      ],
      systemcHome: '$icscHome/include',
      systemcLib: '$icscHome/lib',
      requireTool: true,
    );
  },
      skip:
          icscHome == null ? 'Set ICSC_HOME to enable Intel synthesis' : false);
}
