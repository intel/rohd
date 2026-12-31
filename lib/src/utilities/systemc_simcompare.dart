// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// systemc_simcompare.dart
// SystemC simulation comparison support for SimCompare.
//
// 2026 July 20
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

// SystemC vector execution logs compilation and simulator output for debugging.
// ignore_for_file: avoid_print

part of 'simcompare.dart';

class _SystemCSimCompare {
  /// Cache of compiled SystemC vector-testbench executables keyed by generated
  /// code hash.
  static final _compilationCache = <int, SystemCVectorExecutable>{};

  /// Prefix for SystemC artifacts owned by this test process.
  static final String tempPrefix =
      'tmp_sc_${pid}_${DateTime.now().microsecondsSinceEpoch}_'
      '${Object().hashCode}';

  /// Path to the precompiled header, built lazily on first compilation.
  static String? _pchPath;
  static String? _pchSignature;

  static String _makePchSignature(
    String scHome,
    String scLib,
    String cxxStd,
    String cxxExecutable,
  ) =>
      'systemc_home=$scHome\n'
      'systemc_lib=$scLib\n'
      'cxx_std=$cxxStd\n'
      'cxx=$cxxExecutable\n';

  /// Builds the precompiled header for systemc.h if not already done.
  /// Returns the directory containing systemc.h.gch, or null on failure.
  ///
  /// In CI, the PCH is pre-built by `tool/gh_actions/setup_systemc_pch.sh`
  /// before tests run, so this just finds it on disk. Locally it builds
  /// on first use (safe because local runs are typically sequential).
  static String? _ensurePch(
    String scHome,
    String scLib,
    String cxxStd, {
    String cxxExecutable = 'g++',
  }) {
    final signature = _makePchSignature(
      scHome,
      scLib,
      cxxStd,
      cxxExecutable,
    );
    if (_pchPath != null && _pchSignature == signature) {
      return _pchPath;
    }

    const dir = 'tmp_test';
    const pchDir = '$dir/pch';
    const gchFile = '$pchDir/systemc.h.gch';
    const metadataFile = '$pchDir/systemc.pch';

    // Reuse only a PCH built for the current SystemC installation and ABI.
    // This cache is shared across local runs, which may switch between the
    // CI-installed Accellera library and a system package installation.
    if (File(gchFile).existsSync() &&
        File(metadataFile).existsSync() &&
        File(metadataFile).readAsStringSync() == signature) {
      _pchPath = pchDir;
      _pchSignature = signature;
      return pchDir;
    }

    if (Directory(pchDir).existsSync()) {
      Directory(pchDir).deleteSync(recursive: true);
    }
    Directory(pchDir).createSync(recursive: true);

    // Copy the original header next to the .gch so g++ matches them
    File('$scHome/systemc.h').copySync('$pchDir/systemc.h');

    final args = [
      '-std=$cxxStd',
      '-I$scHome',
      '-x',
      'c++-header',
      '-o',
      gchFile,
      '$scHome/systemc.h',
    ];
    final result = Process.runSync(cxxExecutable, args);
    if (result.exitCode != 0) {
      print('PCH compilation failed (falling back to normal headers):');
      print(result.stderr);
      return null;
    }

    File(metadataFile).writeAsStringSync(signature);
    _pchPath = pchDir;
    _pchSignature = signature;
    return pchDir;
  }

  static bool _systemCIsRequired(bool? requireTool) =>
      requireTool ?? Platform.environment['ROHD_REQUIRE_SYSTEMC'] == '1';

  static void _reportSystemCUnavailable(
    String message, {
    required bool? requireTool,
    required void Function(String) onSkip,
  }) {
    if (_systemCIsRequired(requireTool)) {
      fail(message);
    }
    onSkip(message);
  }

  /// Cleans up all cached SystemC executables and the precompiled header.
  /// Call from `tearDownAll` in tests.
  ///
  /// If [keepPch] is true (the default), the precompiled header is preserved
  /// for faster subsequent runs. Pass `keepPch: false` to remove everything.
  static void cleanupSystemCCache({bool keepPch = true}) {
    _compilationCache.clear();
    _pchPath = null;
    if (kIsWeb) {
      return;
    }
    try {
      final dir = Directory('tmp_test');
      if (dir.existsSync()) {
        for (final entity in dir.listSync()) {
          // Use entity.path (not entity.uri) to get the basename: Directory.uri
          // always appends a trailing slash, making pathSegments.last == "".
          final name = entity.path.split('/').last;

          // Remove only SystemC artifacts owned by this test process. Other
          // test isolates may be compiling or running from the same tmp_test
          // directory concurrently.
          if (name.startsWith(tempPrefix) || name == 'Makefile_sc') {
            entity.deleteSync(recursive: true);
            continue;
          }

          // Remove pch/ directory only when keepPch is false
          if (!keepPch && entity is Directory && entity.path.endsWith('/pch')) {
            entity.deleteSync(recursive: true);
            continue;
          }

          // Leave everything else (iverilog files from parallel tests) alone
        }
      }
    } on Exception catch (_) {}
  }

  /// Compiles a SystemC module into a reusable stdin-driven vector-testbench
  /// executable.
  ///
  /// Returns a [SystemCVectorExecutable] that can be used to run multiple
  /// vector sets without recompilation. Use in `setUpAll` for test groups.
  /// Results are cached — calling this with the same module definition
  /// returns the previously compiled binary.
  static SystemCVectorExecutable? buildSystemCVectorExecutable(
    Module module, {
    String? moduleName,
    String? clockName,
    Set<String> drivenClockNames = const {},
    String? resetName,
    String? systemcHome,
    String? systemcLib,
    bool? requireTool,
    void Function(String) onSkip = markOptionalToolTestSkipped,
    String cxxExecutable = 'g++',
    bool usePrecompiledHeader = true,
    SystemCSynthesizerConfiguration synthesizerConfiguration =
        const SystemCSynthesizerConfiguration(),
  }) {
    if (drivenClockNames.any((name) => module.inputs[name]?.width != 1)) {
      throw ArgumentError.value(drivenClockNames, 'drivenClockNames',
          'Vector-driven clocks must name one-bit module inputs.');
    }
    if (kIsWeb) {
      onSkip('SystemC checks require the Dart VM.');
      return null;
    }

    final toolchain = SystemCToolchain.find(
      include: systemcHome,
      lib: systemcLib,
    );

    if (toolchain == null) {
      _reportSystemCUnavailable(
        'SystemC headers and library were not found. Install SystemC or pass '
        'valid systemcHome and systemcLib paths to run SystemC checks.',
        requireTool: requireTool,
        onSkip: onSkip,
      );
      return null;
    }
    final resolvedHome = toolchain.include;
    final resolvedLib = toolchain.lib;

    final topModule = SystemCSynthesisResult.systemCIdentifier(
      moduleName ?? module.definitionName,
    );
    final generatedSystemC = SystemCService(
      module,
      register: false,
      configuration: synthesizerConfiguration,
    ).output;

    // Check compilation cache
    final cacheKey = Object.hash(
      generatedSystemC,
      resolvedHome,
      resolvedLib,
      cxxExecutable,
      usePrecompiledHeader,
      clockName,
      Object.hashAll(drivenClockNames.toList()..sort()),
    );
    if (_compilationCache.containsKey(cacheKey)) {
      final cached = _compilationCache[cacheKey]!;
      if (!cached._isBuilt || File(cached.binaryPath).existsSync()) {
        return cached;
      }
      // Binary was removed; recompile.
      _compilationCache.remove(cacheKey);
    }

    // Identify clock signals
    final clockSignals = <String>{};
    if (clockName != null) {
      clockSignals.add(clockName);
    }
    for (final input in module.inputs.entries) {
      final name = input.key;
      if (clockSignals.isEmpty && (name == 'clk' || name.contains('clock'))) {
        clockSignals.add(name);
      }
    }
    final promotedClocks = <String>{};
    for (final sub in module.subModules) {
      if (sub is SimpleClockGenerator) {
        final clkSigName = sub.clk.name;
        promotedClocks.add(clkSigName);
        clockSignals.add(clkSigName);
      }
    }
    clockSignals.removeAll(drivenClockNames);

    // Collect ALL module ports for the stdin-driven harness
    final inputPorts = <String, int>{};
    for (final input in module.inputs.entries) {
      if (promotedClocks.contains(input.key)) {
        continue;
      }
      inputPorts[input.key] = input.value.width;
    }
    final outputPorts = <String, int>{};
    for (final output in module.outputs.entries) {
      outputPorts[output.key] = output.value.width;
    }
    final inOutPorts = <String, int>{};
    for (final inOut in module.inOuts.entries) {
      inOutPorts[inOut.key] = inOut.value.width;
    }

    // Generate stdin-driven testbench
    final tb = StringBuffer()
      ..write('''
#include <systemc.h>
#include <iostream>
#include <string>
#include <sstream>
#include <map>
#include <cmath>
using namespace std;

''')
      ..writeln(generatedSystemC)
      ..write('''
int sc_main(int argc, char* argv[]) {
''');

    // Clock
    for (final clkName in clockSignals) {
      final clkIdentifier = SystemCSynthesisResult.systemCIdentifier(clkName);
      tb.writeln(
        '    sc_clock $clkIdentifier'
        '("$clkName", ${Vector._period}, SC_NS);',
      );
    }

    // Signals for all non-clock input ports
    for (final entry in inputPorts.entries) {
      if (clockSignals.contains(entry.key)) {
        continue;
      }
      final identifier = SystemCSynthesisResult.systemCIdentifier(entry.key);
      tb.writeln(
        '    sc_signal<${SystemCSynthesisResult.systemCType(entry.value)}>'
        ' $identifier;',
      );
    }

    // Signals for all output ports
    for (final entry in outputPorts.entries) {
      final identifier = SystemCSynthesisResult.systemCIdentifier(entry.key);
      tb.writeln(
        '    sc_signal<${SystemCSynthesisResult.systemCType(entry.value)}>'
        ' $identifier;',
      );
    }

    // Signals for all inout ports
    for (final entry in inOutPorts.entries) {
      final identifier = SystemCSynthesisResult.systemCIdentifier(entry.key);
      tb.writeln(
        '    sc_signal<${SystemCSynthesisResult.systemCType(entry.value)}>'
        ' $identifier;',
      );
    }

    tb
      ..writeln()
      // DUT instantiation and port binding
      ..writeln('    $topModule dut("dut");');
    for (final name in inputPorts.keys) {
      final identifier = SystemCSynthesisResult.systemCIdentifier(name);
      tb.writeln('    dut.$identifier($identifier);');
    }
    for (final clkName in clockSignals) {
      if (!inputPorts.containsKey(clkName)) {
        final identifier = SystemCSynthesisResult.systemCIdentifier(clkName);
        tb.writeln('    dut.$identifier($identifier);');
      }
    }
    for (final name in outputPorts.keys) {
      final identifier = SystemCSynthesisResult.systemCIdentifier(name);
      tb.writeln('    dut.$identifier($identifier);');
    }
    for (final name in inOutPorts.keys) {
      final identifier = SystemCSynthesisResult.systemCIdentifier(name);
      tb.writeln('    dut.$identifier($identifier);');
    }

    tb.write('''
    int _tb_errors = 0;

    // Initial offset
    sc_start(sc_time(1, SC_NS));

    // Read number of vectors
    int _tb_nvec;
    cin >> _tb_nvec;

    for (int _tb_v = 0; _tb_v < _tb_nvec; _tb_v++) {
''');

    // Read and drive each non-clock input
    final drivableInputs =
        inputPorts.keys.where((k) => !clockSignals.contains(k)).toList();
    for (final name in drivableInputs) {
      final w = inputPorts[name]!;
      final identifier = SystemCSynthesisResult.systemCIdentifier(name);
      if (w >= 64) {
        // BigInt — read as hex string
        tb
          ..writeln('        { string _h; cin >> _h;')
          ..writeln('          sc_biguint<$w> _v(_h.c_str());')
          ..writeln('          $identifier.write(_v); }');
      } else {
        tb
          ..writeln('        { uint64_t _v; cin >> _v;')
          ..writeln('          $identifier.write(_v); }');
      }
    }
    for (final entry in inOutPorts.entries) {
      final name = entry.key;
      final w = entry.value;
      final identifier = SystemCSynthesisResult.systemCIdentifier(name);
      tb.writeln('        { int _drive; cin >> _drive;');
      if (w >= 64) {
        tb
          ..writeln('          if (_drive) { string _h; cin >> _h;')
          ..writeln('            sc_biguint<$w> _v(_h.c_str());')
          ..writeln('            $identifier.write(_v); } }');
      } else {
        tb
          ..writeln('          if (_drive) { uint64_t _v; cin >> _v;')
          ..writeln('            $identifier.write(_v); } }');
      }
    }

    // Advance to check point
    tb.write('''
        sc_start(sc_time(${Vector._offset}, SC_NS));

        // Read number of outputs to check
        int _tb_nchk;
        cin >> _tb_nchk;

        for (int _tb_c = 0; _tb_c < _tb_nchk; _tb_c++) {
            string _tb_pn;
            cin >> _tb_pn;
''');

    // Generate if-else chain for each output and inout port
    var first = true;
    final checkablePorts = {...outputPorts, ...inOutPorts};
    for (final entry in checkablePorts.entries) {
      final name = entry.key;
      final w = entry.value;
      final identifier = SystemCSynthesisResult.systemCIdentifier(name);
      final ifKey = first ? 'if' : '} else if';
      first = false;
      tb.writeln('            $ifKey (_tb_pn == "$name") {');
      if (w >= 64) {
        tb
          ..writeln('                string _h; cin >> _h;')
          ..writeln('                sc_biguint<$w> _tb_exp(_h.c_str());')
          ..writeln(
            '                if ($identifier.read() != _tb_exp) {',
          );
      } else {
        tb
          ..writeln('                uint64_t _tb_exp; cin >> _tb_exp;')
          ..writeln(
            '                if ($identifier.read() != _tb_exp) {',
          );
      }
      tb
        ..writeln(
          '                    cout << "ERROR vector " << _tb_v'
          ' << ": expected $name=" << _tb_exp'
          ' << ", got " << $identifier.read() << endl;',
        )
        ..writeln('                    _tb_errors++;')
        ..writeln('                }');
    }
    if (checkablePorts.isNotEmpty) {
      tb
        ..writeln('            } else {')
        ..writeln('                string _d; cin >> _d; // skip unknown')
        ..writeln('            }');
    }

    tb.write('''
        }

        sc_start(sc_time(${Vector._period - Vector._offset}, SC_NS));
    }

    if (_tb_errors == 0) {
        cout << "PASS" << endl;
    } else {
        cout << "FAIL: " << _tb_errors << " errors" << endl;
    }
    return _tb_errors > 0 ? 1 : 0;
}
''');

    final testbenchCode = tb.toString();

    // Detect C++ standard for this installation
    final cxxStd = toolchain.cxxStandard;

    // What the compilation depends on: the compiler, the standard, the
    // SystemC library and the source. A precompiled header changes how long
    // it takes and not what it produces.
    final identity = [
      _NativeResults.version(cxxExecutable, const ['--version']) ??
          cxxExecutable,
      '-std=$cxxStd',
      _libraryIdentity(resolvedLib),
      _NativeResults.timeless(testbenchCode),
    ];
    final reusable = !_NativeResults.reads(testbenchCode);

    ({String binaryPath, String cppFile}) compile() {
      // Write and compile
      const dir = 'tmp_test';
      Directory(dir).createSync(recursive: true);
      final compileDir = Directory(dir)
          .createTempSync('${tempPrefix}_${generatedSystemC.hashCode}_');
      final tmpCppFile = '${compileDir.path}/main.cpp';
      final tmpOutput = '${compileDir.path}/sim';
      File(tmpCppFile).writeAsStringSync(testbenchCode);

      // Build precompiled header on first use
      final pchDir = usePrecompiledHeader && !Platform.isMacOS
          ? _ensurePch(
              resolvedHome,
              resolvedLib,
              cxxStd,
              cxxExecutable: cxxExecutable,
            )
          : null;
      final pchArgs = pchDir != null ? ['-I$pchDir'] : <String>[];

      final compileArgs = [
        '-std=$cxxStd',
        '-pipe',
        ...pchArgs,
        '-I$resolvedHome',
        '-o',
        tmpOutput,
        tmpCppFile,
        '-L$resolvedLib',
        if (Platform.isMacOS) '-Wl,-rpath,$resolvedLib',
        '-lsystemc',
      ];
      final compileResult = Process.runSync(cxxExecutable, compileArgs);
      expect(
        compileResult.exitCode,
        0,
        reason: 'SystemC compilation failed with $cxxExecutable '
            '${compileArgs.join(' ')}:\n'
            '${compileResult.stdout}\n${compileResult.stderr}',
      );
      if (reusable) {
        _NativeResults.record('systemc', identity);
      }
      return (binaryPath: tmpOutput, cppFile: tmpCppFile);
    }

    final exe = SystemCVectorExecutable._(
      build: compile,
      identity: identity,
      reusable: reusable,
      scLib: resolvedLib,
      clockSignals: clockSignals,
      inputPorts: inputPorts,
      outputPorts: outputPorts,
      inOutPorts: inOutPorts,
    );
    // A compilation recorded as having succeeded is left until its binary
    // is needed, which it is not when the vectors run are recorded too.
    if (!reusable || _NativeResults.passed('systemc', identity) == null) {
      exe._ensureBuilt();
    }
    _compilationCache[cacheKey] = exe;
    return exe;
  }

  /// Which SystemC library is installed at [scLib]: the file its shared
  /// library resolves to, and its size.
  static String _libraryIdentity(String scLib) {
    try {
      final library =
          File(File('$scLib/libsystemc.so').resolveSymbolicLinksSync());
      return '${library.uri.pathSegments.last} ${library.lengthSync()}';
    } on FileSystemException {
      return scLib;
    }
  }

  /// Runs [vectors] against a pre-compiled [SystemCVectorExecutable].
  ///
  /// Returns `true` if all vectors pass.
  static bool runSystemCVectors(
    SystemCVectorExecutable exe,
    List<Vector> vectors,
  ) {
    final result = _runSystemCVectors(exe, vectors);
    if (!result.passed) {
      print(result.diagnostics);
    }
    return result.passed;
  }

  /// Executes [vectors] and retains diagnostics for assertion failures.
  static _SystemCVectorRunResult _runSystemCVectors(
    SystemCVectorExecutable exe,
    List<Vector> vectors,
  ) {
    if (vectors.any(
        (vector) => vector.inputValues.keys.any(exe.clockSignals.contains))) {
      throw ArgumentError('Explicit clock vectors require an executable built '
          'with those clocks in drivenClockNames.');
    }
    _validateTwoStateVectors(exe, vectors);

    // Build stdin data
    final sb = StringBuffer()..writeln(vectors.length);

    final drivableInputs = exe.inputPorts.keys
        .where((k) => !exe.clockSignals.contains(k))
        .toList();

    // Track last-driven values (persist across vectors like iverilog)
    final lastValues = <String, String>{
      for (final name in drivableInputs) name: '0',
    };

    for (final vector in vectors) {
      // Update last-driven values with this vector's inputs
      for (final name in drivableInputs) {
        final value = vector.inputValues[name];
        if (value != null) {
          final w = exe.inputPorts[name]!;
          if (w >= 64) {
            final lv = LogicValue.of(value, width: w);
            var hex = lv.toBigInt().toUnsigned(w).toRadixString(16);
            // A leading 0 digit keeps SystemC from reading a hex string whose
            // first digit has its top bit set as negative, sign-extending it.
            hex = '0$hex';
            lastValues[name] = '0x$hex';
          } else {
            lastValues[name] = '${_systemcIntValue(value, w)}';
          }
        }
      }
      // Write all input values (using persisted values for unspecified)
      for (final name in drivableInputs) {
        sb.write('${lastValues[name]} ');
      }
      for (final name in exe.inOutPorts.keys) {
        final value = vector.inputValues[name];
        if (value != null) {
          final w = exe.inOutPorts[name]!;
          final formattedValue = w >= 64
              ? _systemcHexValue(value, w)
              : '${_systemcIntValue(value, w)}';
          lastValues[name] = formattedValue;
        }
        final lastValue = lastValues[name];
        if (lastValue == null) {
          sb.write('0 ');
        } else {
          sb.write('1 $lastValue ');
        }
      }
      sb.writeln();

      // Write expected outputs: count then name/value pairs.
      final checks = <String, String>{};
      for (final entry in vector.expectedOutputValues.entries) {
        final name = entry.key;
        final checkablePorts = {...exe.outputPorts, ...exe.inOutPorts};
        final w = checkablePorts[name]!;
        if (w >= 64) {
          checks[name] = _systemcHexValue(entry.value, w);
        } else {
          checks[name] = '${_systemcIntValue(entry.value, w)}';
        }
      }
      sb.write('${checks.length} ');
      for (final entry in checks.entries) {
        sb.write('${entry.key} ${entry.value} ');
      }
      sb.writeln();
    }

    // Running a binary that exists costs little; compiling it is what is
    // worth avoiding. So a recorded run is used only while nothing has
    // needed the binary, and a binary that has been built is always run.
    final identity = [...exe._identity, sb.toString()];
    if (!exe._isBuilt &&
        exe._reusable &&
        _NativeResults.passed('systemc', identity) != null) {
      return const _SystemCVectorRunResult.success();
    }
    if (!File(exe.binaryPath).existsSync()) {
      return _SystemCVectorRunResult.failure(
        'SystemC binary not found: ${exe.binaryPath}',
      );
    }

    // Write vectors to a unique temp file, redirect as stdin.
    final stdinDir = Directory('tmp_test').createTempSync('sc_input_');
    final stdinFile = '${stdinDir.path}/input.txt';
    late final ProcessResult result;
    try {
      File(stdinFile).writeAsStringSync(sb.toString());

      result = Process.runSync(
        'sh',
        ['-c', '${exe.binaryPath} < $stdinFile'],
        environment: {
          if (Platform.isMacOS)
            'DYLD_LIBRARY_PATH': exe.scLib
          else
            'LD_LIBRARY_PATH': exe.scLib,
          'SC_COPYRIGHT_MESSAGE': 'DISABLE',
        },
      );
    } finally {
      if (stdinDir.existsSync()) {
        stdinDir.deleteSync(recursive: true);
      }
    }

    final stdout = result.stdout.toString();
    final stderr = result.stderr.toString();

    final passed = result.exitCode == 0 &&
        stdout.contains('PASS') &&
        !stdout.contains('FAIL');
    if (!passed) {
      return _SystemCVectorRunResult.failure(
        'SystemC vector execution failed.\n'
        'Command: ${exe.binaryPath}\n'
        'Exit status: ${result.exitCode}\n'
        'stdout:\n$stdout\n'
        'stderr:\n$stderr',
      );
    }
    if (exe._reusable) {
      _NativeResults.record('systemc', identity);
    }
    return const _SystemCVectorRunResult.success();
  }

  static void _validateTwoStateVectors(
    SystemCVectorExecutable exe,
    List<Vector> vectors,
  ) {
    final inputWidths = {...exe.inputPorts, ...exe.inOutPorts};
    final outputWidths = {...exe.outputPorts, ...exe.inOutPorts};

    void validate(
      Map<String, dynamic> values,
      Map<String, int> widths,
      int vectorIndex,
      String kind,
    ) {
      for (final entry in values.entries) {
        final width = widths[entry.key];
        if (width == null) {
          continue;
        }
        final value = LogicValue.of(entry.value, width: width);
        if (!value.isValid) {
          throw ArgumentError(
            'SystemC vector checks require two-state values, but vector '
            '$vectorIndex $kind "${entry.key}" contains X or Z. Explicitly '
            'exclude SystemC with a reason in shared checks that require '
            'four-state semantics.',
          );
        }
      }
    }

    for (final (index, vector) in vectors.indexed) {
      validate(vector.inputValues, inputWidths, index, 'input');
      validate(
        vector.expectedOutputValues,
        outputWidths,
        index,
        'expected output',
      );
    }
  }

  /// Convenience: runs [vectors] against a pre-compiled executable and
  /// asserts the result.
  static void checkSystemCVectors(
    SystemCVectorExecutable exe,
    List<Vector> vectors,
  ) {
    final result = _runSystemCVectors(exe, vectors);
    expect(result.passed, true, reason: result.diagnostics);
  }

  /// Converts a value to an integer for stdin.
  static int _systemcIntValue(dynamic value, int width) {
    if (value is int) {
      return value;
    }
    if (value is LogicValue) {
      if (!value.isValid) {
        return 0;
      }
      return value.toBigInt().toUnsigned(width).toInt();
    }
    if (value is BigInt) {
      return value.toUnsigned(width).toInt();
    }
    if (value is String) {
      final lv = LogicValue.of(value, width: width);
      if (!lv.isValid) {
        return 0;
      }
      return lv.toBigInt().toUnsigned(width).toInt();
    }
    return 0;
  }

  /// Converts a value to a hex string for stdin.
  static String _systemcHexValue(dynamic value, int width) {
    final lv = LogicValue.of(value, width: width);
    var hex = lv.toBigInt().toUnsigned(width).toRadixString(16);
    // A leading 0 digit keeps SystemC from reading a hex string whose
    // first digit has its top bit set as negative, sign-extending it.
    hex = '0$hex';
    return '0x$hex';
  }

  /// Executes [vectors] against a SystemC simulator compiled with g++ and
  /// checks that it passes (single-shot, compiles each time).
  static bool checkSystemCVector(
    Module module,
    List<Vector> vectors, {
    String? moduleName,
    bool dontDeleteTmpFiles = false,
    String? clockName,
    String? resetName,
    String? systemcHome,
    String? systemcLib,
    bool buildOnly = false,
    bool? requireTool,
    void Function(String) onSkip = markOptionalToolTestSkipped,
    String cxxExecutable = 'g++',
    bool usePrecompiledHeader = true,
    SystemCSynthesizerConfiguration synthesizerConfiguration =
        const SystemCSynthesizerConfiguration(),
  }) {
    if (buildOnly) {
      // Just verify SystemC code generation succeeds
      SystemCService(
        module,
        register: false,
        configuration: synthesizerConfiguration,
      ).output;
      return true;
    }
    final exe = buildSystemCVectorExecutable(
      module,
      moduleName: moduleName,
      clockName: clockName,
      drivenClockNames: {
        for (final vector in vectors)
          for (final name in vector.inputValues.keys)
            if (module.inputs.containsKey(name) &&
                (name == clockName || name == 'clk' || name.contains('clock')))
              name,
      },
      resetName: resetName,
      systemcHome: systemcHome,
      systemcLib: systemcLib,
      requireTool: requireTool,
      onSkip: onSkip,
      cxxExecutable: cxxExecutable,
      usePrecompiledHeader: usePrecompiledHeader,
      synthesizerConfiguration: synthesizerConfiguration,
    );
    if (exe == null) {
      return false;
    }
    try {
      checkSystemCVectors(exe, vectors);
      return true;
    } finally {
      if (!dontDeleteTmpFiles) {
        // Single-shot path: clean up this process's compiled artifacts now so
        // tests that call checkSystemCVector do not require a tearDownAll.
        // The PCH is kept to avoid rebuilding it for subsequent calls.
        cleanupSystemCCache();
      }
    }
  }

  /// Legacy API — returns bool.
  static bool systemcVector(
    Module module,
    List<Vector> vectors, {
    String? moduleName,
    bool dontDeleteTmpFiles = false,
    String? clockName,
    String? resetName,
    String? systemcHome,
    String? systemcLib,
    bool buildOnly = false,
    bool? requireTool,
    void Function(String) onSkip = markOptionalToolTestSkipped,
    String cxxExecutable = 'g++',
    bool usePrecompiledHeader = true,
    SystemCSynthesizerConfiguration synthesizerConfiguration =
        const SystemCSynthesizerConfiguration(),
  }) {
    if (buildOnly) {
      SystemCService(
        module,
        register: false,
        configuration: synthesizerConfiguration,
      ).output;
      return true;
    }
    final exe = buildSystemCVectorExecutable(
      module,
      moduleName: moduleName,
      clockName: clockName,
      resetName: resetName,
      systemcHome: systemcHome,
      systemcLib: systemcLib,
      requireTool: requireTool,
      onSkip: onSkip,
      cxxExecutable: cxxExecutable,
      usePrecompiledHeader: usePrecompiledHeader,
      synthesizerConfiguration: synthesizerConfiguration,
    );
    if (exe == null) {
      return false;
    }
    return runSystemCVectors(exe, vectors);
  }

  /// Runs the ROHD simulation using [stimulus], records input/output values
  /// at every posedge of [clk], then replays the captured vectors through
  /// the SystemC-synthesized version of [module] and compares results.
  static Future<bool> systemcSimCompare(
    Module module,
    Logic clk, {
    required Future<void> Function() stimulus,
    List<String>? inputNames,
    List<String>? outputNames,
    String? clockName,
    String? resetName,
    bool dontDeleteTmpFiles = false,
    String? systemcHome,
    String? systemcLib,
    bool? requireTool,
    void Function(String) onSkip = markOptionalToolTestSkipped,
    String cxxExecutable = 'g++',
    bool usePrecompiledHeader = true,
    SystemCSynthesizerConfiguration synthesizerConfiguration =
        const SystemCSynthesizerConfiguration(),
  }) async {
    // Determine which signals to record
    final clkName = clockName ??
        module.inputs.keys.firstWhere(
          (n) => n == 'clk' || n.contains('clock'),
          orElse: () => 'clk',
        );

    final inputs =
        inputNames ?? module.inputs.keys.where((n) => n != clkName).toList();
    final outputs = outputNames ?? module.outputs.keys.toList();

    // Record snapshots at each posedge.
    // Use previousValue for outputs — this gives us the output state from
    // BEFORE the clock edge, which matches what the SystemC testbench sees
    // when it checks at offset (before the posedge).
    // Use current value for inputs — these are the values being presented
    // to the DUT when the clock edge fires.
    final recordings = <Vector>[];

    clk.posedge.listen((_) {
      // Sample inputs (current value — what's being driven now)
      final inputValues = <String, dynamic>{};
      for (final name in inputs) {
        final sig = module.input(name);
        final val = sig.value;
        inputValues[name] = val.isValid ? val.toBigInt().toInt() : 0;
      }

      // Sample outputs using previousValue — the settled output
      // from before this tick started, which is what a testbench
      // checking before the clock edge would observe.
      final outputValues = <String, dynamic>{};
      for (final name in outputs) {
        final sig = module.output(name);
        final prev = sig.previousValue;
        if (prev != null && prev.isValid) {
          outputValues[name] = prev.toBigInt().toInt();
        }
        // Skip null/x/z — no check for this output
      }

      recordings.add(Vector(inputValues, outputValues));
    });

    // Run the user's stimulus setup
    await stimulus();

    // Run the ROHD simulation
    await Simulator.run();

    if (recordings.length < 2) {
      print(
        'Warning: only ${recordings.length} clock edges recorded,'
        ' need at least 2 for comparison',
      );
      return true;
    }

    // No shifting needed — previousValue already gives us the output
    // state from before the posedge, which matches systemcVector's
    // check-before-edge timing. Just pass recordings directly as vectors.

    // Run through SystemC
    return systemcVector(
      module,
      recordings,
      clockName: clkName,
      resetName: resetName,
      dontDeleteTmpFiles: dontDeleteTmpFiles,
      systemcHome: systemcHome,
      systemcLib: systemcLib,
      requireTool: requireTool,
      onSkip: onSkip,
      cxxExecutable: cxxExecutable,
      usePrecompiledHeader: usePrecompiledHeader,
      synthesizerConfiguration: synthesizerConfiguration,
    );
  }
}

/// Holds the compiled state of a native SystemC vector-testbench executable for
/// reuse across tests.
class SystemCVectorExecutable {
  String? _binaryPath;
  late String _cppFile;

  /// Writes and compiles the source, giving where the results are.
  final ({String binaryPath, String cppFile}) Function() _build;

  /// What the compilation depends on; see `buildSystemCVectorExecutable`.
  final List<String> _identity;

  /// Whether results of this executable may be kept between runs.
  final bool _reusable;

  /// Whether the source has been compiled. It is left uncompiled while the
  /// same compilation is recorded as having succeeded and nothing has asked
  /// for the binary.
  bool get _isBuilt => _binaryPath != null;

  void _ensureBuilt() {
    if (!_isBuilt) {
      final built = _build();
      _binaryPath = built.binaryPath;
      _cppFile = built.cppFile;
    }
  }

  /// Path to the compiled binary, compiling it if that has not been done.
  String get binaryPath {
    _ensureBuilt();
    return _binaryPath!;
  }

  /// Path to the generated C++ source, written if that has not been done.
  String get cppFile {
    _ensureBuilt();
    return _cppFile;
  }

  /// Path to the SystemC library directory.
  final String scLib;

  /// Clock signal names.
  final Set<String> clockSignals;

  /// Input port names and widths (excluding promoted clocks).
  final Map<String, int> inputPorts;

  /// Output port names and widths.
  final Map<String, int> outputPorts;

  /// Inout port names and widths.
  final Map<String, int> inOutPorts;

  SystemCVectorExecutable._({
    required ({String binaryPath, String cppFile}) Function() build,
    required List<String> identity,
    required bool reusable,
    required this.scLib,
    required this.clockSignals,
    required this.inputPorts,
    required this.outputPorts,
    required this.inOutPorts,
  })  : _build = build,
        _identity = identity,
        _reusable = reusable;

  /// Deletes the compiled binary and source.
  void cleanup() {
    if (!_isBuilt) {
      return;
    }
    void tryDelete(String path) {
      final f = File(path);
      if (f.existsSync()) {
        f.deleteSync();
      }
    }

    try {
      final compileDir = File(cppFile).parent;
      if (compileDir.existsSync() &&
          compileDir.uri.pathSegments.last.startsWith(
            _SystemCSimCompare.tempPrefix,
          )) {
        compileDir.deleteSync(recursive: true);
        return;
      }
      tryDelete(cppFile);
      tryDelete(binaryPath);
    } on Exception catch (_) {}
  }
}

class _SystemCVectorRunResult {
  final bool passed;
  final String diagnostics;

  const _SystemCVectorRunResult.success()
      : passed = true,
        diagnostics = '';

  const _SystemCVectorRunResult.failure(this.diagnostics) : passed = false;
}
