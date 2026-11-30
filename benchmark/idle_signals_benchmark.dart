// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// idle_signals_benchmark.dart
// Benchmarking for a small clocked design simulated beside many signals
// that do not change.
//
// 2026 November 29
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:benchmark_harness/benchmark_harness.dart';
import 'package:rohd/rohd.dart';

/// A counter clocked for [cycles] while [idleSignals] signals hold their
/// values. What a tick costs should not depend on signals that are idle.
class IdleSignalsBenchmark extends AsyncBenchmarkBase {
  /// How many signals exist and do not change.
  final int idleSignals;

  /// How many clock cycles are simulated.
  final int cycles;

  IdleSignalsBenchmark({this.idleSignals = 100000, this.cycles = 1000})
      : super('IdleSignals');

  late List<Logic> _idle;

  @override
  Future<void> setup() async {
    _idle = List.generate(
        idleSignals, (index) => Logic(width: 8)..put(index & 0xff));
  }

  @override
  Future<void> teardown() async {
    _idle.clear();
    await Simulator.reset();
  }

  @override
  Future<void> run() async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic()..put(1);
    final count = Logic(width: 8);
    Sequential(clk, reset: reset, [count < count + 1]);
    Simulator.registerAction(12, () => reset.put(0));
    Simulator.setMaxSimTime(10 * cycles);
    await Simulator.run();
    if (!count.value.isValid) {
      throw Exception('The counter did not count: ${count.value}.');
    }
    await Simulator.reset();
  }
}

Future<void> main() async {
  // How the time for the same cycles grows with what is idle.
  for (final idleSignals in [0, 10000, 100000]) {
    final benchmark = IdleSignalsBenchmark(idleSignals: idleSignals);
    await benchmark.setup();
    final watch = Stopwatch()..start();
    await benchmark.run();
    // A benchmark reports by printing.
    // ignore: avoid_print
    print('IdleSignals($idleSignals idle, ${benchmark.cycles} cycles): '
        '${watch.elapsedMilliseconds} ms');
    await benchmark.teardown();
  }
}
