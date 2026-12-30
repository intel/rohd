// Copyright (C) 2021-2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// systemc_synthesis_result.dart
// Definition for SystemCSynthesisResult
//
// 2026 May
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:math';

import 'package:collection/collection.dart';
import 'package:meta/meta.dart';
import 'package:rohd/rohd.dart';
import 'package:rohd/src/modules/conditionals/always.dart';
import 'package:rohd/src/synthesizers/systemc/systemc_synth_module_definition.dart';
import 'package:rohd/src/synthesizers/systemc/systemc_synth_sub_module_instantiation.dart';
import 'package:rohd/src/synthesizers/systemc/systemc_synthesizer_configuration.dart';
import 'package:rohd/src/synthesizers/utilities/generated_code_references.dart';
import 'package:rohd/src/synthesizers/utilities/utilities.dart';
import 'package:rohd/src/utilities/sanitizer.dart';

/// A [SynthesisResult] representing a conversion of a [Module] to SystemC.
@internal
class SystemCSynthesisResult extends SynthesisResult {
  /// A cached copy of the generated ports.
  late final String _portsString;

  /// A cached copy of the generated module body (used for matching).
  late final String _moduleBodyString;

  /// The main [SynthModuleDefinition] for this.
  final SynthModuleDefinition _synthModuleDefinition;

  @override
  List<Module> get supportingModules =>
      _synthModuleDefinition.supportingModules;

  // Cached sections for final assembly
  late final String _internalSigs;
  late final String _subMembers;
  late final String _ctorBody;
  late final String _methodBodies;

  /// Creates a new [SystemCSynthesisResult] for the given [module].
  SystemCSynthesisResult(super.module, super.getInstanceTypeOfModule)
      : _synthModuleDefinition = SystemCSynthModuleDefinition(module) {
    _findClockResetSignals();
    _portsString = _systemCPorts();
    _buildModuleBody(getInstanceTypeOfModule);
    _moduleBodyString = '$_internalSigs|$_subMembers|$_ctorBody|$_methodBodies';
  }

  @override
  bool matchesImplementation(SynthesisResult other) =>
      other is SystemCSynthesisResult &&
      other._portsString == _portsString &&
      other._moduleBodyString == _moduleBodyString;

  @override
  int get matchHashCode => _portsString.hashCode ^ _moduleBodyString.hashCode;

  @override
  List<SynthFileContents> toSynthFileContents() => List.unmodifiable([
        SynthFileContents(
          name: instanceTypeName,
          description: 'SystemC module definition for $instanceTypeName',
          contents: _toSystemC(),
        ),
      ]);

  // ────────────────────────────────────────────────────────────────────
  // Line/column position tracking for debug tracing
  // ────────────────────────────────────────────────────────────────────

  /// SystemC line map: signal/instance name → list of `'line:col'` positions
  /// in the generated SystemC output (both 1-based).
  ///
  /// Each name's list contains the first occurrence (the declaration / port /
  /// submodule member line) followed by each assignment LHS line where that
  /// name appears on the left of `=` in a method body. Positions are in
  /// textual (source) order; consumers that need the "assignments first,
  /// declaration last" convention should reorder at emit time.
  ///
  /// Populated by [_buildScLineMap] after the final text is assembled.
  /// Keys match the names used in the FLC trace data: canonical signal
  /// names (from [SynthLogic.name]) for signals and
  /// [Module.uniqueInstanceName] for submodule instances.
  Map<String, List<String>> get scLineMap => Map.unmodifiable(
        _scLineMap.map((k, v) => MapEntry(k, List<String>.unmodifiable(v))),
      );
  final Map<String, List<String>> _scLineMap = {};

  /// Walks the already-generated [scText] counting newlines, and records
  /// the 1-based `line:col` of each signal declaration, port, submodule
  /// instance member, and assignment LHS.
  ///
  /// This mirrors the approach used by the SystemVerilog synthesizer's
  /// `_buildSvLineMap` in the `source_debug` branch, enabling the
  /// `SourceTracer` to emit FLC data with both SV and SC positions.
  void _buildScLineMap(String scText) {
    _scLineMap.clear();

    final targets = <String>{
      for (final sig in _synthModuleDefinition.inputs) sig.name,
      for (final sig in _synthModuleDefinition.outputs) sig.name,
      for (final sig in _synthModuleDefinition.inOuts) sig.name,
      for (final sig in _synthModuleDefinition.internalSignals.where(
        (e) => e.needsDeclaration,
      ))
        sig.name,
      for (final smi in _synthModuleDefinition.subModuleInstantiations.where(
        (s) => s.needsInstantiation,
      ))
        smi.name,
      ..._arrayElementsWritten.keys.where((e) => !_packedElements.contains(e)),
    };

    if (targets.isEmpty) {
      return;
    }

    final targetsByIdentifier = <String, Set<String>>{};
    for (final target in targets) {
      (targetsByIdentifier[_scName(target)] ??= {}).add(target);
    }

    final outputBoundNames = <String>{
      for (final smi in _synthModuleDefinition.subModuleInstantiations)
        if (!_isHandledInline(smi as SystemCSynthSubModuleInstantiation))
          for (final entry in smi.outputMapping.entries)
            if (!entry.value.declarationCleared && !entry.value.isConstant)
              _scName(entry.value.name),
    };

    // Single-pass: tokenize each line once, check tokens against target set.
    // Record the first occurrence (declaration) and any subsequent occurrence
    // that is an assignment LHS (identifier followed by `=` but not `==`).
    final identRe = RegExp(r'[A-Za-z_]\w*');
    var lineNum = 1;
    var lineStart = 0;
    final len = scText.length;

    for (var i = 0; i <= len; i++) {
      if (i == len || scText[i] == '\n') {
        final lineText = scText.substring(lineStart, i);
        for (final match in identRe.allMatches(lineText)) {
          final word = match.group(0)!;
          // A levelized method assigns a signal's local value; that is
          // where the signal is assigned, at the signal's name.
          if (word.startsWith(_localPrefix)) {
            final names =
                targetsByIdentifier[word.substring(_localPrefix.length)];
            final list = names?.length == 1 ? _scLineMap[names!.single] : null;
            final column = match.start + _localPrefix.length + 1;
            final pos = '$lineNum:$column';
            final declaration = RegExp(r'(bool|>)\s+$')
                .hasMatch(lineText.substring(0, match.start));
            if (list != null &&
                !declaration &&
                _isAssignmentLhs(lineText, match.end) &&
                !list.contains(pos)) {
              list.add(pos);
            }
            continue;
          }
          final names = targetsByIdentifier[word];
          if (names == null || names.length != 1) {
            continue;
          }
          final name = names.single;
          final pos = '$lineNum:${match.start + 1}';
          final list = _scLineMap[name];
          if (list == null) {
            // First occurrence — declaration / port / sub-module member.
            _scLineMap[name] = [pos];
          } else if (_isAssignmentLhs(lineText, match.end) &&
              !list.contains(pos)) {
            // Subsequent occurrence on an assignment LHS — record it.
            list.add(pos);
          } else if (outputBoundNames.contains(word) &&
              _isOutputBindingArg(lineText, match.start, match.end) &&
              !list.contains(pos)) {
            list.add(pos);
          }
        }
        lineNum++;
        lineStart = i + 1;
      }
    }

    final arrayExpressions = <String, Set<String>>{};
    for (final signal in _synthModuleDefinition.internalSignals) {
      if ((signal is SynthLogicArrayElement ||
              signal is SynthLogicArrayStructureElement) &&
          !signal.declarationCleared &&
          signal.replacement == null) {
        final read = _arrayElementReadExpr(signal);
        final root = _sensitivityName(signal);
        // A levelized method reads the array from its local.
        for (final expression in [
          read,
          read.replaceAll('$root.read()', '$_localPrefix$root'),
        ]) {
          (arrayExpressions[expression] ??= {}).add(signal.name);
        }
      }
    }
    for (final entry
        in generatedCodeReferencePositions(scText, arrayExpressions.keys)
            .entries) {
      for (final name in arrayExpressions[entry.key]!) {
        _scLineMap.putIfAbsent(name, () => [entry.value]);
      }
    }
  }

  static final RegExp _portCallPrefixRe = RegExp(r'\.\w+\($');

  static bool _isOutputBindingArg(String lineText, int start, int end) =>
      end < lineText.length &&
      lineText[end] == ')' &&
      _portCallPrefixRe.hasMatch(lineText.substring(0, start));

  /// Returns true if the identifier ending at [afterIdent] in [lineText] is
  /// followed (after optional whitespace) by a single `=` (and not `==`).
  static bool _isAssignmentLhs(String lineText, int afterIdent) {
    var j = afterIdent;
    while (j < lineText.length &&
        (lineText.codeUnitAt(j) == 0x20 || lineText.codeUnitAt(j) == 0x09)) {
      j++;
    }
    if (j >= lineText.length || lineText[j] != '=') {
      return false;
    }
    if (j + 1 < lineText.length && lineText[j + 1] == '=') {
      return false;
    }
    return true;
  }

  // ────────────────────────────────────────────────────────────────────
  // Clock/reset detection
  // ────────────────────────────────────────────────────────────────────

  /// Internal clock signals promoted to ports (from SimpleClockGenerator).
  late final Set<String> _promotedClockSignals;

  /// Pre-scans sub-module instantiations to identify clock/reset signals
  /// and internal clocks that should be promoted to ports.
  void _findClockResetSignals() {
    final promotedClocks = <String>{};
    for (final ssmi in _synthModuleDefinition.subModuleInstantiations) {
      final m = ssmi.module;
      // Detect SimpleClockGenerator and promote its output to a port
      if (m is SimpleClockGenerator) {
        for (final entry in ssmi.outputMapping.entries) {
          promotedClocks.add(entry.value.name);
        }
      }
    }
    _promotedClockSignals = promotedClocks;
  }

  // ────────────────────────────────────────────────────────────────────
  // Type mapping
  // ────────────────────────────────────────────────────────────────────

  /// Sanitize a signal/port name to be a valid C++ identifier.
  /// Replaces `[N]` with `_N_` (LogicArray element indexing).
  static String systemCIdentifier(String name) => Sanitizer.sanitizeCpp(
        name.replaceAllMapped(RegExp(r'\[(\d+)\]'), (m) => '_${m[1]}_'),
      );

  static String _scName(String name) => systemCIdentifier(name);

  /// Maps a signal width to the appropriate SystemC data type.
  static String systemCType(int width) {
    // Empty signals need a bindable placeholder; their read expressions are 0.
    if (width == 0 || width == 1) {
      return 'bool';
    } else if (width <= 64) {
      return 'sc_uint<$width>';
    } else {
      return 'sc_biguint<$width>';
    }
  }

  /// SystemC input port type for a given width.
  static String systemCInType(int width) => 'sc_in<${systemCType(width)}>';

  /// SystemC output port type for a given width.
  static String systemCOutType(int width) => 'sc_out<${systemCType(width)}>';

  /// SystemC inout port type for a given width.
  static String systemCInOutType(int width) =>
      'sc_inout<${systemCType(width)}>';

  /// SystemC signal type for a given width.
  static String systemCSignalType(int width) =>
      'sc_signal<${systemCType(width)}>';

  // ────────────────────────────────────────────────────────────────────
  // Port declarations
  // ────────────────────────────────────────────────────────────────────

  String _systemCPorts() {
    final lines = <String>[];
    for (final sig in _synthModuleDefinition.inputs) {
      final n = _scName(sig.name);
      lines.add('  ${systemCInType(sig.width)} $n{"$n"};');
    }
    // Promote internal clock signals (from SimpleClockGenerator) to ports
    for (final clkName in _promotedClockSignals) {
      final n = _scName(clkName);
      lines.add('  ${systemCInType(1)} $n{"$n"};');
    }
    for (final sig in _synthModuleDefinition.outputs) {
      final n = _scName(sig.name);
      lines.add('  ${systemCOutType(sig.width)} $n{"$n"};');
    }
    for (final sig in _synthModuleDefinition.inOuts) {
      final n = _scName(sig.name);
      lines.add('  ${systemCInOutType(sig.width)} $n{"$n"};');
    }
    return lines.join('\n');
  }

  // ────────────────────────────────────────────────────────────────────
  // Internal signals
  // ────────────────────────────────────────────────────────────────────

  String _buildInternalSignals() {
    final declarations = <String>[];
    for (final sig in _synthModuleDefinition.internalSignals
        .where((e) => e.needsDeclaration)
        .where((e) => !_promotedClockSignals.contains(e.name))
        .sorted((a, b) => a.name.compareTo(b.name))) {
      final n = _scName(sig.name);
      if (_localOnlySignals.contains(n)) {
        continue;
      }
      declarations.add('  ${systemCSignalType(sig.width)} $n{"$n"};');
    }

    // Declare individual signals for array elements that are written to
    // (FlipFlop/Sequential outputs targeting array elements).
    for (final elemName in _arrayElementsWritten.keys
        .where((e) => !_packedElements.contains(e))) {
      final n = _scName(elemName);
      final width = _arrayElementsWritten[elemName]!;
      declarations.add('  ${systemCSignalType(width)} $n{"$n"};');
    }
    declarations.addAll(_inputBindingSignals);
    return declarations.join('\n');
  }

  /// Maps array element names (e.g. "delayLine[0]") to their widths.
  /// These need separate signal declarations because SystemC can't do
  /// partial writes to sc_signal.
  late final Map<String, int> _arrayElementsWritten =
      _findArrayElementsWritten();

  /// Returns whether [synthLogic] needs a local signal for an input binding.
  ///
  /// SystemC ports bind to channels, while array element selections have no
  /// independent channel. Elements already materialized for a write can be
  /// bound directly.
  bool _requiresInputBindingBridge(SynthLogic synthLogic) {
    if (synthLogic is! SynthLogicArrayElement &&
        synthLogic is! SynthLogicArrayStructureElement) {
      return false;
    }
    return !_arrayElementsWritten.containsKey(synthLogic.name);
  }

  /// Groups array elements by parent: parentName → list of (index, elemWidth).
  late final Map<String, List<({int index, int width, String elemName})>>
      _arrayElementsByParent = _groupArrayElementsByParent();

  Map<String, int> _findArrayElementsWritten() {
    final result = <String, int>{};

    void addIfArrayElement(SynthLogic sl) {
      if (sl is SynthLogicArrayElement) {
        result[sl.name] = sl.logic.width;
      } else if (sl is SynthLogicArrayStructureElement) {
        result[sl.name] = sl.logic.width;
      }
    }

    for (final ssmi in _synthModuleDefinition.subModuleInstantiations) {
      final m = ssmi.module;

      // All submodule output mappings
      for (final output in ssmi.outputMapping.values) {
        addIfArrayElement(output);
        final outputName = output.nameOrNull;
        if (outputName != null && RegExp(r'^.+\[\d+\]$').hasMatch(outputName)) {
          result[outputName] = output.width;
        }
      }

      // Inline gate result logics
      if (ssmi is SystemCSynthSubModuleInstantiation) {
        final rl = ssmi.inlineResultLogic;
        if (rl != null) {
          addIfArrayElement(rl);
        }
      }

      // Scan conditionals for nested array element receivers
      if (m is Combinational) {
        _collectArrayReceiversFromConditionals(m.conditionals, result);
      } else if (m is Sequential) {
        _collectArrayReceiversFromConditionals(m.conditionals, result);
      }
    }

    // Wire assignments targeting array elements
    for (final assignment in _synthModuleDefinition.assignments) {
      addIfArrayElement(assignment.dst);
    }

    return result;
  }

  /// Recursively walks a conditionals tree to find all receivers that
  /// are array elements and adds them to [result].
  void _collectArrayReceiversFromConditionals(
    List<Conditional> conditionals,
    Map<String, int> result,
  ) {
    for (final c in conditionals) {
      for (final receiver in c.receivers) {
        final sl = _synthModuleDefinition.logicToSynthMap[receiver];
        if ((sl is SynthLogicArrayElement ||
                sl is SynthLogicArrayStructureElement) &&
            !result.containsKey(sl!.name)) {
          result[sl.name] = sl.width;
        }
      }
      // Recurse into sub-conditionals
      _collectArrayReceiversFromConditionals(c.conditionals, result);
    }
  }

  /// Groups array elements by their root parent signal,
  /// computing flat bit offsets for nested elements.
  Map<String, List<({int index, int width, String elemName})>>
      _groupArrayElementsByParent() {
    final result = <String, List<({int index, int width, String elemName})>>{};

    void addElement(SynthLogic sl) {
      final (root, flatOffset) = _arrayElementLocation(sl);
      final rootName = root.name;

      final entry = (
        // Use flat bit offset as "index" for assembly ordering
        index: flatOffset,
        width: sl.width,
        elemName: sl.name,
      );
      // Avoid duplicates
      final list = result.putIfAbsent(rootName, () => []);
      if (!list.any((e) => e.elemName == entry.elemName)) {
        list.add(entry);
      }
    }

    // Use logicToSynthMap to find the SynthLogicArrayElement for each written
    // element, rather than re-scanning submodule instantiations.
    for (final sl in _synthModuleDefinition.logicToSynthMap.values) {
      if ((sl is SynthLogicArrayElement ||
              sl is SynthLogicArrayStructureElement) &&
          sl.replacement == null) {
        // Skip elements whose parent has been pruned or not named
        final (parent, _) = _arrayElementLocation(sl);
        if (parent.declarationCleared) {
          continue;
        }
        if (_arrayElementsWritten.containsKey(sl.name)) {
          addElement(sl);
        }
      }
    }

    // Packed output bits directly driven by submodule ports can be represented
    // as ordinary SynthLogic names such as "observed[1]" rather than
    // SynthLogicArrayElement instances. Retain those bridge signals and
    // assemble them back into the packed parent output.
    for (final entry in _arrayElementsWritten.entries) {
      if (result.values
          .expand((elements) => elements)
          .any((element) => element.elemName == entry.key)) {
        continue;
      }
      final match = RegExp(r'^(.+)\[(\d+)\]$').firstMatch(entry.key);
      if (match == null) {
        continue;
      }
      final rootName = match.group(1)!;
      final parent = [
        ..._synthModuleDefinition.outputs,
        ..._synthModuleDefinition.inOuts,
        ..._synthModuleDefinition.internalSignals,
      ].where((signal) => signal.name == rootName).firstOrNull;
      if (parent == null || parent.declarationCleared) {
        continue;
      }
      final elementWidth = entry.value;
      result.putIfAbsent(rootName, () => []).add((
        index: int.parse(match.group(2)!) * elementWidth,
        width: elementWidth,
        elemName: entry.key,
      ));
    }

    // Sort each list by flat bit offset
    for (final list in result.values) {
      list.sort((a, b) => a.index.compareTo(b.index));
    }

    // The signals above come from a hash map, in an order that differs
    // between runs, so the parents are put in order by name.
    return {
      for (final parent in result.keys.toList()..sort()) parent: result[parent]!
    };
  }

  // ────────────────────────────────────────────────────────────────────
  // Inline gate expressions
  // ────────────────────────────────────────────────────────────────────

  /// Converts a [SynthLogic] to a SystemC read expression.
  /// Constants become typed literals; signals get `.read()`.
  /// Array elements become range expressions on their parent.
  static String _synthLogicReadExpr(SynthLogic sl) {
    if (sl.width == 0) {
      return '0';
    }
    if (sl.isConstant) {
      final c = sl.logics.whereType<Const>().first;
      return _typedConstExpr(c.value, c.width);
    }
    if (sl is SynthLogicArrayElement || sl is SynthLogicArrayStructureElement) {
      return _arrayElementReadExpr(sl);
    }
    return '${_scName(sl.name)}.read()';
  }

  /// Generates a typed constant expression for SystemC.
  /// Handles x/z values by treating them as 0.
  static String _typedConstExpr(LogicValue val, int width) {
    if (val.isValid) {
      if (width == 0) {
        return '0';
      }
      final bigVal = val.toBigInt();
      if (width > 64) {
        // A hex string whose first digit has its top bit set would be read
        // as negative and sign-extended; a leading 0 digit keeps it unsigned.
        // Only then is it added: ICSC rejects digits beyond the width.
        final hex = bigVal.toUnsigned(width).toRadixString(16);
        final pad = int.parse(hex[0], radix: 16) >= 8 ? '0' : '';
        return '${systemCType(width)}("0x$pad$hex")';
      }
      // For uint64 values above INT64_MAX, add ULL suffix
      if (bigVal > (BigInt.one << 63) - BigInt.one) {
        return '${systemCType(width)}'
            '(${bigVal.toUnsigned(width)}ULL)';
      }
      return '${systemCType(width)}(${bigVal.toUnsigned(width)})';
    }
    // For values with x/z, use 0 (SystemC doesn't have x/z)
    return '${systemCType(width)}(0)';
  }

  /// Generates a range read expression for an array element. e.g.
  /// deserialized[0] (8-bit in 32-bit parent) → deserialized.read().range(7, 0)
  /// Generates a range read expression for an array element, handling
  /// arbitrary nesting depth.  e.g. `laIn[2][1]` in a `[3,2]x8` array
  /// → `laIn.read().range(47, 40)`.
  static (SynthLogic, int) _arrayElementLocation(SynthLogic sl) {
    if (sl is SynthLogicArrayStructureElement) {
      var current = sl.logic;
      var offset = 0;
      final root = sl.rootArray;
      while (!root.logics.contains(current)) {
        final parent = current.parentStructure!;
        for (final sibling in parent.elements) {
          if (identical(sibling, current)) {
            break;
          }
          offset += sibling.width;
        }
        current = parent;
      }
      return (root.resolved, offset);
    }
    var flatOffset = 0;
    var current = sl;
    while (current is SynthLogicArrayElement) {
      final idx = current.logic.arrayIndex!;
      final w = current.logic.width;
      flatOffset += idx * w;
      current = current.parentArray.replacement ?? current.parentArray;
    }
    return (current, flatOffset);
  }

  static String _arrayElementReadExpr(SynthLogic sl) {
    final elemWidth = sl.width;
    final (current, flatOffset) = _arrayElementLocation(sl);
    final rootName = _scName(current.name);
    final rootWidth = current.width;

    final lo = flatOffset;
    final hi = lo + elemWidth - 1;

    // If the root is 1-bit (bool), subscript/range is not valid
    if (rootWidth == 1) {
      return '$rootName.read()';
    }
    if (elemWidth == 1) {
      return 'static_cast<bool>($rootName.read()[$lo])';
    }
    final rangeType = elemWidth <= 64 ? 'sc_uint' : 'sc_biguint';
    return '$rangeType<$elemWidth>($rootName.read().range($hi, $lo))';
  }

  /// Returns the sensitivity signal name for a SynthLogic.
  /// For array elements, walks up to the root (non-array-element) parent.
  static String _sensitivityName(SynthLogic sl) {
    if (sl is SynthLogicArrayStructureElement) {
      return _scName(sl.rootArray.resolved.name);
    }
    var current = sl;
    while (current is SynthLogicArrayElement) {
      current = current.parentArray.replacement ?? current.parentArray;
    }
    return _scName(current.name);
  }

  /// The assignments of inline gates (like SV `assign` stmts).
  List<_ScMethodAssignment> _inlineGateAssignments() {
    final inlineGates = _synthModuleDefinition.subModuleInstantiations
        .where(
          (s) =>
              s.needsInstantiation &&
              (s.module is InlineSystemVerilog || s.module is Add) &&
              isSystemCHandledInlineModule(s.module),
        )
        .cast<SystemCSynthSubModuleInstantiation>()
        .toList();

    final assignments = <_ScMethodAssignment>[];

    for (final ssmi in inlineGates) {
      final m = ssmi.module;
      final sensitivities = <String>{};
      final bodyLines = <String>[];
      final destinations = <String>{};

      // Collect inputs — constants become literals, signals get .read().
      // Inline modules connected to LogicNets can have source ports mapped as
      // inouts, so include non-result inout mappings as inputs.
      final inputExprs = <String, String>{};
      final inputMappings = {...ssmi.inputMapping, ...ssmi.inOutMapping};
      if (m is InlineSystemVerilog) {
        inputMappings.remove(m.resultSignalName);
      }
      for (final entry in inputMappings.entries) {
        final sl = entry.value;
        if (!sl.isConstant) {
          sensitivities.add(_sensitivityName(sl));
        }
        inputExprs[entry.key] = _synthLogicReadExpr(sl);
      }

      if (m is InlineSystemVerilog) {
        final resultSynthLogic = ssmi.inlineResultLogic;
        if (resultSynthLogic == null) {
          continue;
        }
        final expr = _gateExpression(m, inputExprs);
        final dst = _scName(resultSynthLogic.name);
        destinations.add(dst);
        if (m is Power) {
          final values = inputExprs.values.toList();
          final width = m.inputs.values.last.width;
          final type = systemCType(resultSynthLogic.width);
          var suffix = 0;
          var prefix = 'rohd_power_${suffix}_';
          while (values.any((value) => value.contains(prefix)) ||
              dst.contains(prefix)) {
            prefix = 'rohd_power_${++suffix}_';
          }
          final base = '${prefix}base';
          final exponent = '${prefix}exponent';
          final result = '${prefix}result';
          final index = '${prefix}index';
          final bit = width == 1 ? exponent : '$exponent[$index]';
          bodyLines.addAll([
            '#ifdef __SC_TOOL__',
            '    {',
            '      $type $base = ${values.first};',
            '      const ${systemCType(width)} $exponent = ${values.last};',
            '      $type $result = 1;',
            '      for (int $index = 0; $index < $width; ++$index) {',
            '        if ($bit) { $result = $result * $base; }',
            '        if ($index + 1 < $width) { $base = $base * $base; }',
            '      }',
            '      $dst = $result;',
            '    }',
            '#else',
          ]);
        }
        bodyLines.add('    $dst = $expr;');
        if (m is Power) {
          bodyLines.add('#endif');
        }
      } else if (m is Add) {
        // Add has two outputs: sum and carry.
        // Emit inline expressions for each used output.
        final vals = inputExprs.values.toList();
        final sumPortName = m.sum.name;
        for (final entry in ssmi.outputMapping.entries) {
          final portName = entry.key;
          final dst = _scName(entry.value.name);
          destinations.add(dst);
          if (portName == sumPortName) {
            // One-bit values are C++ `bool`s, whose `+` promotes to `int`
            // and converts back without wrapping; their modulo-2 sum is XOR.
            final op = m.width == 1 ? '^' : '+';
            bodyLines.add('    $dst = ${vals[0]} $op ${vals[1]};');
          } else {
            // carry: high bit of (width+1)-bit addition
            final w = m.width;
            final w1 = w + 1;
            final utype = systemCType(w1);
            final carryExpr = '($utype($utype(${vals[0]})'
                ' + $utype(${vals[1]})) >> $w) != $utype(0)';
            bodyLines.add('    $dst = $carryExpr;');
          }
        }
      }

      if (bodyLines.isEmpty) {
        continue;
      }

      assignments.add(
        _ScMethodAssignment(
          bodyLines: bodyLines,
          sensitivities: sensitivities,
          destinations: destinations,
        ),
      );
      ssmi.clearInstantiation();
    }

    return assignments;
  }

  /// Maps an InlineSystemVerilog gate to a C++ expression.
  ///
  /// Handles all gate types that have SV-specific syntax which needs
  /// translation to valid SystemC/C++.
  String _gateExpression(InlineSystemVerilog m, Map<String, String> inputs) {
    // ── Single-output bitwise gates (C++ operators identical to SV) ──
    if (m is NotGate) {
      // For bool (width-1), use logical not; for wider, bitwise not
      if ((m as Module).outputs.values.first.width == 1) {
        return '!${inputs.values.first}';
      }
      return '~${inputs.values.first}';
    }

    // ── Binary operator gates (C++ operators identical to SV) ──
    const binaryOps = <Type, String>{
      And2Gate: '&',
      Or2Gate: '|',
      Xor2Gate: '^',
      Subtract: '-',
      Multiply: '*',
    };
    final binOp = binaryOps[m.runtimeType];
    if (binOp != null) {
      final vals = inputs.values.toList();
      return '${vals[0]} $binOp ${vals[1]}';
    }
    if (m is Divide || m is Modulo) {
      final vals = inputs.values.toList();
      final op = m is Divide ? '/' : '%';
      final outputWidth = (m as Module).outputs.values.first.width;
      final outputType = systemCType(outputWidth);
      final nonzero = outputWidth == 1 ? vals[1] : '${vals[1]}.or_reduce()';
      // Guard against zero divisor (sc_uint defaults to 0 at time-0)
      return '($nonzero'
          ' ? $outputType(${vals[0]} $op ${vals[1]})'
          ' : $outputType(0))';
    }
    if (m is Power) {
      final vals = inputs.values.toList();
      final module = m as Module;
      final outputType = systemCType(module.outputs.values.first.width);
      final exponentWidth = module.inputs.values.toList()[1].width;
      final exponentLowBit =
          exponentWidth == 1 ? '_exp' : 'static_cast<bool>(_exp[0])';
      return '([&]() {'
          ' $outputType _base(${vals[0]});'
          ' $outputType _result(1);'
          ' auto _exp = ${vals[1]};'
          ' while (_exp != 0) {'
          ' if ($exponentLowBit) { _result = _result * _base; }'
          ' _exp = _exp >> 1;'
          ' if (_exp != 0) { _base = _base * _base; }'
          ' }'
          ' return _result;'
          ' }())';
    }

    // ── Comparison (operators identical) ──
    const cmpOps = <Type, String>{
      Equals: '==',
      NotEquals: '!=',
      LessThan: '<',
      GreaterThan: '>',
      LessThanOrEqual: '<=',
      GreaterThanOrEqual: '>=',
    };
    final cmpOp = cmpOps[m.runtimeType];
    if (cmpOp != null) {
      final vals = inputs.values.toList();
      return '${vals[0]} $cmpOp ${vals[1]}';
    }

    // ── Shifts ──
    // Cast shift amount to int to avoid ambiguous overloads.
    // Width 1 maps to bool in SystemC (no .to_int()), so use (int) cast.
    // Clamp: if shift amount >= operand width, result is 0 (or sign-fill
    // for arshift), avoiding .to_int() overflow on huge shift amounts.
    if (m is LShift || m is RShift || m is ARShift) {
      final vals = inputs.values.toList();
      final w = (m as Module).inputs.values.first.width;
      final outType = systemCType(w);
      final shiftAmtWidth = (m as Module).inputs.values.toList()[1].width;
      final canOvershift =
          ((BigInt.one << shiftAmtWidth) - BigInt.one) >= BigInt.from(w);
      final shiftExpr =
          shiftAmtWidth == 1 ? '(int)(${vals[1]})' : '(${vals[1]}).to_int()';
      final overshift = '${vals[1]} >= ${systemCType(shiftAmtWidth)}($w)';
      if (m is ARShift) {
        if (w == 1) {
          return vals[0];
        }
        final value = vals[0];
        final sign = 'static_cast<bool>($value[${w - 1}])';
        final shiftOp = '($sign ? $outType(~($outType(~$value) >> $shiftExpr))'
            ' : $outType($value >> $shiftExpr))';
        if (canOvershift) {
          final overflow = '($sign ? $outType(~$outType(0)) : $outType(0))';
          return '($overshift) ? $overflow : $shiftOp';
        }
        return shiftOp;
      }
      final op = m is LShift ? '<<' : '>>';
      final shiftOp = '$outType(${vals[0]} $op $shiftExpr)';
      if (canOvershift) {
        return '($overshift) ? $outType(0) : $shiftOp';
      }
      return shiftOp;
    }

    // ── Unary reductions ──
    if (m is AndUnary || m is OrUnary || m is XorUnary) {
      final inputWidth = (m as Module).inputs.values.first.width;
      // 1-bit: reduce is identity (and bool has no .xor_reduce() in SystemC)
      if (inputWidth == 1) {
        return 'static_cast<bool>(${inputs.values.first})';
      }
      if (m is AndUnary) {
        return '${inputs.values.first}.and_reduce()';
      } else if (m is OrUnary) {
        return '${inputs.values.first}.or_reduce()';
      } else {
        return '${inputs.values.first}.xor_reduce()';
      }
    }

    // ── Bus subset (slice / index) ──
    if (m is BusSubset) {
      final a = inputs.values.first;
      final inputWidth = (m as Module).inputs.values.first.width;
      // If input is already 1-bit (bool), extracting bit 0 is identity
      if (inputWidth == 1 && m.startIndex == 0 && m.endIndex == 0) {
        return a;
      }
      if (m.startIndex == m.endIndex) {
        return 'static_cast<bool>($a[${m.startIndex}])';
      }
      if (m.startIndex > m.endIndex) {
        // Reverse order — build bit-by-bit concat
        // bits[0]=a[endIndex], ..., bits[N]=a[startIndex]
        // SystemC concat is MSB-first: output MSB = input[endIndex]
        // Use sc_uint<1> (not bool) so SystemC concat operator is invoked
        final bits = List.generate(
          m.startIndex - m.endIndex + 1,
          (i) => 'sc_uint<1>($a[${m.endIndex + i}])',
        );
        return '(${bits.join(', ')})';
      }
      final w = m.endIndex - m.startIndex + 1;
      final rangeType = w <= 64 ? 'sc_uint' : 'sc_biguint';
      return '$rangeType<$w>($a.range(${m.endIndex}, ${m.startIndex}))';
    }

    // ── Dynamic bit index ──
    if (m is IndexGate) {
      final vals = inputs.values.toList();
      final module = m as Module;
      final width = module.inputs.values.first.width;
      final indexWidth = module.inputs.values.elementAt(1).width;
      // A bool has no bits to select, and SystemC rejects a bit select out
      // of range; both read as false, as in two-state RTL.
      if (width == 1) {
        return '(${vals[1]} == 0 && static_cast<bool>(${vals[0]}))';
      }
      final select = 'static_cast<bool>(${vals[0]}[${vals[1]}])';
      if ((BigInt.one << indexWidth) <= BigInt.from(width)) {
        return select;
      }
      return '(${vals[1]} < $width ? $select : false)';
    }

    // ── Mux (ternary) ──
    if (m is Mux) {
      final vals = inputs.values.toList();
      final w = m.outputs[m.resultSignalName]!.width;
      final utype = systemCType(w);
      // Cast both branches to avoid C++ ternary type mismatch
      // (e.g., when one branch is bool and the other is sc_uint<1>)
      return '${vals[0]}'
          ' ? $utype(${vals[2]})'
          ' : $utype(${vals[1]})';
    }

    // ── Replication ──
    if (m is ReplicationOp) {
      final a = inputs.values.first;
      final inputWidth = (m as Module).inputs.values.first.width;
      final outputWidth = m.replicated.width;
      final numReps = outputWidth ~/ inputWidth;
      if (inputWidth == 1) {
        // Single-bit replicate: all-1s or all-0s
        final utype = systemCType(outputWidth);
        return '$utype('
            '$a '
            '? $utype(-1) '
            ': $utype(0))';
      }
      // Multi-bit replicate: concat N copies
      final copies = List.filled(numReps, a);
      return '(${copies.join(', ')})';
    }

    // ── Concat (concatenation) ──
    if (m is Concat) {
      // SystemC concatenation: (sig1, sig2, sig3)
      // bool operands must be cast to sc_uint<1> to use SystemC concat
      // (otherwise C++ comma operator is invoked instead)
      final modInputs = (m as Module).inputs.values.toList();
      final exprList = <String>[];
      var i = 0;
      for (final expr in inputs.values) {
        final w = modInputs[i].width;
        if (w == 0) {
          i++;
          continue; // skip zero-width padding
        }
        // Wrap 1-bit (bool) operands in sc_uint<1>() for concat
        if (w == 1) {
          exprList.add('sc_uint<1>($expr)');
        } else {
          exprList.add(expr);
        }
        i++;
      }
      if (exprList.length == 1) {
        return exprList.first;
      }
      // Concat stores inputs LSB-first (in0=LSB), but SystemC concat
      // is MSB-first: (msb, ..., lsb). So reverse.
      return '(${exprList.reversed.join(', ')})';
    }

    throw UnsupportedSystemCModuleException(
      m,
      systemCUnsupportedReason(m) ??
          'the inline module has no built-in SystemC expression translation',
    );
  }

  // ────────────────────────────────────────────────────────────────────
  // Clock / trigger edge resolution
  // ────────────────────────────────────────────────────────────────────

  /// Resolves a trigger [SynthLogic] to the effective clock port and edge.
  ///
  /// If the trigger signal is a module input port, it can be used directly
  /// with `SC_CTHREAD`. If it is an internal signal derived from a [NotGate],
  /// the method traces through the inversion chain to find the original port
  /// and flips the edge accordingly (`negedge(~clk) = posedge(clk)`).
  ({String clockName, bool isPort, bool isPosedge}) _resolveClockAndEdge(
    SynthLogic triggerSL,
    bool isPosedge,
  ) {
    final sl = triggerSL.replacement ?? triggerSL;

    if (sl.isPort(_synthModuleDefinition.module)) {
      return (clockName: sl.name, isPort: true, isPosedge: isPosedge);
    }

    // Try to trace through a NotGate inversion
    for (final logic in sl.logics) {
      final src = logic.srcConnection;
      if (src != null && src.parentModule is NotGate) {
        final notInput = src.parentModule!.inputs.values.first;
        final notInputSrc = notInput.srcConnection;
        if (notInputSrc != null) {
          final srcSL = _synthModuleDefinition.logicToSynthMap[notInputSrc];
          if (srcSL != null) {
            // Inversion flips the edge
            return _resolveClockAndEdge(srcSL, !isPosedge);
          }
        }
      }
    }

    // Fallback — use the signal as-is (SC_THREAD will be needed)
    return (clockName: sl.name, isPort: false, isPosedge: isPosedge);
  }

  // ────────────────────────────────────────────────────────────────────
  // Combinational / Sequential processes
  // ────────────────────────────────────────────────────────────────────

  /// The assignments of `Combinational` blocks, which [_buildProcesses]
  /// collects for [_emitLevelized].
  final List<_ScMethodAssignment> _combinationalAssignments = [];

  _MethodResult? _buildProcesses() {
    final setupBuf = StringBuffer();
    final bodyBuf = StringBuffer();
    var idx = 0;

    // Collect clocked processes for consolidation by compatible clock, reset,
    // and reset-mode tuples.
    final clockedGroups = <String, _ClockedGroupData>{};

    for (final ssmi
        in _synthModuleDefinition.subModuleInstantiations.toList()) {
      ssmi as SystemCSynthSubModuleInstantiation;
      final m = ssmi.module;

      if (m is Combinational) {
        final sensitivities = ssmi.inputMapping.values
            .where((sl) => !sl.declarationCleared && !sl.isConstant)
            .map(_sensitivityName)
            .toSet();

        // Build maps keyed by port name (what verilogContents expects)
        final inputsMap = ssmi.inputMapping.map(
          (k, sl) => MapEntry(k, _synthLogicReadExpr(sl)),
        );
        final outputsMap = ssmi.outputMapping.map(
          (k, sl) => MapEntry(k, _scName(sl.name)),
        );

        final body = StringBuffer();
        for (final c in m.conditionals) {
          body.write(_conditionalToSC(c, 2, inputsMap, outputsMap));
        }
        _combinationalAssignments.add(_ScMethodAssignment(
          bodyLines: [body.toString().trimRight()],
          sensitivities: sensitivities,
          destinations: outputsMap.values.toSet(),
        ));
        ssmi.clearInstantiation();
      } else if (m is Sequential) {
        final resetEntry = ssmi.inputMapping.entries
            .where((e) => e.key.contains('reset'))
            .firstOrNull;

        // Detect async reset: either explicitly via asyncReset flag, or
        // implicitly when the reset signal is also listed as a trigger
        // (e.g. Sequential.multi([clk, reset], reset: reset, ...)).
        final isAsync = m.asyncReset ||
            (resetEntry != null &&
                ssmi.inputMapping.entries.any(
                  (e) =>
                      e.key.contains('trigger') &&
                      e.value.name == resetEntry.value.name,
                ));

        // Resolve ALL trigger entries to (signalName, edge, isPort).
        final triggerEdges = m.triggerEdges;
        final triggerEntries = ssmi.inputMapping.entries
            .where((e) => e.key.contains('trigger'))
            .toList();

        final resolvedTriggers =
            <({String signalName, bool isPosedge, bool isPort})>[];

        for (final te in triggerEntries) {
          final triggerSL = te.value;
          // Skip if this trigger is the async reset signal
          if (resetEntry != null && triggerSL.name == resetEntry.value.name) {
            continue;
          }
          // Skip constant triggers (e.g. clk <= Const(0) — never toggles)
          if (triggerSL.isConstant) {
            continue;
          }
          final isPosedge = triggerEdges
                  .where((t) => t.portName == te.key)
                  .firstOrNull
                  ?.isPosedge ??
              true;
          final resolved = _resolveClockAndEdge(triggerSL, isPosedge);
          // Skip if the resolved signal is constant
          final resolvedSL = _synthModuleDefinition.logicToSynthMap.values
              .where((sl) => sl.replacement == null && !sl.declarationCleared)
              .where((sl) => sl.name == resolved.clockName)
              .firstOrNull;
          if (resolvedSL != null && resolvedSL.isConstant) {
            continue;
          }
          resolvedTriggers.add((
            signalName: resolved.clockName,
            isPosedge: resolved.isPosedge,
            isPort: resolved.isPort,
          ));
        }

        // Deduplicate by (signalName, isPosedge)
        final seen = <String>{};
        final uniqueTriggers =
            <({String signalName, bool isPosedge, bool isPort})>[];
        for (final t in resolvedTriggers) {
          final key = '${t.signalName}|${t.isPosedge}';
          if (seen.add(key)) {
            uniqueTriggers.add(t);
          }
        }

        // Synchronous and asynchronous reset members must remain separate:
        // async_reset_signal_is applies to every assignment in an SC_CTHREAD.
        final triggerKey = uniqueTriggers
            .map((t) => '${t.signalName}:${t.isPosedge}')
            .join(',');
        final groupKey = '$triggerKey|'
            '${resetEntry?.value.name ?? '_none_'}|'
            '${isAsync ? 'async' : 'sync'}';
        final group = clockedGroups.putIfAbsent(
          groupKey,
          () => _ClockedGroupData(
            resetName: resetEntry?.value.name,
            isAsyncReset: isAsync,
          ),
        );
        // Add all triggers to the group (dedup handled by emission)
        for (final t in uniqueTriggers) {
          if (!group.triggers.any(
            (existing) =>
                existing.signalName == t.signalName &&
                existing.isPosedge == t.isPosedge,
          )) {
            group.triggers.add(t);
          }
        }
        if (isAsync) {
          group.isAsyncReset = true;
        }

        final inputsMap = ssmi.inputMapping.map(
          (k, sl) => MapEntry(k, _synthLogicReadExpr(sl)),
        );
        final outputsMap = ssmi.outputMapping.map(
          (k, sl) => MapEntry(k, _scName(sl.name)),
        );

        for (final outName in outputsMap.values) {
          group.resetLines.add('    $outName = 0;');
        }
        final condBuf = StringBuffer();
        for (final c in m.conditionals) {
          condBuf.write(_conditionalToSC(c, 3, inputsMap, outputsMap));
        }
        group.whileBodyLines.add(condBuf.toString());
        group.resetBodyLines.add(condBuf.toString());
        ssmi.clearInstantiation();
      } else if (m is FlipFlop) {
        // Resolve port signals via the input/output mapping
        final clkSl = ssmi.inputMapping.entries
            .firstWhere((e) => e.key.contains('clk'))
            .value;
        final dSl = ssmi.inputMapping.entries
            .firstWhere((e) => e.key.contains('d'))
            .value;
        final resetEntry = ssmi.inputMapping.entries
            .where((e) => e.key.contains('reset') && !e.key.contains('Value'))
            .firstOrNull;
        final enEntry = ssmi.inputMapping.entries
            .where((e) => e.key.contains('en'))
            .firstOrNull;
        final resetValueEntry = ssmi.inputMapping.entries
            .where(
              (e) => e.key.contains('resetValue') || e.key.contains('Value'),
            )
            .firstOrNull;
        final qSl = ssmi.outputMapping.values.first;

        final groupKey = '${clkSl.name}:true|'
            '${resetEntry?.value.name ?? '_none_'}|'
            '${m.asyncReset ? 'async' : 'sync'}';
        final group = clockedGroups.putIfAbsent(
          groupKey,
          () => _ClockedGroupData(
            resetName: resetEntry?.value.name,
            isAsyncReset: m.asyncReset,
          ),
        );
        // FlipFlop always posedge
        if (!group.triggers.any(
          (t) => t.signalName == clkSl.name && t.isPosedge,
        )) {
          group.triggers.add((
            signalName: clkSl.name,
            isPosedge: true,
            isPort: clkSl.isPort(_synthModuleDefinition.module),
          ));
        }
        if (m.asyncReset) {
          group.isAsyncReset = true;
        }

        // Reset value
        String resetValExpr;
        if (resetValueEntry != null) {
          resetValExpr = _synthLogicReadExpr(resetValueEntry.value);
        } else if (m.constantResetValue != null) {
          resetValExpr = _typedConstExpr(m.constantResetValue!, qSl.width);
        } else {
          resetValExpr = '0';
        }
        group.resetLines.add('    ${_scName(qSl.name)} = $resetValExpr;');
        group.asyncResetLines.add('    ${_scName(qSl.name)} = $resetValExpr;');

        // Build the data assignment (with optional enable gate)
        final assignExpr =
            '      ${_scName(qSl.name)} = ${_synthLogicReadExpr(dSl)};\n';
        final bodyLine = enEntry != null
            ? '      if (${_synthLogicReadExpr(enEntry.value)}) {\n'
                '  $assignExpr'
                '      }\n'
            : assignExpr;

        // Wrap in sync reset check if needed
        if (resetEntry != null && !m.asyncReset) {
          group.whileBodyLines.add(
            '      if (${_scName(resetEntry.value.name)}.read()) {\n'
            '        ${_scName(qSl.name)} = $resetValExpr;\n'
            '      } else {\n'
            '  $bodyLine'
            '      }\n',
          );
        } else {
          group.whileBodyLines.add(bodyLine);
        }
        ssmi.clearInstantiation();
      }
    }

    // Emit one SC_CTHREAD or SC_THREAD per (clock, reset) group
    for (final group in clockedGroups.values) {
      final name = 'clocked_$idx';
      idx++;

      final triggers = group.triggers;

      if (triggers.isEmpty) {
        // All triggers were constant — skip this group
        continue;
      }

      // Determine if we can use SC_CTHREAD:
      // - exactly one trigger signal
      // - that signal is a port (sc_in)
      // - only one edge direction
      final distinctSignals = triggers.map((t) => t.signalName).toSet();
      final useCthread = distinctSignals.length == 1 &&
          triggers.first.isPort &&
          triggers.length == 1 &&
          !group.isAsyncReset;

      if (useCthread) {
        final t = triggers.first;
        final clockRef = _scName(t.signalName);
        final edge = t.isPosedge ? '.pos()' : '.neg()';
        setupBuf.writeln('    SC_CTHREAD($name, $clockRef$edge);');

        bodyBuf
          ..writeln('  void $name() {')
          ..writeln('    while (true) {');
        group.whileBodyLines.forEach(bodyBuf.write);
        bodyBuf
          ..writeln('      wait();')
          ..writeln('    }')
          ..writeln('  }')
          ..writeln();
      } else {
        final synthStaticThread = triggers.length == 1 &&
            (!group.isAsyncReset || group.resetName != null);
        if (synthStaticThread) {
          final trigger = triggers.first;
          final clock = _scName(trigger.signalName);
          final edge = trigger.isPosedge ? 'pos' : 'neg';
          setupBuf.writeln('#ifdef __SC_TOOL__');
          if (trigger.isPort) {
            setupBuf.writeln('    SC_CTHREAD($name, $clock.$edge());');
          } else {
            setupBuf
              ..writeln('    SC_THREAD($name);')
              ..writeln('    sensitive_$edge << $clock;')
              ..writeln('    dont_initialize();');
          }
          if (group.isAsyncReset) {
            setupBuf.writeln('    async_reset_signal_is('
                '${_scName(group.resetName!)}, true);');
          }
          setupBuf.writeln('#else');
          bodyBuf
            ..writeln('#ifdef __SC_TOOL__')
            ..writeln('  void $name() {');
          if (group.isAsyncReset) {
            group.asyncResetLines.forEach(bodyBuf.writeln);
            group.resetBodyLines.forEach(bodyBuf.write);
            bodyBuf.writeln('    wait();');
          }
          bodyBuf.writeln('    while (true) {');
          group.whileBodyLines.forEach(bodyBuf.write);
          bodyBuf
            ..writeln('      wait();')
            ..writeln('    }')
            ..writeln('  }')
            ..writeln('#else');
        }
        // SC_THREAD with explicit wait on events
        setupBuf.writeln('    SC_THREAD($name);');
        if (synthStaticThread) {
          setupBuf.writeln('#endif');
        }

        // Build wait expression from all trigger events
        String waitExpr;
        if (distinctSignals.length == 1) {
          // Same signal, but both edges
          final sig = _scName(triggers.first.signalName);
          final edges = triggers.map((t) => t.isPosedge).toSet();
          if (edges.length == 2) {
            waitExpr = '$sig.value_changed_event()';
          } else if (edges.first) {
            waitExpr = '$sig.posedge_event()';
          } else {
            waitExpr = '$sig.negedge_event()';
          }
        } else {
          // Multiple distinct trigger signals — OR them together
          final eventExprs = <String>[];
          for (final t in triggers) {
            final sig = _scName(t.signalName);
            eventExprs.add(
              '$sig.${t.isPosedge ? 'posedge' : 'negedge'}_event()',
            );
          }
          waitExpr = eventExprs.join(' | ');
        }
        if (group.resetName != null && group.isAsyncReset) {
          waitExpr += ' | ${_scName(group.resetName!)}.posedge_event()';
        }

        bodyBuf.writeln('  void $name() {');
        group.resetLines.forEach(bodyBuf.writeln);
        bodyBuf
          ..writeln('    while (true) {')
          ..writeln('      wait($waitExpr);');
        if (group.resetName != null && group.isAsyncReset) {
          bodyBuf.writeln('      if (${_scName(group.resetName!)}.read()) {');
          group.asyncResetLines.forEach(bodyBuf.writeln);
          group.resetBodyLines.forEach(bodyBuf.write);
          bodyBuf.writeln('      } else {');
          group.whileBodyLines.forEach(bodyBuf.write);
          bodyBuf.writeln('      }');
        } else {
          group.whileBodyLines.forEach(bodyBuf.write);
        }
        bodyBuf
          ..writeln('    }')
          ..writeln('  }')
          ..writeln();
        if (synthStaticThread) {
          bodyBuf.writeln('#endif');
        }
      }
    }

    if (setupBuf.isEmpty && bodyBuf.isEmpty) {
      return null;
    }
    return _MethodResult(setup: setupBuf.toString(), body: bodyBuf.toString());
  }

  // ────────────────────────────────────────────────────────────────────
  // Regular sub-module instantiations
  // ────────────────────────────────────────────────────────────────────

  /// Returns true if the sub-module is handled inline (not a real child
  /// instantiation) — i.e. it is an inline gate, Always, FlipFlop, or clock.
  static bool _isHandledInline(SystemCSynthSubModuleInstantiation ssmi) =>
      !ssmi.needsInstantiation ||
      ssmi.module is Always ||
      ssmi.module is FlipFlop ||
      ssmi.module is SimpleClockGenerator ||
      isSystemCHandledInlineModule(ssmi.module);

  String _buildSubModuleMembers(
    String Function(Module module) getInstanceTypeOfModule,
  ) {
    final lines = <String>[];
    for (final ssmi in _synthModuleDefinition.subModuleInstantiations) {
      ssmi as SystemCSynthSubModuleInstantiation;
      if (_isHandledInline(ssmi)) {
        continue;
      }
      final instanceType = _scName(getInstanceTypeOfModule(ssmi.module));
      final instanceName = _scName(ssmi.name);
      final unsupportedReason = systemCUnsupportedReason(ssmi.module);
      if (unsupportedReason != null) {
        lines
          ..add(
            '  // WARNING: ${ssmi.name} omits unsupported '
            'SystemC behavior: $unsupportedReason.',
          )
          ..add(
            '  // TODO: Replace this empty stub with a SystemC '
            'implementation before relying on its behavior.',
          );
      }
      lines.add('  $instanceType $instanceName{"${ssmi.name}"};');
    }
    return lines.join('\n');
  }

  /// Dummy signal declarations needed for unconnected submodule output ports.
  /// Populated by [_buildSubModuleBindings].
  final List<String> _unconnectedOutputSignals = [];

  /// Signal declarations for constants bound to submodule input ports.
  /// Populated by [_buildSubModuleBindings].
  final List<String> _constInputSignals = [];

  /// Initialization statements for constant signals (in constructor body).
  /// Populated by [_buildSubModuleBindings].
  final List<String> _constInputInits = [];

  /// Local signals used to bind selected array inputs to child module ports.
  final List<String> _inputBindingSignals = [];

  /// Describes a bridge signal and the selected array value that drives it.
  final List<({String name, SynthLogic source})> _inputBindingBridges = [];

  String _createInputBindingBridge(SynthLogic source) {
    final bridgeName = 'rohd_input_bridge_${_inputBindingBridges.length}';
    _inputBindingSignals.add(
      '  ${systemCSignalType(source.width)} $bridgeName{"$bridgeName"};',
    );
    _inputBindingBridges.add((name: bridgeName, source: source));
    return bridgeName;
  }

  _MethodResult? _buildInputBindingBridgeMethods() {
    if (_inputBindingBridges.isEmpty) {
      return null;
    }

    final setupBuf = StringBuffer();
    final bodyBuf = StringBuffer();
    for (final (index, bridge) in _inputBindingBridges.indexed) {
      final methodName = 'input_binding_bridge_$index';
      setupBuf
        ..writeln('    SC_METHOD($methodName);')
        ..writeln('    sensitive << ${_sensitivityName(bridge.source)};');

      bodyBuf
        ..writeln('  void $methodName() {')
        ..writeln(
          '    ${bridge.name} = ${_synthLogicReadExpr(bridge.source)};',
        )
        ..writeln('  }')
        ..writeln();
    }

    return _MethodResult(setup: setupBuf.toString(), body: bodyBuf.toString());
  }

  String _buildSubModuleBindings(
    String Function(Module module) getInstanceTypeOfModule,
  ) {
    final lines = <String>[];
    var unconnIdx = 0;
    for (final ssmi in _synthModuleDefinition.subModuleInstantiations) {
      ssmi as SystemCSynthSubModuleInstantiation;
      if (_isHandledInline(ssmi)) {
        continue;
      }
      final instanceName = _scName(ssmi.name);

      // Bind connected ports (inputs, outputs, inouts)
      final allPorts = {
        ...ssmi.inputMapping,
        ...ssmi.outputMapping,
        ...ssmi.inOutMapping,
      };
      for (final entry in allPorts.entries) {
        if (!entry.value.declarationCleared) {
          if (entry.value.isConstant) {
            // Constants can't be bound directly to sc_in ports;
            // create a signal, initialize it, and bind that.
            final constName = _scName(
              '_const_${ssmi.name}'
              '_${entry.key}_${_constInputSignals.length}',
            );
            final w = entry.value.width;
            final c = entry.value.logics.whereType<Const>().first;
            final constVal = _typedConstExpr(c.value, c.width);
            _constInputSignals.add(
              '  ${systemCSignalType(w)} $constName{"$constName"};',
            );
            _constInputInits.add('    $constName.write($constVal);');
            lines.add(
              '    $instanceName.${_scName(entry.key)}($constName);',
            );
          } else {
            final bindingName = ssmi.inputMapping.containsKey(entry.key) &&
                    _requiresInputBindingBridge(entry.value)
                ? _createInputBindingBridge(entry.value)
                : _scName(entry.value.name);
            lines.add(
              '    '
              '$instanceName.${_scName(entry.key)}'
              '($bindingName);',
            );
          }
        }
      }

      // Bind unconnected ports to dummy signals
      // (SystemC requires all sc_in/sc_out ports to be bound)
      for (final entry in [
        ...ssmi.outputMapping.entries,
        ...ssmi.inputMapping.entries,
      ]) {
        if (entry.value.declarationCleared) {
          final dummyName = '_unused_${ssmi.name}_${entry.key}_$unconnIdx';
          final w = entry.value.width;
          _unconnectedOutputSignals.add(
            '  ${systemCSignalType(w)} $dummyName{"$dummyName"};',
          );
          lines.add(
            '    $instanceName.${_scName(entry.key)}($dummyName);',
          );
          unconnIdx++;
        }
      }
    }
    return lines.join('\n');
  }

  // ────────────────────────────────────────────────────────────────────
  // Wire assignments
  // ────────────────────────────────────────────────────────────────────

  List<_ScMethodAssignment> _wireAssignments() {
    final assignments = <_ScMethodAssignment>[];

    // Group partial assignments by destination for concatenated writes
    final partialsByDst = <String, List<PartialSynthAssignment>>{};

    for (final assignment in _synthModuleDefinition.assignments) {
      if (assignment is PartialSynthAssignment) {
        partialsByDst
            .putIfAbsent(_scName(assignment.dst.name), () => [])
            .add(assignment);
      } else {
        final sensitivities = <String>{};
        if (!assignment.src.isConstant) {
          sensitivities.add(_sensitivityName(assignment.src));
        }
        final bodyLine = '    ${_scName(assignment.dst.name)} = '
            '${_synthLogicReadExpr(assignment.src)};';
        assignments.add(
          _ScMethodAssignment(
            bodyLines: [bodyLine],
            sensitivities: sensitivities,
            destinations: {_scName(assignment.dst.name)},
          ),
        );
      }
    }

    // Emit grouped partial assignments as shift-or concatenation. Array
    // elements of the same destination, such as a child's output bound to
    // a slice, join the same write: a signal has one driver.
    final assembled = {
      for (final entry in _arrayElementsByParent.entries)
        _scName(entry.key): entry.value
    };
    for (final entry in partialsByDst.entries) {
      final dstName = entry.key;
      final partials = entry.value
        ..sort((a, b) => a.dstLowerIndex.compareTo(b.dstLowerIndex));
      final elements = assembled[dstName] ?? const [];
      if (elements.isNotEmpty) {
        _assembledWithPartials.add(dstName);
      }

      // Find total width from the destination SynthLogic
      final dstWidth = [
        partials.last.dstUpperIndex + 1,
        for (final e in elements) e.index + e.width,
      ].reduce(max);
      final utype = systemCType(dstWidth);
      final parts = <String>[];
      final sensitivities = <String>{};
      void addPart(String srcExpr, int low) {
        parts.add(low == 0 ? '$utype($srcExpr)' : '($utype($srcExpr) << $low)');
      }

      for (final p in partials) {
        if (!p.src.isConstant) {
          sensitivities.add(_sensitivityName(p.src));
        }
        addPart(_synthLogicReadExpr(p.src), p.dstLowerIndex);
      }
      for (final e in elements) {
        sensitivities.add(_scName(e.elemName));
        addPart('${_scName(e.elemName)}.read()', e.index);
      }
      assignments.add(
        _ScMethodAssignment(
          bodyLines: ['    $dstName = ${parts.join(' | ')};'],
          sensitivities: sensitivities,
          destinations: {dstName},
        ),
      );
    }

    return assignments;
  }

  /// Generated signals that levelized methods keep only in locals, which
  /// are therefore not declared.
  final Set<String> _localOnlySignals = {};

  /// Whether [signal], written by a levelized method, needs no signal: its
  /// name is generated, it is no port, and nothing in [readElsewhere] reads
  /// it.
  bool _localOnly(String signal, String readElsewhere) {
    final port = [
      ..._synthModuleDefinition.outputs,
      ..._synthModuleDefinition.inOuts,
    ].any((sig) => _scName(sig.name) == signal);
    if (!signal.startsWith('_') ||
        port ||
        RegExp('(?<![\\w])${RegExp.escape(signal)}(?![\\w])')
            .hasMatch(readElsewhere)) {
      return false;
    }
    _localOnlySignals.add(signal);
    return true;
  }

  /// The prefix of the local holding a signal's value in a levelized method.
  static const _localPrefix = 'rohd_value_';

  /// Widths of the signals this module declares, by SystemC name.
  late final Map<String, int> _declaredWidths = {
    for (final sig in _synthModuleDefinition.outputs)
      _scName(sig.name): sig.width,
    for (final sig in _synthModuleDefinition.inOuts)
      _scName(sig.name): sig.width,
    for (final sig in _synthModuleDefinition.internalSignals
        .where((e) => e.needsDeclaration))
      _scName(sig.name): sig.width,
    for (final entry in _arrayElementsWritten.entries)
      _scName(entry.key): entry.value,
  };

  /// Emits [assignments] as levelized `SC_METHOD`s.
  ///
  /// Assignments connected by what one writes and another reads share one
  /// method, which evaluates them once, in dependency order, into C++
  /// locals, and writes each signal at its end. A method is sensitive only
  /// to what it reads from outside, so it never triggers itself, and a
  /// change propagates through it in one evaluation rather than over many
  /// delta cycles. Assignments in a combinational loop, or whose text does
  /// not read and write their signals in the expected forms, each keep a
  /// method of their own.
  ///
  /// A signal with an unpreferred (generated) name that only its own method
  /// reads is kept in its local alone: it has no signal and no write, which
  /// SystemC would otherwise schedule on every evaluation. [readElsewhere]
  /// is the module's other emitted text, which shows what else reads it.
  _MethodResult? _emitLevelized(List<_ScMethodAssignment> assignments,
      {String readElsewhere = ''}) {
    if (assignments.isEmpty) {
      return null;
    }
    final count = assignments.length;
    final writer = <String, int>{};
    for (final (i, a) in assignments.indexed) {
      for (final d in a.destinations) {
        writer[d] = i;
      }
    }
    final reads = [
      for (final a in assignments)
        {
          for (final s in a.sensitivities)
            if (writer[s] case final j?) j
        }
    ];

    // Connected components of the dependency graph.
    final root = List.generate(count, (i) => i);
    int find(int i) => root[i] == i ? i : root[i] = find(root[i]);
    for (var i = 0; i < count; i++) {
      for (final j in reads[i]) {
        root[find(i)] = find(j);
      }
    }
    final components = <int, List<int>>{};
    for (var i = 0; i < count; i++) {
      components.putIfAbsent(find(i), () => []).add(i);
    }

    final setup = StringBuffer();
    final body = StringBuffer();
    var methods = 0;
    void emit(String prefix, List<String> lines, Set<String> sensitivities) {
      final name = '${prefix}_${methods++}';
      setup.writeln('    SC_METHOD($name);');
      for (final sig in sensitivities) {
        setup.writeln('    sensitive << $sig;');
      }
      body
        ..writeln('  void $name() {')
        ..writeln(lines.join('\n'))
        ..writeln('  }')
        ..writeln();
    }

    for (final members in components.values) {
      final order = _levelOrder(members, reads);
      final levelized = order == null
          ? null
          : _levelize([for (final i in order) assignments[i]],
              readElsewhere: readElsewhere);
      if (levelized == null) {
        for (final i in members) {
          final a = assignments[i];
          emit('assign', a.bodyLines, a.sensitivities);
        }
      } else {
        emit('evaluate', levelized.lines, levelized.sensitivities);
      }
    }
    return _MethodResult(setup: setup.toString(), body: body.toString());
  }

  /// [members] in an order in which each follows those it reads, or null
  /// when they read one another in a loop.
  static List<int>? _levelOrder(List<int> members, List<Set<int>> reads) {
    final inside = members.toSet();
    final waiting = {
      for (final i in members) i: reads[i].where(inside.contains).toSet()
    };
    if (waiting.entries.any((e) => e.value.contains(e.key))) {
      return null;
    }
    final order = <int>[];
    while (waiting.isNotEmpty) {
      final ready = waiting.entries
          .where((e) => e.value.isEmpty)
          .map((e) => e.key)
          .toList()
        ..sort();
      if (ready.isEmpty) {
        return null;
      }
      for (final i in ready) {
        waiting.remove(i);
        order.add(i);
      }
      for (final pending in waiting.values) {
        pending.removeAll(ready);
      }
    }
    return order;
  }

  /// The body and sensitivity of one method evaluating [ordered], or null
  /// when a signal it writes is not read and written in the forms this
  /// rewrites, or has no known width.
  ({List<String> lines, Set<String> sensitivities})? _levelize(
      List<_ScMethodAssignment> ordered,
      {required String readElsewhere}) {
    final written = <String>[
      for (final a in ordered) ...a.destinations,
    ];
    if (written.any((d) => !_declaredWidths.containsKey(d))) {
      return null;
    }
    String local(String d) => '$_localPrefix$d';
    final rewritten = <String>[];
    for (final a in ordered) {
      for (var line in a.bodyLines) {
        for (final d in written) {
          final name = RegExp.escape(d);
          line = line
              .replaceAll(RegExp('(?<![\\w.])$name\\.read\\(\\)'), local(d))
              .replaceAllMapped(
                  RegExp('^(\\s*)$name(\\s*=)(?!=)', multiLine: true),
                  (m) => '${m[1]}${local(d)}${m[2]}');
          if (RegExp('(?<![\\w.])$name(?!\\w)').hasMatch(line)) {
            return null;
          }
        }
        rewritten.add(line);
      }
    }
    return (
      lines: [
        for (final d in written)
          '    ${systemCType(_declaredWidths[d]!)} ${local(d)} = 0;',
        ...rewritten,
        for (final d in written)
          if (!_localOnly(d, readElsewhere)) '    $d = ${local(d)};',
      ],
      sensitivities: {
        for (final a in ordered) ...a.sensitivities,
      }.difference(written.toSet()),
    );
  }

  // ────────────────────────────────────────────────────────────────────
  // Conditional → SystemC
  // ────────────────────────────────────────────────────────────────────

  String _conditionalToSC(
    Conditional conditional,
    int indent,
    Map<String, String> inputsMap,
    Map<String, String> outputsMap,
  ) {
    final padding = '  ' * indent;

    if (conditional is ConditionalAssign) {
      final driverExpr = _resolveDriver(conditional.driver, inputsMap);
      final receiver = _resolveReceiver(conditional.receiver, outputsMap);
      return '$padding$receiver = $driverExpr;\n';
    } else if (conditional is If) {
      return _ifToSC(conditional, indent, inputsMap, outputsMap);
    } else if (conditional is Case) {
      return _caseToSC(conditional, indent, inputsMap, outputsMap);
    } else if (conditional is ConditionalGroup) {
      final buf = StringBuffer();
      for (final c in conditional.conditionals) {
        buf.write(_conditionalToSC(c, indent, inputsMap, outputsMap));
      }
      return buf.toString();
    }
    return '';
  }

  String _ifToSC(
    If ifBlock,
    int indent,
    Map<String, String> inputsMap,
    Map<String, String> outputsMap,
  ) {
    final padding = '  ' * indent;
    final buf = StringBuffer();

    for (final iff in ifBlock.iffs) {
      final header = iff == ifBlock.iffs.first
          ? 'if'
          : iff is Else
              ? ' else'
              : ' else if';
      final condition =
          iff is! Else ? ' (${_resolveDriver(iff.condition, inputsMap)})' : '';
      buf.write('$padding$header$condition {\n');
      for (final c in iff.then) {
        buf.write(_conditionalToSC(c, indent + 1, inputsMap, outputsMap));
      }
      buf.write('$padding}');
    }
    buf.writeln();
    return buf.toString();
  }

  String _caseToSC(
    Case caseBlock,
    int indent,
    Map<String, String> inputsMap,
    Map<String, String> outputsMap,
  ) {
    final padding = '  ' * indent;
    final buf = StringBuffer();
    final expr = _resolveDriver(caseBlock.expression, inputsMap);

    // Check if all case items have compile-time constant values
    final allConst = caseBlock.items.every(
      (item) => _isConstCaseItem(item.value),
    );

    // CaseZ requires mask matching — always use if/else
    // Non-const case items also require if/else
    if (caseBlock is CaseZ || !allConst) {
      return _caseToIfElseSC(caseBlock, indent, inputsMap, outputsMap, expr);
    }

    buf.writeln('${padding}switch ($expr) {');
    for (final item in caseBlock.items) {
      buf.writeln('$padding  case ${_constLit(item.value)}:');
      for (final c in item.then) {
        buf.write(_conditionalToSC(c, indent + 2, inputsMap, outputsMap));
      }
      buf.writeln('$padding    break;');
    }
    if (caseBlock.defaultItem != null) {
      buf.writeln('$padding  default:');
      for (final c in caseBlock.defaultItem!) {
        buf.write(_conditionalToSC(c, indent + 2, inputsMap, outputsMap));
      }
      buf.writeln('$padding    break;');
    }
    buf.writeln('$padding}');
    return buf.toString();
  }

  /// Checks whether a case item value is a compile-time constant.
  bool _isConstCaseItem(dynamic value) {
    if (value is Const) {
      return true;
    }
    if (value is LogicValue) {
      return true;
    }
    if (value is Logic) {
      if (value.srcConnection is Const) {
        return true;
      }
      final sl = _synthModuleDefinition.logicToSynthMap[value];
      if (sl != null && sl.isConstant) {
        return true;
      }
      return false;
    }
    return true; // int, string, etc.
  }

  /// Converts a Case/CaseZ block to if/else chain (for non-const items
  /// or CaseZ with z-masks).
  String _caseToIfElseSC(
    Case caseBlock,
    int indent,
    Map<String, String> inputsMap,
    Map<String, String> outputsMap,
    String expr,
  ) {
    final padding = '  ' * indent;
    final buf = StringBuffer();

    for (var i = 0; i < caseBlock.items.length; i++) {
      final item = caseBlock.items[i];
      final condition = _caseItemCondition(
        item.value,
        expr,
        inputsMap,
        isCaseZ: caseBlock is CaseZ,
      );
      final header = i == 0 ? 'if' : ' else if';
      buf.write('$padding$header ($condition) {\n');
      for (final c in item.then) {
        buf.write(_conditionalToSC(c, indent + 1, inputsMap, outputsMap));
      }
      buf.write('$padding}');
    }
    if (caseBlock.defaultItem != null) {
      buf.write(' else {\n');
      for (final c in caseBlock.defaultItem!) {
        buf.write(_conditionalToSC(c, indent + 1, inputsMap, outputsMap));
      }
      buf.write('$padding}');
    }
    buf.writeln();
    return buf.toString();
  }

  /// Generates the condition expression for a case item comparison.
  String _caseItemCondition(
    dynamic value,
    String expr,
    Map<String, String> inputsMap, {
    bool isCaseZ = false,
  }) {
    // Extract LogicValue from Const for CaseZ mask matching
    LogicValue? lv;
    if (value is Const) {
      lv = value.value;
    } else if (value is LogicValue) {
      lv = value;
    }
    if (isCaseZ && lv != null && !lv.isValid) {
      // CaseZ: create mask comparison  (expr & mask) == pattern
      // z bits become don't-care (mask out those bits)
      final width = lv.width;
      // z→0 in mask, 0/1→1 in mask
      var maskStr = '';
      var patStr = '';
      for (var i = width - 1; i >= 0; i--) {
        final bit = lv[i];
        if (bit == LogicValue.z || bit == LogicValue.x) {
          maskStr += '0';
          patStr += '0';
        } else {
          maskStr += '1';
          patStr += bit == LogicValue.one ? '1' : '0';
        }
      }
      final maskVal = BigInt.parse(maskStr, radix: 2);
      final patVal = BigInt.parse(patStr, radix: 2);
      return '($expr & $maskVal) == $patVal';
    }
    if (value is Logic && value is! Const) {
      final resolved = _resolveDriver(value, inputsMap);
      return '$expr == $resolved';
    }
    return '$expr == ${_constLit(value)}';
  }

  /// Resolves a driver Logic to a SystemC read expression using the
  /// SynthModuleDefinition's logicToSynthMap to find the canonical name.
  String _resolveDriver(Logic driver, Map<String, String> inputsMap) {
    if (driver.width == 0) {
      return '0';
    }
    if (driver is Const) {
      return _typedConstExpr(driver.value, driver.width);
    }
    // Look up via logicToSynthMap — the SynthLogic has the canonical name
    final sl = _synthModuleDefinition.logicToSynthMap[driver];
    if (sl != null) {
      return _synthLogicReadExpr(sl);
    }
    // Try to find via source connection chain — handles cases where
    // the Logic object isn't directly in the map but its source is
    var src = driver.srcConnection;
    while (src != null) {
      final srcSl = _synthModuleDefinition.logicToSynthMap[src];
      if (srcSl != null) {
        return _synthLogicReadExpr(srcSl);
      }
      src = src.srcConnection;
    }
    // Fallback: try inputsMap by port name
    if (inputsMap.containsKey(driver.name)) {
      return inputsMap[driver.name]!;
    }
    return '${_scName(driver.name)}.read()';
  }

  /// Resolves a receiver Logic to a SystemC signal name using the
  /// SynthModuleDefinition's logicToSynthMap to find the canonical name.
  String _resolveReceiver(Logic receiver, Map<String, String> outputsMap) {
    // Look up via logicToSynthMap
    final sl = _synthModuleDefinition.logicToSynthMap[receiver];
    if (sl != null) {
      return _scName(sl.name);
    }
    // Fallback
    if (outputsMap.containsKey(receiver.name)) {
      return outputsMap[receiver.name]!;
    }
    return _scName(receiver.name);
  }

  String _constLit(dynamic value) {
    if (value is Const) {
      if (value.value.isValid) {
        return value.value.toBigInt().toString();
      }
      return '0'; // x/z → 0 in SystemC
    } else if (value is LogicValue) {
      if (value.isValid) {
        return value.toBigInt().toString();
      }
      return '0'; // x/z → 0 in SystemC
    } else if (value is Logic) {
      // If the Logic is driven by a Const, resolve to integer literal
      if (value.srcConnection is Const) {
        final cv = (value.srcConnection! as Const).value;
        return cv.isValid ? cv.toBigInt().toString() : '0';
      }
      // Check logicToSynthMap for a constant SynthLogic
      final sl = _synthModuleDefinition.logicToSynthMap[value];
      if (sl != null && sl.isConstant) {
        final constLogic = sl.logics.whereType<Const>().firstOrNull;
        if (constLogic != null) {
          return constLogic.value.isValid
              ? constLogic.value.toBigInt().toString()
              : '0';
        }
      }
      // Fallback: use signal read expression
      return '${value.name}.read()';
    }
    return value.toString();
  }

  // ────────────────────────────────────────────────────────────────────
  // Build all sections
  // ────────────────────────────────────────────────────────────────────

  void _buildModuleBody(
    String Function(Module module) getInstanceTypeOfModule,
  ) {
    _subMembers = _buildSubModuleMembers(getInstanceTypeOfModule);

    final inlineGates = _inlineGateAssignments();
    var processes = _buildProcesses();
    final wireAssigns = _wireAssignments();
    var arrayAssembly = _arrayAssemblyAssignments();
    final subBindings = _buildSubModuleBindings(getInstanceTypeOfModule);
    final inputBindingBridges = _buildInputBindingBridgeMethods();
    if (processes != null) {
      final assemblies = {for (final a in arrayAssembly) ...a.destinations};
      final packed = <String>{};
      processes = _MethodResult(
          setup: processes.setup,
          body: _packClockedArrays(processes.body,
              elsewhere: [
                for (final a in [
                  ...inlineGates,
                  ..._combinationalAssignments,
                  ...wireAssigns,
                ])
                  ...a.bodyLines,
                if (inputBindingBridges != null) ...[
                  inputBindingBridges.setup,
                  inputBindingBridges.body,
                ],
                subBindings,
                ..._constInputInits,
              ].join('\n'),
              assembled: assemblies,
              packed: packed));
      arrayAssembly = [
        for (final a in arrayAssembly)
          if (!a.destinations.any(packed.contains)) a
      ];
    }
    final evaluation = _emitLevelized([
      ...inlineGates,
      ..._combinationalAssignments,
      ...wireAssigns,
      ...arrayAssembly,
    ],
        readElsewhere: [
          if (processes != null) ...[processes.setup, processes.body],
          if (inputBindingBridges != null) ...[
            inputBindingBridges.setup,
            inputBindingBridges.body,
          ],
          subBindings,
          ..._constInputInits,
        ].join('\n'));

    // Build internal signals, appending dummy signals for unconnected
    // submodule outputs (populated by _buildSubModuleBindings above).
    final baseSigs = _buildInternalSignals();
    _internalSigs = [
      baseSigs,
      ..._unconnectedOutputSignals,
      ..._constInputSignals,
    ].where((s) => s.isNotEmpty).join('\n');

    final ctorParts = <String>[
      if (_constInputInits.isNotEmpty) _constInputInits.join('\n'),
      if (evaluation != null) evaluation.setup,
      if (processes != null) processes.setup,
      if (inputBindingBridges != null) inputBindingBridges.setup,
      if (subBindings.isNotEmpty) subBindings,
    ];
    _ctorBody = ctorParts.join();

    final bodyParts = <String>[
      if (evaluation != null) evaluation.body,
      if (processes != null) processes.body,
      if (inputBindingBridges != null) inputBindingBridges.body,
    ];
    _methodBodies = bodyParts.where((s) => s.isNotEmpty).join('\n');
  }

  /// Array elements held in their parent's register instead of separate
  /// signals, by [_packClockedArrays].
  final Set<String> _packedElements = {};

  /// Holds in one register each array whose elements a single clocked
  /// thread writes and only their assembly into the array reads, as the
  /// SystemVerilog holds a packed array.
  ///
  /// The thread updates a local copy of the array, a part per element
  /// written, and writes it back before waiting; the array's separate
  /// element signals and their assembly go away. [elsewhere] is the other
  /// generated text, [assembled] the arrays assembled from their elements,
  /// and [packed] receives the arrays packed. Returns the new [body].
  String _packClockedArrays(String body,
      {required String elsewhere,
      required Set<String> assembled,
      required Set<String> packed}) {
    final methods =
        RegExp(r'^  void (\w+)\(\) \{\n[\s\S]*?^  \}\n', multiLine: true)
            .allMatches(body)
            .toList();
    final texts = [for (final m in methods) m.group(0)!];
    final loop = RegExp(r'^    while \(true\) \{\n', multiLine: true);
    final wait = RegExp(r'^      wait\(\);$', multiLine: true);
    for (final MapEntry(key: parent, value: elements)
        in _arrayElementsByParent.entries) {
      final p = _scName(parent);
      final width = _declaredWidths[p];
      if (width == null || width < 2 || !assembled.contains(p)) {
        continue;
      }
      var next = 0;
      for (final e in elements) {
        next = e.index == next ? next + e.width : -1;
      }
      final names = [for (final e in elements) _scName(e.elemName)];
      RegExp word(String n) => RegExp('\\b$n\\b');
      if (next != width || names.any((n) => word(n).hasMatch(elsewhere))) {
        continue;
      }
      final writers = [
        for (var i = 0; i < methods.length; i++)
          if (names.any((n) => word(n).hasMatch(texts[i]))) i
      ];
      if (writers.length != 1 ||
          methods.where((m) => m[1] == methods[writers.single][1]).length !=
              1) {
        continue;
      }
      var text = texts[writers.single];
      if (loop.allMatches(text).length != 1 ||
          wait.allMatches(text).length != 1) {
        continue;
      }
      final local = 'rohd_next_$p';
      final edited = names.indexed.every((entry) {
        final (i, n) = entry;
        final e = elements[i];
        final write = RegExp('^(\\s*)$n = (.*);\$', multiLine: true);
        if (write.allMatches(text).length != word(n).allMatches(text).length) {
          return false;
        }
        final part = e.width == 1
            ? '[${e.index}]'
            : '.range(${e.index + e.width - 1}, ${e.index})';
        text = text.replaceAllMapped(
            write, (m) => '${m[1]}$local$part = ${m[2]};');
        return true;
      });
      if (!edited) {
        continue;
      }
      texts[writers.single] = text
          .replaceFirstMapped(loop,
              (m) => '${m[0]}      ${systemCType(width)} $local = $p.read();\n')
          .replaceFirst(wait, '      $p = $local;\n      wait();');
      packed.add(p);
      _packedElements.addAll(elements.map((e) => e.elemName));
    }
    final result = StringBuffer();
    var at = 0;
    for (var i = 0; i < methods.length; i++) {
      result
        ..write(body.substring(at, methods[i].start))
        ..write(texts[i]);
      at = methods[i].end;
    }
    return (result..write(body.substring(at))).toString();
  }

  /// Parents whose array elements are written together with partial wire
  /// assignments, by [_wireAssignments].
  final Set<String> _assembledWithPartials = {};

  /// Assignments that assemble individual array element signals back into
  /// their parent signal via concatenation.
  List<_ScMethodAssignment> _arrayAssemblyAssignments() {
    final assignments = <_ScMethodAssignment>[];
    for (final entry in _arrayElementsByParent.entries) {
      final parentName = _scName(entry.key);
      if (_assembledWithPartials.contains(parentName)) {
        continue;
      }
      final elements = entry.value;
      // SystemC concat is MSB-first, so highest index first. Wrap 1-bit
      // (bool) elements in sc_uint<1>() for proper concat.
      final concatParts = elements.reversed.map((e) {
        final read = '${_scName(e.elemName)}.read()';
        return e.width == 1 ? 'sc_uint<1>($read)' : read;
      }).toList();
      assignments.add(_ScMethodAssignment(
        bodyLines: ['    $parentName = (${concatParts.join(', ')});'],
        sensitivities: {for (final e in elements) _scName(e.elemName)},
        destinations: {parentName},
      ));
    }
    return assignments;
  }

  // ────────────────────────────────────────────────────────────────────
  // Final assembly
  // ────────────────────────────────────────────────────────────────────

  String _toSystemC() {
    final moduleName = _scName(getInstanceTypeOfModule(module));
    final buf = StringBuffer()..writeln('SC_MODULE($moduleName) {');

    if (_portsString.isNotEmpty) {
      buf.writeln(_portsString);
    }
    if (_internalSigs.isNotEmpty) {
      buf
        ..writeln()
        ..writeln(_internalSigs);
    }
    if (_subMembers.isNotEmpty) {
      buf
        ..writeln()
        ..writeln(_subMembers);
    }

    buf
      ..writeln()
      ..writeln('  SC_CTOR($moduleName) {');
    if (_ctorBody.isNotEmpty) {
      buf.write(_ctorBody);
    }
    buf.writeln('  }');

    if (_methodBodies.isNotEmpty) {
      buf
        ..writeln()
        ..write(_methodBodies)
        ..writeln();
    }

    buf.writeln('};');
    final text = buf.toString();

    _buildScLineMap(text);

    return text;
  }
}

/// Helper to hold a constructor setup string and method body string.
class _MethodResult {
  final String setup;
  final String body;
  const _MethodResult({required this.setup, required this.body});
}

class _ScMethodAssignment {
  final List<String> bodyLines;
  final Set<String> sensitivities;
  final Set<String> destinations;

  const _ScMethodAssignment({
    required this.bodyLines,
    required this.sensitivities,
    required this.destinations,
  });
}

/// Collects clocked process data for consolidation by (clock, reset) pair.
class _ClockedGroupData {
  final String? resetName;
  bool isAsyncReset;

  /// All distinct trigger events (signal name, edge, and whether it's a port).
  final List<({String signalName, bool isPosedge, bool isPort})> triggers = [];

  final List<String> resetLines = [];
  final List<String> whileBodyLines = [];

  /// Reset assignments taken by the asynchronous reset branch: flop reset
  /// values only.
  final List<String> asyncResetLines = [];

  /// Sequential bodies, which already contain their own reset branch.
  final List<String> resetBodyLines = [];

  _ClockedGroupData({this.resetName, this.isAsyncReset = false});
}

/// A port-compatible SystemC definition that intentionally omits behavior.
@internal
class SystemCStubSynthesisResult extends SynthesisResult {
  /// Why the module behavior was omitted.
  final String reason;

  late final String _portsString = _buildPorts();

  /// Creates an empty SystemC stub synthesis result.
  SystemCStubSynthesisResult(
    super.module,
    super.getInstanceTypeOfModule, {
    required this.reason,
  });

  String _buildPorts() {
    final lines = <String>[];
    for (final entry in module.inputs.entries) {
      lines.add(
        '  ${SystemCSynthesisResult.systemCInType(entry.value.width)} '
        '${SystemCSynthesisResult.systemCIdentifier(entry.key)}'
        '{"${entry.key}"};',
      );
    }
    for (final entry in module.outputs.entries) {
      lines.add(
        '  ${SystemCSynthesisResult.systemCOutType(entry.value.width)} '
        '${SystemCSynthesisResult.systemCIdentifier(entry.key)}'
        '{"${entry.key}"};',
      );
    }
    for (final entry in module.inOuts.entries) {
      lines.add(
        '  ${SystemCSynthesisResult.systemCInOutType(entry.value.width)} '
        '${SystemCSynthesisResult.systemCIdentifier(entry.key)}'
        '{"${entry.key}"};',
      );
    }
    return lines.join('\n');
  }

  @override
  bool matchesImplementation(SynthesisResult other) =>
      other is SystemCStubSynthesisResult &&
      other._portsString == _portsString &&
      other.reason == reason;

  @override
  int get matchHashCode => Object.hash(_portsString, reason);

  String _toSystemC() {
    final moduleName = SystemCSynthesisResult.systemCIdentifier(
      getInstanceTypeOfModule(module),
    );
    return '// WARNING: Empty SystemC stub for ${module.runtimeType}; '
        'behavior is omitted.\n'
        '// Reason: $reason.\n'
        '// TODO: Replace this stub with a supported SystemC implementation.\n'
        'SC_MODULE($moduleName) {\n'
        '${_portsString.isEmpty ? '' : '$_portsString\n'}'
        '\n'
        '  SC_CTOR($moduleName) {}\n'
        '};\n';
  }

  @override
  List<SynthFileContents> toSynthFileContents() => List.unmodifiable([
        SynthFileContents(
          name: instanceTypeName,
          description: 'Empty SystemC stub for $instanceTypeName',
          contents: _toSystemC(),
        ),
      ]);
}
