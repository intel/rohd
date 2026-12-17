// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// systemc_tool_policy_test.dart
// Tests SystemC required-tool and failure handling.
//
// 2026 October
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

@TestOn('vm')
library;

import 'dart:convert';
import 'dart:io';

import 'package:rohd/rohd.dart';
import 'package:rohd/rohd_test.dart';
import 'package:rohd/src/utilities/systemc_toolchain.dart';
import 'package:test/test.dart';

import 'systemc_test_utils.dart';

class _ToolPolicyModule extends Module {
  _ToolPolicyModule() : super(name: 'toolPolicyModule') {
    final dataIn = addInput('dataIn', Logic());
    addOutput('dataOut') <= dataIn;
  }
}

class _StructuredInoutModule extends Module {
  _StructuredInoutModule() {
    final driven =
        addTypedInOut('driven', LogicStructure([LogicNet(), LogicNet()]));
    final sensed = addTypedInOut('sensed', driven.clone());
    sensed <= driven;
  }
}

class _Unsigned64BoundaryModule extends Module {
  _Unsigned64BoundaryModule() : super(name: 'unsigned64Boundary') {
    final data = addInput('data', Logic(width: 64), width: 64);
    addOutput('dataOut', width: 64) <= data;
    addOutput('msb') <= data.getRange(63, 64);
  }
}

enum _IcarusState { zero, one }

class _IcarusEnumModule extends Module {
  _IcarusEnumModule() {
    final input = addInput('value', Logic());
    final state = LogicEnum<_IcarusState>(_IcarusState.values)..gets(input);
    addOutput('out') <= state;
  }
}

File _fakeIcarus(Directory directory, String mode) {
  final executable = File('${directory.path}/iverilog_$mode')
    ..writeAsStringSync('''
#!/bin/sh
if [ "\$1" = "-V" ]; then exit 0; fi
case "\$4" in
  */enum_probe.sv)
    echo enum >> "${directory.path}/$mode.log"
    case "$mode" in
      cast|packed_failure) echo 'sorry: This cast operation is not yet supported' >&2; exit 1 ;;
      assignment) echo 'This assignment requires an explicit cast' >&2; echo '1 error(s) during elaboration.' >&2; exit 1 ;;
      mixed) echo 'sorry: This cast operation is not yet supported' >&2; echo 'unexpected enum probe failure' >&2; exit 1 ;;
      unexpected|explicit) echo 'unexpected enum probe failure' >&2; exit 1 ;;
    esac
    exit 0 ;;
  */packed_probe.sv)
    echo packed >> "${directory.path}/$mode.log"
    if [ "$mode" = packed_failure ]; then
      echo 'unexpected packed probe failure' >&2
      exit 1
    fi
    exit 0 ;;
esac
cp "\$4" "${directory.path}/$mode.sv"
''');
  expect(Process.runSync('chmod', ['+x', executable.path]).exitCode, 0);
  return executable;
}

Future<_ToolPolicyModule> _buildModule() async {
  final module = _ToolPolicyModule();
  await module.build();
  return module;
}

void main() {
  tearDown(() async {
    await Simulator.reset();
  });
  tearDownAll(SimCompare.cleanupSystemCCache);

  test('Icarus testbench declares structured inouts as nets', () async {
    final directory = Directory.systemTemp.createTempSync('rohd_inout_tb_');
    addTearDown(() => directory.deleteSync(recursive: true));
    final capture = File('${directory.path}/bench.sv');
    final compiler = File('${directory.path}/iverilog')
      ..writeAsStringSync('#!/bin/sh\n'
          'if [ "\$1" = "-V" ]; then exit 0; fi\n'
          'cp "\$4" "${capture.path}"\n');
    expect(Process.runSync('chmod', ['+x', compiler.path]).exitCode, 0);
    final module = _StructuredInoutModule();
    await module.build();

    expect(
      SimCompare.iverilogVector(
        module,
        [
          Vector({'driven': 1}, {'sensed': 1})
        ],
        buildOnly: true,
        requireTool: false,
        skipTool: false,
        iverilogExecutable: compiler.path,
      ),
      isTrue,
    );
    final testbench = capture.readAsStringSync();
    expect(testbench, contains('logic [1:0] driven;'));
    expect(testbench, contains('wire [1:0] wire__driven;'));
    expect(testbench, contains('assign wire__driven = driven;'));
    expect(testbench, contains('wire [1:0] sensed;'));
    expect(testbench, contains('.driven(wire__driven)'));
    expect(testbench, contains('.sensed(sensed)'));
  }, testOn: 'linux || mac-os');

  test('optional tools skip quietly but retain failure diagnostics', () {
    final directory = Directory.systemTemp.createTempSync('rohd_skip_report_');
    addTearDown(() => directory.deleteSync(recursive: true));
    final fixture = File('${directory.path}/skip_fixture.dart')
      ..writeAsStringSync('''
import 'package:rohd/rohd.dart';
import 'package:rohd/src/utilities/simcompare.dart';
import 'package:test/test.dart';

class Fixture extends Module {}

void main() {
  test('quiet verilator', () {
    for (var i = 0; i < 3; i++) {
      expect(SimCompare.checkVerilatorVector(Fixture(), const [],
        buildOnly: true, requireTool: false,
        verilatorExecutable: '/rohd/nonexistent/verilator'), isFalse);
    }
  });
  test('quiet systemc', () {
    expect(SimCompare.checkSystemCVector(Fixture(), const [],
        requireTool: false, systemcHome: '/rohd/nonexistent/systemc',
        systemcLib: '/rohd/nonexistent/lib'), isFalse);
  });
  test('quiet icarus', () {
    expect(SimCompare.iverilogVector(Fixture(), const [],
        requireTool: false, skipTool: false,
        iverilogExecutable: '/rohd/nonexistent/iverilog'), isNull);
  });
  test('diagnostic', () {
    SimCompare.checkVerilatorVector(Fixture(), const [],
        buildOnly: true, requireTool: false,
        verilatorExecutable: '/rohd/nonexistent/verilator');
    fail('intentional failure');
  });
}
''');
    ProcessResult runFixture(String name, String reporter) => Process.runSync(
          'dart',
          ['test', fixture.path, '--reporter', reporter, '--name', name],
        );

    final quiet = runFixture('quiet', 'json');
    expect(quiet.exitCode, 0, reason: '${quiet.stdout}\n${quiet.stderr}');
    final events = const LineSplitter()
        .convert(quiet.stdout.toString())
        .map(jsonDecode)
        .whereType<Map<String, dynamic>>()
        .toList();
    expect(
        events.where(
            (event) => event['type'] == 'testDone' && event['skipped'] == true),
        hasLength(3));
    expect(
        events.where((event) =>
            event['type'] == 'print' && event['messageType'] == 'skip'),
        isEmpty);
    expect(quiet.stdout, isNot(contains('Install Verilator')));
    expect(quiet.stdout, isNot(contains('SystemC headers and library')));

    final failed = runFixture('diagnostic', 'expanded');
    expect(failed.exitCode, isNot(0));
    expect(failed.stdout, contains('intentional failure'));
    expect(failed.stdout, contains('Install Verilator'));
  });

  test('shared vectors report missing and explicitly disabled Icarus',
      () async {
    for (final disabled in [false, true]) {
      final module = await _buildModule();
      final report = await SimCompare.checkVectors(
        module,
        [
          Vector({'dataIn': 1}, {'dataOut': 1})
        ],
        backends: const {SimCompareBackend.rohd, SimCompareBackend.iverilog},
        requireIverilog: false,
        skipIverilog: disabled,
        iverilogExecutable: '/rohd/nonexistent/iverilog',
      );
      expect(report[SimCompareBackend.rohd]!.status,
          SimCompareBackendStatus.passed);
      expect(report[SimCompareBackend.iverilog]!.status,
          SimCompareBackendStatus.skipped);
      expect(report[SimCompareBackend.iverilog]!.reason,
          contains(disabled ? 'disabled' : 'not found'));
      await Simulator.reset();
    }
  });

  test('required Icarus cannot be missing or disabled', () async {
    final module = await _buildModule();
    for (final disabled in [false, true]) {
      expect(
        () => SimCompare.checkIverilogVector(
          module,
          const [],
          requireTool: true,
          skipTool: disabled,
          iverilogExecutable: '/rohd/nonexistent/iverilog',
        ),
        throwsA(isA<TestFailure>()),
      );
    }
  });

  test('missing vvp skips simulation but not compilation', () async {
    final module = await _buildModule();
    final directory = Directory.systemTemp.createTempSync('rohd_iverilog_');
    addTearDown(() => directory.deleteSync(recursive: true));
    final executable = File('${directory.path}/iverilog')
      ..writeAsStringSync('#!/bin/sh\nexit 0\n');
    expect(Process.runSync('chmod', ['+x', executable.path]).exitCode, 0);
    final reasons = <String>[];
    expect(
      SimCompare.iverilogVector(
        module,
        const [],
        requireTool: false,
        skipTool: false,
        iverilogExecutable: executable.path,
        vvpExecutable: '/rohd/nonexistent/vvp',
        onSkip: reasons.add,
      ),
      isNull,
    );
    expect(reasons.single, contains('/rohd/nonexistent/vvp'));
    expect(
      SimCompare.iverilogVector(
        module,
        const [],
        requireTool: false,
        skipTool: false,
        iverilogExecutable: executable.path,
        vvpExecutable: '/rohd/nonexistent/vvp',
        buildOnly: true,
        onSkip: (_) => fail('Build-only checks do not need vvp.'),
      ),
      isTrue,
    );
  }, testOn: 'linux || mac-os');

  test('Icarus nonzero exit without diagnostics is a failure', () async {
    final directory = Directory.systemTemp.createTempSync('rohd_iverilog_');
    addTearDown(() => directory.deleteSync(recursive: true));
    final executable = File('${directory.path}/iverilog')
      ..writeAsStringSync('#!/bin/sh\n'
          'if [ "\$1" = "-V" ]; then exit 0; fi\n'
          'exit 7\n');
    expect(Process.runSync('chmod', ['+x', executable.path]).exitCode, 0);
    final module = await _buildModule();
    expect(
      SimCompare.iverilogVector(
        module,
        const [],
        requireTool: false,
        skipTool: false,
        iverilogExecutable: executable.path,
        buildOnly: true,
        synthesizerConfiguration: const SystemVerilogSynthesizerConfiguration(),
      ),
      isFalse,
    );
    final compiler = File('${directory.path}/compiler')
      ..writeAsStringSync('#!/bin/sh\nexit 0\n');
    expect(Process.runSync('chmod', ['+x', compiler.path]).exitCode, 0);
    expect(
      SimCompare.iverilogVector(
        module,
        const [],
        requireTool: false,
        skipTool: false,
        iverilogExecutable: compiler.path,
        vvpExecutable: executable.path,
      ),
      isFalse,
    );
  }, testOn: 'linux || mac-os');

  test('Icarus enum capability selects and caches the synthesis format',
      () async {
    final directory = Directory.systemTemp.createTempSync('rohd_icarus_enum_');
    addTearDown(() => directory.deleteSync(recursive: true));
    for (final mode in ['supported', 'cast', 'assignment']) {
      final executable = _fakeIcarus(directory, mode);
      final module = _IcarusEnumModule();
      await module.build();
      SimCompare.checkIverilogVector(module, const [],
          buildOnly: true,
          requireTool: true,
          skipTool: false,
          iverilogExecutable: executable.path);
      expect(
          SimCompare.iverilogVector(module, const [],
              buildOnly: true,
              requireTool: true,
              skipTool: false,
              iverilogExecutable: executable.path),
          isTrue);
      final source = File('${directory.path}/$mode.sv').readAsStringSync();
      expect(source.contains('typedef enum'), mode == 'supported');
      expect(File('${directory.path}/$mode.log').readAsLinesSync(), [
        'enum',
        if (mode != 'supported') 'packed',
      ]);
    }
  }, testOn: 'linux || mac-os');

  test('explicit Icarus synthesis configuration bypasses the enum probe',
      () async {
    final directory = Directory.systemTemp.createTempSync('rohd_icarus_enum_');
    addTearDown(() => directory.deleteSync(recursive: true));
    final executable = _fakeIcarus(directory, 'explicit');
    final module = _IcarusEnumModule();
    await module.build();
    expect(
        SimCompare.iverilogVector(module, const [],
            buildOnly: true,
            requireTool: true,
            skipTool: false,
            iverilogExecutable: executable.path,
            synthesizerConfiguration:
                const SystemVerilogSynthesizerConfiguration()),
        isTrue);
    expect(File('${directory.path}/explicit.log').existsSync(), isFalse);
    expect(File('${directory.path}/explicit.sv').readAsStringSync(),
        contains('typedef enum'));
  }, testOn: 'linux || mac-os');

  test('Icarus capability probe failures are explicit', () async {
    final directory = Directory.systemTemp.createTempSync('rohd_icarus_enum_');
    addTearDown(() => directory.deleteSync(recursive: true));
    final module = await _buildModule();
    for (final mode in ['unexpected', 'mixed', 'packed_failure']) {
      final executable = _fakeIcarus(directory, mode);
      expect(
          () => SimCompare.iverilogVector(module, const [],
              buildOnly: true,
              requireTool: true,
              skipTool: false,
              iverilogExecutable: executable.path),
          throwsA(isA<StateError>().having(
              (error) => error.message, 'message', contains('unexpected'))));
    }
  }, testOn: 'linux || mac-os');

  test('direct Icarus availability checks honor policy and build-only mode',
      () {
    final directory = Directory.systemTemp.createTempSync('rohd_icarus_check_');
    addTearDown(() => directory.deleteSync(recursive: true));
    final executable = _fakeIcarus(directory, 'supported');
    final reasons = <String>[];
    expect(
        SimCompare.canRunIcarus(
            requireTool: false,
            skipTool: false,
            iverilogExecutable: executable.path,
            vvpExecutable: '/rohd/nonexistent/vvp',
            onSkip: reasons.add),
        isFalse);
    expect(reasons.single, contains('/rohd/nonexistent/vvp'));
    expect(
        SimCompare.canRunIcarus(
            buildOnly: true,
            requireTool: true,
            skipTool: false,
            iverilogExecutable: executable.path),
        isTrue);
    expect(
        () => SimCompare.canRunIcarus(
            requireTool: true,
            skipTool: true,
            iverilogExecutable: executable.path),
        throwsA(isA<TestFailure>()));
    final broken = File('${directory.path}/broken')
      ..writeAsStringSync('#!/bin/sh\necho broken >&2\nexit 1\n');
    expect(Process.runSync('chmod', ['+x', broken.path]).exitCode, 0);
    expect(
        () => SimCompare.canRunIcarus(
            buildOnly: true,
            requireTool: false,
            skipTool: false,
            iverilogExecutable: broken.path,
            onSkip: (_) => fail('A broken executable must not be skipped.')),
        throwsA(isA<TestFailure>()
            .having((error) => error.message, 'message', contains('broken'))));
    final unlaunchable = File('${directory.path}/unlaunchable')
      ..writeAsStringSync('#!/bin/sh\nexit 0\n');
    expect(
        () => SimCompare.canRunIcarus(
            buildOnly: true,
            requireTool: false,
            skipTool: false,
            iverilogExecutable: unlaunchable.path,
            onSkip: (_) => fail('An unlaunchable executable must not skip.')),
        throwsA(isA<ProcessException>()));
  }, testOn: 'linux || mac-os');

  test('known Icarus constant-select diagnostics do not interrupt output',
      () async {
    final directory = Directory.systemTemp.createTempSync('rohd_iverilog_');
    addTearDown(() => directory.deleteSync(recursive: true));
    final compiler = File('${directory.path}/iverilog')..writeAsStringSync('''
#!/bin/sh
echo 'sorry: constant selects in always_* processes are not currently supported' >&2
echo 'sorry: constant selects in always_* processes are not fully supported' >&2
''');
    expect(Process.runSync('chmod', ['+x', compiler.path]).exitCode, 0);
    final module = await _buildModule();
    expect(
      () => expect(
        SimCompare.iverilogVector(module, const [],
            buildOnly: true,
            requireTool: false,
            skipTool: false,
            iverilogExecutable: compiler.path),
        isTrue,
      ),
      prints(isEmpty),
    );
  }, testOn: 'linux || mac-os');

  test('shared vector defaults skip unavailable SystemC', () async {
    final module = await _buildModule();
    final report = await SimCompare.checkVectors(
      module,
      [
        Vector({'dataIn': 1}, {'dataOut': 1}),
      ],
    );

    expect(report.results.keys, SimCompare.defaultVectorBackends);
    for (final entry in report.results.entries) {
      if (entry.key == SimCompareBackend.iverilog) {
        expect(
            entry.value.status,
            anyOf(SimCompareBackendStatus.passed,
                SimCompareBackendStatus.skipped));
        continue;
      }
      expect(
        entry.value.status,
        entry.key == SimCompareBackend.systemc && !hasSystemCInstallation
            ? SimCompareBackendStatus.skipped
            : SimCompareBackendStatus.passed,
      );
    }
  });

  test('shared vector check distinguishes exclusions and tool skips', () async {
    final module = await _buildModule();
    final excluded = await SimCompare.checkVectors(
      module,
      [
        Vector({'dataIn': 0}, {'dataOut': 0}),
      ],
      backends: const {
        SimCompareBackend.rohd,
        SimCompareBackend.systemc,
      },
      excludedBackends: const {
        SimCompareBackend.systemc: 'Requires four-state behavior.',
      },
    );
    expect(
      excluded[SimCompareBackend.rohd]!.status,
      SimCompareBackendStatus.passed,
    );
    expect(
      excluded[SimCompareBackend.systemc]!.status,
      SimCompareBackendStatus.excluded,
    );

    final skipped = await SimCompare.checkVectors(
      module,
      const [],
      backends: const {SimCompareBackend.systemc},
      systemcHome: '/path/that/does/not/contain/systemc',
      systemcLib: '/path/that/does/not/contain/libsystemc',
      requireSystemC: false,
    );
    expect(
      skipped[SimCompareBackend.systemc]!.status,
      SimCompareBackendStatus.skipped,
    );
  });

  test('shared vector failures identify the backend', () async {
    final module = await _buildModule();

    await expectLater(
      SimCompare.checkVectors(
        module,
        [
          Vector({'dataIn': 1}, {'dataOut': 0}),
        ],
        backends: const {SimCompareBackend.rohd},
      ),
      throwsA(
        isA<TestFailure>().having(
          (error) => error.message,
          'message',
          contains('[rohd]'),
        ),
      ),
    );
  });

  test('optional SystemC absence reports a skip', () async {
    final module = await _buildModule();
    String? skipReason;

    final result = SimCompare.checkSystemCVector(
      module,
      const [],
      systemcHome: '/path/that/does/not/contain/systemc',
      systemcLib: '/path/that/does/not/contain/libsystemc',
      requireTool: false,
      onSkip: (reason) => skipReason = reason,
    );

    expect(result, isFalse);
    expect(skipReason, contains('SystemC headers and library were not found'));
  });

  test('required SystemC absence fails the check', () async {
    final module = await _buildModule();

    expect(
      () => SimCompare.checkSystemCVector(
        module,
        const [],
        systemcHome: '/path/that/does/not/contain/systemc',
        systemcLib: '/path/that/does/not/contain/libsystemc',
        requireTool: true,
        onSkip: (_) => fail('Required SystemC must not be skipped.'),
      ),
      throwsA(isA<TestFailure>()),
    );
  });

  test('SystemC discovery checks complete installations and detects the ABI',
      () {
    final root = Directory.systemTemp.createTempSync('rohd_systemc_paths_');
    addTearDown(() => root.deleteSync(recursive: true));
    final include = Directory('${root.path}/include')..createSync();
    final lib = Directory('${root.path}/lib')..createSync();
    final header = File('${include.path}/systemc.h');
    final source = File('${root.path}/symbols.cpp')
      ..writeAsStringSync('extern "C" void cxx201703L() {}\n');
    final library = File('${lib.path}/${SystemCToolchain.libraryName}');

    expect(SystemCToolchain.find(include: include.path, lib: lib.path), isNull);
    header.writeAsStringSync('');
    final compile = Process.runSync('g++', [
      '-shared',
      '-fPIC',
      source.path,
      '-o',
      library.path,
    ]);
    expect(compile.exitCode, 0, reason: compile.stderr.toString());
    final toolchain =
        SystemCToolchain.find(include: include.path, lib: lib.path);
    expect(toolchain, isNotNull);
    expect(toolchain!.cxxStandard, 'c++17');
    library.writeAsStringSync('not a shared library');
    expect(() => toolchain.cxxStandard, throwsA(isA<ProcessException>()));
    header.deleteSync();
    expect(SystemCToolchain.find(include: include.path, lib: lib.path), isNull);
  }, testOn: 'linux || mac-os');

  test('SystemC compilation failure fails the affected check', () async {
    final module = await _buildModule();
    final installation =
        Directory.systemTemp.createTempSync('rohd_fake_systemc_');
    final include = Directory('${installation.path}/include')..createSync();
    final lib = Directory('${installation.path}/lib')..createSync();
    File('${include.path}/systemc.h').writeAsStringSync('');
    final source = File('${installation.path}/fake.cpp')
      ..writeAsStringSync('extern "C" void cxx201703L() {}\n');
    final library = File('${lib.path}/${SystemCToolchain.libraryName}');
    final result = Process.runSync('g++', [
      '-shared',
      '-fPIC',
      source.path,
      '-o',
      library.path,
    ]);
    expect(result.exitCode, 0, reason: result.stderr.toString());
    final failingCompiler = File('${installation.path}/failing_compiler')
      ..writeAsStringSync('#!/bin/sh\nexit 1\n');
    expect(Process.runSync('chmod', ['+x', failingCompiler.path]).exitCode, 0);

    try {
      expect(
        () => SimCompare.checkSystemCVector(
          module,
          const [],
          systemcHome: include.path,
          systemcLib: lib.path,
          requireTool: true,
          cxxExecutable: failingCompiler.path,
          usePrecompiledHeader: false,
        ),
        throwsA(isA<TestFailure>()),
      );
    } finally {
      installation.deleteSync(recursive: true);
    }
  }, testOn: 'linux || mac-os');

  test('SystemC execution failure after PASS fails the affected check',
      () async {
    final module = await _buildModule();
    final executable = SimCompare.buildSystemCVectorExecutable(
      module,
      requireTool: true,
    );
    expect(executable, isNotNull);
    final exe = executable!;
    final originalPath = '${exe.binaryPath}.passing';

    try {
      File(exe.binaryPath).renameSync(originalPath);
      File(exe.binaryPath).writeAsStringSync(
        '#!/bin/sh\n'
        '"$originalPath" "\$@"\n'
        'echo "teardown failed" >&2\n'
        'exit 42\n',
      );
      expect(
        Process.runSync('chmod', ['+x', exe.binaryPath]).exitCode,
        0,
      );

      expect(
        () => SimCompare.checkSystemCVectors(exe, const []),
        throwsA(
          isA<TestFailure>().having(
            (error) => error.message,
            'message',
            allOf(
              contains('Exit status: 42'),
              contains('PASS'),
              contains('teardown failed'),
            ),
          ),
        ),
      );
    } finally {
      exe.cleanup();
    }
  }, testOn: 'linux || mac-os', skip: systemCIntegrationSkip);

  test('SystemC vectors preserve unsigned 64-bit values', () async {
    final module = _Unsigned64BoundaryModule();
    await module.build();
    final executable = SimCompare.buildSystemCVectorExecutable(
      module,
      requireTool: true,
    );
    expect(executable, isNotNull);
    final exe = executable!;
    final highBit = BigInt.one << 63;
    final maxSigned = highBit - BigInt.one;

    try {
      expect(
        SimCompare.runSystemCVectors(exe, [
          Vector({'data': highBit}, {'dataOut': highBit, 'msb': 1}),
        ]),
        isTrue,
        reason: 'The high bit must reach the native SystemC model.',
      );
      expect(
        () => SimCompare.checkSystemCVectors(exe, [
          Vector({'data': maxSigned}, {'dataOut': highBit}),
        ]),
        throwsA(isA<TestFailure>()),
        reason: 'A wrong expected unsigned 64-bit output must not pass.',
      );
    } finally {
      exe.cleanup();
    }
  }, skip: systemCIntegrationSkip);

  test('SystemC vector checks reject four-state values', () async {
    final module = await _buildModule();
    final executable = SimCompare.buildSystemCVectorExecutable(
      module,
      requireTool: true,
    );
    expect(executable, isNotNull);
    final exe = executable!;

    try {
      expect(
        () => SimCompare.checkSystemCVectors(exe, [
          Vector(
            {'dataIn': LogicValue.x},
            {'dataOut': LogicValue.x},
          ),
        ]),
        throwsA(
          isA<ArgumentError>().having(
            (error) => error.message,
            'message',
            contains('Explicitly exclude SystemC with a reason'),
          ),
        ),
      );
    } finally {
      exe.cleanup();
    }
  }, skip: systemCIntegrationSkip);
}
