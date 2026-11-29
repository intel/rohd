// Copyright (C) 2022-2024 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// benchmark.dart
// Runs benchmarks and prints values.
//
// 2022 September 28
// Author: Max Korbel <max.korbel@intel.com>

import 'byte_enable_benchmark.dart';
import 'comb_guard_fanout_benchmark.dart';
import 'idle_signals_benchmark.dart';
import 'logic_value_of_benchmark.dart';
import 'many_seq_and_comb_benchmark.dart' as many_seq_and_comb;
import 'many_submodules_benchmark.dart';
import 'pipeline_benchmark.dart';
import 'ssa_driver_search_benchmark.dart';
import 'wave_dump_benchmark.dart';

void main() async {
  await PipelineBenchmark().report();
  LogicValueOfBenchmark().report();
  ByteEnableBenchmark().report();
  await WaveDumpBenchmark().report();
  await many_seq_and_comb.main();
  await CombGuardFanoutBenchmark().report();
  SsaDriverSearchBenchmark().report();
  await ManySubmodulesBenchmark().report();
  await IdleSignalsBenchmark().report();
}
