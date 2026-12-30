// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// systemc_simulation_benchmark.dart
// Measures compilation and runtime for generated SystemC models.
//
// 2026 December 28
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:io';

import 'package:rohd/rohd.dart';

class _Pipeline extends Module {
  _Pipeline() : super(definitionName: 'BenchmarkPipeline') {
    final clk = addInput('clk', Logic());
    final data = addInput('data', Logic(width: 32), width: 32);
    final results = <Logic>[];
    for (var lane = 0; lane < 32; lane++) {
      var value = data;
      for (var stage = 0; stage < 8; stage++) {
        value = flop(clk, value + Const(lane + stage + 1, width: 32));
      }
      results.add(value);
    }
    addOutput('result', width: 32) <=
        results.reduce((left, right) => left + right);
  }
}

class _Power extends Module {
  _Power() : super(definitionName: 'BenchmarkPower') {
    final data = addInput('data', Logic(width: 32), width: 32);
    final exponent = addInput('exponent', Logic(width: 32), width: 32);
    addOutput('result', width: 32) <= data.pow(exponent);
  }
}

Future<void> main(List<String> args) async {
  final home = Platform.environment['ICSC_HOME'];
  if (home == null) {
    throw ArgumentError('Set ICSC_HOME to your Intel SystemC installation.');
  }
  final cycles = args.isEmpty ? 2500 : int.parse(args.single);
  if (cycles <= 0) {
    throw ArgumentError.value(cycles, 'cycles', 'Must be positive');
  }
  final temp = Directory.systemTemp.createTempSync('rohd_systemc_bench_');
  try {
    for (final (dut, clocked) in [(_Pipeline(), true), (_Power(), false)]) {
      await dut.build();
      final service = SystemCService(dut, register: false);
      final source = '${temp.path}/bench.cpp';
      final executable = '${temp.path}/bench';
      File(source).writeAsStringSync('''
#include <chrono>
#include <cstdint>
${service.output}
int sc_main(int, char**) {
  sc_signal<bool> clk;
  sc_signal<sc_uint<32>> data, result, exponent;
  ${service.instanceTypeOf(dut)} dut("dut");
  dut.data(data);
  dut.result(result);
  ${clocked ? 'dut.clk(clk);' : 'dut.exponent(exponent);'}
  const sc_time step(1, SC_NS);
  sc_start(SC_ZERO_TIME);
  std::uint32_t stimulus = 1;
  std::uint64_t checksum = 0;
  const auto start = std::chrono::steady_clock::now();
  for (int cycle = 0; cycle < $cycles; ++cycle) {
    stimulus = stimulus * 1664525u + 1013904223u;
    data.write(stimulus);
    ${clocked ? 'clk.write(false);' : 'exponent.write(stimulus >> 24);'}
    sc_start(step);
    ${clocked ? 'clk.write(true); sc_start(step);' : ''}
    checksum += result.read().to_uint();
  }
  const auto elapsed = std::chrono::steady_clock::now() - start;
  std::cout << std::chrono::duration<double>(elapsed).count()
            << " s, checksum " << checksum << "\\n";
  return 0;
}
''');
      String run(String program, List<String> arguments) {
        final result = Process.runSync(program, arguments);
        if (result.exitCode != 0) {
          throw ProcessException(program, arguments,
              '${result.stdout}\n${result.stderr}', result.exitCode);
        }
        return result.stdout.toString().trim();
      }

      final compile = Stopwatch()..start();
      run(Platform.environment['CXX'] ?? 'g++', [
        '-std=c++20',
        '-O0',
        '-I$home/include',
        source,
        '-L$home/lib',
        '-L$home/lib64',
        '-Wl,-rpath,$home/lib:$home/lib64',
        '-lsystemc',
        '-o',
        executable,
      ]);
      compile.stop();
      stdout.writeln(
          '${dut.definitionName}: compile ${compile.elapsedMilliseconds} ms');
      for (var sample = 0; sample < 5; sample++) {
        stdout.writeln(run(executable, []));
      }
    }
  } finally {
    temp.deleteSync(recursive: true);
  }
}
