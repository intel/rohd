// Copyright (C) 2021-2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// bus.dart
// Definition for modules related to bus operations
//
// 2021 August 2
// Author: Max Korbel <max.korbel@intel.com>

import 'dart:math' show max, min;

import 'package:meta/meta.dart';
import 'package:rohd/rohd.dart';
import 'package:rohd/src/modules/evaluated_directly.dart';
import 'package:rohd/src/signals/signals.dart';
import 'package:rohd/src/utilities/synchronous_propagator.dart';
import 'package:rohd/src/utilities/web.dart';

/// A [Module] which gives access to a subset range of signals of the input.
///
/// The returned signal is inclusive of both the [startIndex] and [endIndex].
/// The output [subset] will have width equal to `|endIndex - startIndex| + 1`.
///
/// This module also supports nets, allowing subsets to be bidirectional.
///
/// A non-net [subset] used as the receiver of a continuous assignment updates
/// the matching range of the source bus.
class BusSubset extends Module with InlineSystemVerilog, EvaluatedDirectly {
  /// Name for the input port of this module.
  late final String _originalName;

  /// Name for the output port of this module.
  late final String _subsetName;

  /// The input to get a subset of.
  ///
  /// This is the [input] or [inOut] of this module, and thus should not be
  /// directly connected to outside of this module.
  late final Logic original;

  /// The output, a subset of [original].
  late final Logic subset;

  /// Start index of the subset.
  final int startIndex;

  /// End index of the subset.
  final int endIndex;

  /// Indicates whether this operates bidirectionally on nets.
  final bool _isNet;

  /// The source bus outside of this module.
  final Logic _source;

  @internal
  @override
  bool get isWiresOnly => true;

  @override
  String get resultSignalName => _subsetName;

  @override
  List<String> get expressionlessInputs => [_originalName];

  /// Constructs a [Module] that accesses a subset from [bus] which ranges
  /// from [startIndex] to [endIndex] (inclusive of both).
  ///
  /// When, [bus] has a width of '1', [startIndex] and [endIndex] are ignored
  /// in the generated SystemVerilog.
  BusSubset(
    Logic bus,
    this.startIndex,
    this.endIndex, {
    super.name = 'bussubset',
  })  : _isNet = bus.isNet,
        _source = bus,
        _lowIndex = min(startIndex, endIndex),
        _highIndexExclusive = max(startIndex, endIndex) + 1 {
    // If a converted index value is still -ve then it's an Index out of bounds
    // on a Logic Bus
    if (startIndex < 0 || endIndex < 0) {
      throw Exception(
        'Start ($startIndex) and End ($endIndex) must be greater than or '
        'equal to 0.',
      );
    }
    // If the +ve indices are more than Logic bus width, Index out of bounds
    if (endIndex > bus.width - 1 || startIndex > bus.width - 1) {
      throw Exception(
        'Index out of bounds, indices $startIndex and $endIndex must be less'
        ' than ${bus.width}',
      );
    }

    _originalName = Naming.unpreferredName('original_${bus.name}');
    _subsetName = Naming.unpreferredName(
      'subset_${endIndex}_${startIndex}_${bus.name}',
    );

    final newWidth = (endIndex - startIndex).abs() + 1;

    if (_isNet) {
      original = addInOut(_originalName, bus, width: bus.width);
      subset = LogicNet(
        width: newWidth,
        name: _subsetName,
        naming: Naming.unnamed,
      );
      final internalSubset = addInOut(_subsetName, subset, width: newWidth);

      if (startIndex > endIndex) {
        // reverse case
        for (var i = 0; i < newWidth; i++) {
          internalSubset.quietlyMergeSubsetTo(
            original[startIndex - i] as LogicNet,
            start: endIndex + i,
          );
        }
      } else {
        // normal case
        (original as LogicNet).quietlyMergeSubsetTo(
          internalSubset,
          start: startIndex,
        );
      }
    } else {
      original = addInput(_originalName, bus, width: bus.width);
      subset = addOutput(_subsetName, width: newWidth);

      subset
        ..setReceiverResolver(_resolveReceiver)
        ..setSubsetReceiverResolver(_resolveSubsetReceiver)
        ..makeUnassignable(
          reason: 'A BusSubset view can only receive continuous assignments.',
        );

      _setup();
    }
  }

  bool _resolveReceiver(Logic source) {
    _resolveSubsetReceiver(source.elements, 0);
    return true;
  }

  bool _resolveSubsetReceiver(List<Logic> sourceElements, int start) {
    for (var index = 0; index < sourceElements.length; index++) {
      final sourceIndex = startIndex <= endIndex
          ? startIndex + start + index
          : startIndex - start - index;
      _source.assignSubset([sourceElements[index]], start: sourceIndex);
    }
    return true;
  }

  /// Performs setup steps for custom functional behavior.
  void _setup() {
    _execute(); // for initial values
    evaluateOnChange(original, (args) {
      // the subset is up to date unless one of its bits changed
      final span = _changedSpanOf(args);
      if (span != null &&
          span.$1 < _highIndexExclusive &&
          span.$2 >= _lowIndex) {
        _execute();
      }
    });
  }

  @override
  List<SynchronousSubscription<LogicValueChanged>>? directListeners(int count) {
    final original = _isNet ? null : this.original.simulationWire;
    final subset = this.subset.simulationWire;
    if (original == null || subset == null) {
      return null;
    }

    return [
      for (var i = 0; i < count; i++)
        _SubsetListener(original, subset, startIndex, endIndex, _lowIndex,
            _highIndexExclusive)
    ];
  }

  /// The most recent change event whose changed bits were computed.
  ///
  /// Every subset of a signal receives the same event in turn, so the span is
  /// computed once per change.
  static LogicValueChanged? _lastSpanEvent;

  /// The changed bit span of [_lastSpanEvent].
  static (int, int)? _lastSpan;

  /// The lowest and highest changed bits of [event], or `null` if none.
  static (int, int)? _changedSpanOf(LogicValueChanged event) {
    if (!identical(event, _lastSpanEvent)) {
      _lastSpanEvent = event;
      _lastSpan = event.newValue.differingBitSpan(event.previousValue);
    }
    return _lastSpan;
  }

  /// The lowest bit of [original] included in [subset].
  final int _lowIndex;

  /// One past the highest bit of [original] included in [subset].
  final int _highIndexExclusive;

  /// Executes the functional behavior of this gate.
  void _execute() {
    final value = original.value;
    if (startIndex == endIndex) {
      // a single bit is one of the shared 0, 1, x, or z values
      subset.put(value.getIndexUnchecked(startIndex));
      return;
    }

    final range = value.getRangeUnchecked(_lowIndex, _highIndexExclusive);
    subset.put(endIndex < startIndex ? range.reversed : range);
  }

  /// A regular expression that will have matches if an expression is included.
  static final RegExp _expressionRegex = RegExp("[()']");

  @override
  String inlineVerilog(Map<String, String> inputs) {
    assert(
      inputs.length == 1 || (inputs.length == 2 && _isNet),
      'BusSubset has exactly one input, but saw $inputs.',
    );

    final a = inputs[_originalName]!;

    assert(
      !a.contains(_expressionRegex),
      'Inputs to bus concat cannot contain any expressions.',
    );

    // When, input width is 1, ignore startIndex and endIndex
    if (original.width == 1) {
      return a;
    }

    // SystemVerilog cannot select from a part-select, such as a field of an
    // array element, so select from the signal it was taken from instead.
    var base = a;
    var offset = 0;
    final partSelect = _partSelectRegex.firstMatch(a);
    if (partSelect != null) {
      base = partSelect.group(1)!;
      offset = int.parse(partSelect.group(3)!);
    }

    // SystemVerilog doesn't allow reverse-order select to reverse a bus,
    // so do it manually
    if (startIndex > endIndex) {
      final concatContents = List.generate(
        startIndex - endIndex + 1,
        (i) => '$base[${offset + endIndex + i}]',
      ).join(',');
      return '{$concatContents}';
    }

    final low = offset + startIndex;
    final high = offset + endIndex;
    final sliceString = low == high ? '[$low]' : '[$high:$low]';
    return '$base$sliceString';
  }

  /// Matches a name ending in a part-select, capturing the name it selects
  /// from and the select's upper and lower bounds.
  static final RegExp _partSelectRegex = RegExp(r'^(.+)\[(\d+):(\d+)\]$');
}

/// A [Module] that performs concatenation of signals into one bigger [Logic].
///
/// The concatenation occurs such that index 0 of `signals` is the *most*
/// significant bit(s).
///
/// You can use convenience functions from [LogicConcat] to more easily use
/// this [Module].
///
/// This module supports nets, allowing concatenation to be bidirectionally
/// driven. When [out] is used as the receiver of a continuous assignment, the
/// corresponding portions of the source drive the original input signals.
class Concat extends Module with InlineSystemVerilog, EvaluatedDirectly {
  final String _out = Naming.unpreferredName('concatd');

  /// A regular expression that will have matches if an expression is a single
  /// bit select of a signal or packed array element.
  static final RegExp _singleBitSelectRegex = RegExp(
    r'^\(?([A-Za-z_][A-Za-z0-9_$]*(?:\[\d+\])*)\[(\d+)\]\)?$',
  );

  /// The output port containing concatenated signals.
  late final Logic out;

  final List<Logic> _receiverSignals;

  final List<Logic> _concatInputs = [];

  final List<LogicNet> _netInputSources = [];

  /// Whether this [Concat] concatenates [LogicNet]s (so its output is a net
  /// that can be driven bidirectionally).
  @internal
  final bool isNet;

  @internal
  @override
  bool get isWiresOnly => true;

  /// Constructs a [Module] which concatenates [signals] into one large [out].
  Concat(List<Logic> signals, {super.name = 'concat'})
      : _receiverSignals = List.unmodifiable(signals),
        isNet = signals.any((e) => e.isNet) {
    final outputWidth =
        _receiverSignals.fold(0, (total, signal) => total + signal.width);

    if (isNet) {
      out = LogicNet(name: _out, width: outputWidth, naming: Naming.unnamed);
      final internalOut = addInOut(_out, out, width: outputWidth);
      final reversedSignals = _receiverSignals.reversed.toList(growable: false);

      // Keep the net-port shape available to synthesis without connecting this
      // view to its original signals until it is used as a driver.
      var start = 0;
      for (var inputIndex = 0;
          inputIndex < reversedSignals.length;
          inputIndex++) {
        final signal = reversedSignals[inputIndex];
        final inputName = Naming.unpreferredName('in$inputIndex');
        final inputSource = LogicNet(
          width: signal.width,
          naming: Naming.unnamed,
        );
        _netInputSources.add(inputSource);
        final concatInput = addInOut(
          inputName,
          inputSource,
          width: signal.width,
        );
        _concatInputs.add(concatInput);
        internalOut.quietlyMergeSubsetTo(concatInput, start: start);
        start += concatInput.width;
      }

      out.setDriverResolver(() {
        for (var index = 0; index < reversedSignals.length; index++) {
          _netInputSources[index] <= reversedSignals[index];
        }
      });
    } else {
      var idx = 0;
      for (final signal in _receiverSignals.reversed) {
        // Reverse so bit 0 is the last thing in the input list.
        final inputName = Naming.unpreferredName('in${idx++}');
        _concatInputs.add(addInput(inputName, signal, width: signal.width));
      }

      out = addOutput(_out, width: outputWidth);

      _execute(); // for initial values
      var offset = 0;
      for (final concatInput in _concatInputs) {
        final inputOffset = offset;
        evaluateOnChange(concatInput, (args) {
          // only this input's bits of the output change
          _value = _value.withSet(inputOffset, args.newValue);
          out.put(_value);
        });
        offset += concatInput.width;
      }
    }

    out.setReceiverResolver(_resolveReceiver);
    if (!isNet) {
      out
        ..setSubsetReceiverResolver(_resolveSubsetReceiver)
        ..makeUnassignable(
          reason: 'A Concat view can only receive continuous assignments.',
        );
    }
  }

  bool _resolveReceiver(Logic source) {
    if (isNet && _receiverSignals.any((signal) => !signal.isNet)) {
      return false;
    }

    var start = 0;
    for (final signal in _receiverSignals.reversed) {
      final end = start + signal.width;
      if (signal.width > 0) {
        signal <= source.getRange(start, end);
      }
      start = end;
    }
    return true;
  }

  bool _resolveSubsetReceiver(List<Logic> sourceElements, int start) {
    if (isNet) {
      return false;
    }

    var receiverStart = 0;
    for (final signal in _receiverSignals.reversed) {
      final receiverEnd = receiverStart + signal.width;
      final updateStart = max(start, receiverStart);
      final updateEnd = min(start + sourceElements.length, receiverEnd);
      if (updateStart < updateEnd) {
        signal.assignSubset(
          sourceElements.sublist(
            updateStart - start,
            updateEnd - start,
          ),
          start: updateStart - receiverStart,
        );
      }
      receiverStart = receiverEnd;
    }
    return true;
  }

  /// The most recent concatenation of the inputs, tracked separately because
  /// the value of [out] may be constrained by its receiver (e.g. enums).
  LogicValue _value = LogicValue.empty;

  /// Executes the functional behavior of this gate.
  void _execute() {
    _value = LogicValue.ofIterable(
      _concatInputs.map((e) => e.value),
    );
    out.put(_value);
  }

  @override
  List<SynchronousSubscription<LogicValueChanged>>? directListeners(int count) {
    final out = this.out.simulationWire;
    if (out == null) {
      return null;
    }

    // shared by the inputs in place of [_value], which is no longer updated
    final concatenated = _Concatenated(_value, out);
    final listeners = <SynchronousSubscription<LogicValueChanged>>[];
    var offset = 0;
    for (final concatInput in _concatInputs) {
      listeners.add(_ConcatListener(concatenated, offset, concatInput.width));
      offset += concatInput.width;
    }
    return listeners;
  }

  @override
  String get resultSignalName => _out;

  @override
  String instantiationVerilog(
    String instanceType,
    String instanceName,
    Map<String, String> ports,
  ) {
    final result = ports[resultSignalName];
    final inputPorts = Map<String, String>.of(ports)..remove(resultSignalName);
    final packedArrayAlias = _packedArrayAlias(inputPorts);
    return packedArrayAlias == null
        ? super.instantiationVerilog(instanceType, instanceName, ports)
        : 'assign $result = $packedArrayAlias;';
  }

  @override
  String inlineVerilog(Map<String, String> inputs) {
    assert(
      inputs.length == _concatInputs.length ||
          (inputs.length == _concatInputs.length + 1 && isNet),
      'This concat has ${_concatInputs.length} inputs,'
      ' but saw $inputs with ${inputs.length} values.',
    );

    final packedArrayAlias = _packedArrayAlias(inputs);
    if (packedArrayAlias != null) {
      return packedArrayAlias;
    }

    // Calculate all width descriptions upfront to determine alignment
    final validInputs =
        _concatInputs.reversed.where((e) => e.width > 0).toList();
    final operands = _collapseContiguousBitSelects(validInputs, inputs);

    // If there's only one element, no need for width descriptions
    if (operands.length == 1) {
      return operands.first.expression;
    }

    final widthDescriptions = <({int upper, int? lower})>[];
    var upperIndex = out.width - 1;

    // First pass: calculate all width descriptions
    for (final operand in operands) {
      if (operand.width > 1) {
        final lowerIndex = upperIndex - operand.width + 1;
        widthDescriptions.add((upper: upperIndex, lower: lowerIndex));
      } else {
        widthDescriptions.add((upper: upperIndex, lower: null));
      }
      upperIndex -= operand.width;
    }

    // Find maximum width for alignment
    final maxUpperWidth = widthDescriptions.isEmpty
        ? 0
        : widthDescriptions
            .map((desc) => desc.upper.toString().length)
            .reduce(max);
    final maxLowerWidth =
        widthDescriptions.where((desc) => desc.lower != null).isEmpty
            ? 0
            : widthDescriptions
                .where((desc) => desc.lower != null)
                .map((desc) => desc.lower!.toString().length)
                .reduce(max);

    // Second pass: generate aligned output
    upperIndex = out.width - 1;
    final inputLines = <String>[];
    var descIndex = 0;

    for (final operand in operands) {
      final desc = widthDescriptions[descIndex++];

      String alignedDesc;
      if (desc.lower != null) {
        final paddedUpper = desc.upper.toString().padLeft(maxUpperWidth);
        final paddedLower = desc.lower!.toString().padLeft(maxLowerWidth);
        alignedDesc = '$paddedUpper:$paddedLower';
      } else {
        // For single bits, right-align to the total width (upper:lower format)
        final totalWidth =
            maxUpperWidth + (maxLowerWidth > 0 ? 1 + maxLowerWidth : 0);
        alignedDesc = desc.upper.toString().padLeft(totalWidth);
      }

      upperIndex -= operand.width;
      final maybeComma =
          upperIndex >= 0 ? ',' : ' '; // space at end for alignment
      inputLines.add('${operand.expression}$maybeComma /* $alignedDesc */');
    }

    return '''
{
${inputLines.join('\n')}
}''';
  }

  /// Returns the source array for a natural-order packing of a packed 1D array.
  String? _packedArrayAlias(Map<String, String> inputs) {
    if (isNet || _concatInputs.isEmpty) {
      return null;
    }

    final firstSource = _concatInputs.first.srcConnection;
    final array = firstSource?.parentStructure;
    if (array is! BaseLogicArray ||
        array.dimensions.length != 1 ||
        array.numUnpackedDimensions != 0 ||
        array.elements.length != _concatInputs.length) {
      return null;
    }

    String? arrayExpression;
    for (var index = 0; index < _concatInputs.length; index++) {
      final input = _concatInputs[index];
      final source = input.srcConnection;
      if (source?.parentStructure != array || source?.arrayIndex != index) {
        return null;
      }

      final match = _singleBitSelectRegex.firstMatch(inputs[input.name]!);
      if (match == null ||
          int.parse(match.group(2)!) != index ||
          (arrayExpression != null && match.group(1) != arrayExpression)) {
        return null;
      }
      arrayExpression ??= match.group(1);
    }

    return arrayExpression;
  }

  /// Rewrites runs of adjacent descending single-bit selects from the same
  /// packed signal into wider SystemVerilog slices.
  ///
  /// For example, `a[7], a[6], a[5]` becomes `a[7:5]`, and
  /// `a[0][1], a[0][0]` becomes `a[0][1:0]`. Ascending runs are intentionally
  /// left expanded because SystemVerilog slices cannot reverse bit order with
  /// `lower:upper` syntax.
  List<({String expression, int width})> _collapseContiguousBitSelects(
    List<Logic> validInputs,
    Map<String, String> inputs,
  ) {
    final operands = <({String expression, int width})>[];

    var index = 0;
    while (index < validInputs.length) {
      final input = validInputs[index];
      final expression = inputs[input.name]!;
      final selectedBit = _singleBitSelect(input, expression);
      if (selectedBit == null) {
        operands.add((expression: expression, width: input.width));
        index++;
        continue;
      }

      var lowerIndex = selectedBit.index;
      var endIndex = index + 1;
      while (endIndex < validInputs.length) {
        final nextInput = validInputs[endIndex];
        final nextExpression = inputs[nextInput.name]!;
        final nextSelectedBit = _singleBitSelect(nextInput, nextExpression);
        if (nextSelectedBit == null ||
            nextSelectedBit.source != selectedBit.source ||
            nextSelectedBit.index != lowerIndex - 1) {
          break;
        }

        lowerIndex = nextSelectedBit.index;
        endIndex++;
      }

      if (endIndex == index + 1) {
        operands.add((expression: expression, width: input.width));
      } else {
        operands.add((
          expression: '${selectedBit.source}[${selectedBit.index}:$lowerIndex]',
          width: endIndex - index,
        ));
      }
      index = endIndex;
    }

    return operands;
  }

  /// Parses [expression] as a single-bit select of a packed signal when it is
  /// safe to participate in slice collapsing.
  ///
  /// Returns `null` for multi-bit inputs, non-select expressions, or selects
  /// sourced from unpacked arrays.
  ({String source, int index})? _singleBitSelect(
    Logic input,
    String expression,
  ) {
    if (input.width != 1 || _hasUnpackedArraySource(input.srcConnection)) {
      return null;
    }

    final match = _singleBitSelectRegex.firstMatch(expression);
    if (match == null) {
      return null;
    }

    return (source: match.group(1)!, index: int.parse(match.group(2)!));
  }

  /// Walks up [logic]'s containing structures to detect unpacked arrays.
  ///
  /// SystemVerilog packed slices are not interchangeable with unpacked array
  /// indexing, so any unpacked array source disables bit-select collapsing.
  bool _hasUnpackedArraySource(Logic? logic) {
    var current = logic;
    while (current?.parentStructure != null) {
      final parentStructure = current!.parentStructure!;
      if (parentStructure is BaseLogicArray &&
          parentStructure.numUnpackedDimensions > 0) {
        return true;
      }
      current = parentStructure;
    }

    return false;
  }
}

/// The most recent concatenation of the inputs of a [Concat], for use in place
/// of [Concat._value] once simulation refers only to wires.
class _Concatenated {
  /// The concatenation, unless [onBits].
  LogicValue value;

  /// The wire of [Concat.out].
  final SimulationWire out;

  /// Whether the concatenation is kept as [bits] and [invalidBits], which it
  /// is if [out] holds its value as bits.
  final bool onBits;

  /// If [onBits], a bit set for each bit of the concatenation which is `1` or
  /// `z`.
  int bits;

  /// If [onBits], a bit set for each bit of the concatenation which is `x` or
  /// `z`.
  int invalidBits;

  /// The kernel which keeps the concatenation, at [kept], once it drives [out]
  /// for any of the inputs, after which it is no longer kept here.
  SimulationKernel? kernel;
  int kept = -1;

  /// Starts from [value].
  _Concatenated(this.value, this.out)
      : onBits = out.holdsBits,
        bits = out.holdsBits ? value.smallValueBits : 0,
        invalidBits = out.holdsBits ? value.smallInvalidBits : 0;
}

/// A listener to an input of a [Concat], which updates the bits of that input
/// in the concatenation.
final class _ConcatListener extends SynchronousSubscription<LogicValueChanged>
    implements KernelGate {
  final _Concatenated _concatenated;

  /// The position of the input in the concatenation.
  final int _offset;

  /// The number of bits of the input.
  final int _width;

  /// The bits of the concatenation which are those of the input.
  final int _inputMask;

  _ConcatListener(this._concatenated, this._offset, this._width)
      : _inputMask =
            _concatenated.onBits ? LogicValue.smallMask(_width) << _offset : 0,
        super.direct();

  @override
  void describeTo(KernelGates gates) {
    final concatenated = _concatenated;
    if (concatenated.kernel != null &&
        !identical(concatenated.kernel, gates.kernel)) {
      return;
    }

    final kept = concatenated.onBits
        ? gates.concat(concatenated.out, _offset, _width,
            concatenation: concatenated.kept,
            bits: concatenated.bits,
            invalidBits: concatenated.invalidBits)
        : gates.concatWide(
            concatenated.out, _offset, _width, concatenated.value,
            concatenation: concatenated.kept);
    if (kept >= 0) {
      concatenated
        ..kernel = gates.kernel
        ..kept = kept;
    }
  }

  @override
  void notify(LogicValueChanged args) {
    final concatenated = _concatenated;
    if (concatenated.onBits) {
      // only this input's bits of the output change
      final int newBits;
      final int newInvalidBits;
      if (args is SmallValueChanged) {
        newBits = args.newBits;
        newInvalidBits = args.newInvalidBits;
      } else {
        final newValue = args.newValue;
        newBits = newValue.smallValueBits;
        newInvalidBits = newValue.smallInvalidBits;
      }
      final mask = _inputMask;
      final kernel = concatenated.kernel;
      if (kernel != null) {
        // the kernel keeps it, for the inputs it drives the output for
        final kept = concatenated.kept;
        final bits =
            (kernel.bitsOf(kept) & ~mask) | ((newBits << _offset) & mask);
        final invalidBits = (kernel.invalidBitsOf(kept) & ~mask) |
            ((newInvalidBits << _offset) & mask);
        kernel.setSample(kept, bits, invalidBits);
        concatenated.out.driveBits(bits, invalidBits);
        return;
      }

      final bits = concatenated.bits =
          (concatenated.bits & ~mask) | ((newBits << _offset) & mask);
      final invalidBits = concatenated.invalidBits =
          (concatenated.invalidBits & ~mask) |
              ((newInvalidBits << _offset) & mask);
      concatenated.out.driveBits(bits, invalidBits);
      return;
    }

    final kernel = concatenated.kernel;
    if (kernel != null) {
      final value =
          WideSignals.valueOf(kernel, concatenated.kept, concatenated.out.width)
              .withSet(_offset, args.newValue);
      WideSignals.setSample(kernel, concatenated.kept, value);
      concatenated.out.drive(value);
      return;
    }

    final value =
        concatenated.value = concatenated.value.withSet(_offset, args.newValue);
    concatenated.out.drive(value);
  }
}

/// A listener to the original of a [BusSubset], which drives the subset when
/// any of its bits change.
final class _SubsetListener extends SynchronousSubscription<LogicValueChanged>
    implements KernelGate {
  final SimulationWire _original;
  final SimulationWire _subset;
  final int _start;
  final int _end;
  final int _low;
  final int _high;

  /// Whether the subset is taken from the bits of the original, which it is
  /// when both hold their values as bits and the subset is not reversed.
  final bool _onBits;

  /// If [_onBits], the bits of the original in the subset, from [_low].
  final int _mask;

  _SubsetListener(this._original, this._subset, this._start, this._end,
      this._low, this._high)
      : _onBits = _original.holdsBits && _subset.holdsBits && _start <= _end,
        _mask =
            _high - _low <= INT_BITS ? LogicValue.smallMask(_high - _low) : 0,
        super.direct();

  @override
  void describeTo(KernelGates gates) {
    // also of an original held as words, unless the subset is reversed
    if (_onBits || (!_original.holdsBits && _start <= _end)) {
      gates.subset(_original, _subset, _low, _high - _low);
    }
  }

  @override
  void notify(LogicValueChanged args) {
    if (_onBits && args is SmallValueChanged) {
      // the subset is up to date unless one of its bits changed
      final changed = (args.newBits ^ args.previousBits) |
          (args.newInvalidBits ^ args.previousInvalidBits);
      if ((changed >>> _low) & _mask == 0) {
        return;
      }
      _subset.driveBits((_original.bits >>> _low) & _mask,
          (_original.invalidBits >>> _low) & _mask);
      return;
    }

    // the subset is up to date unless one of its bits changed
    final span = BusSubset._changedSpanOf(args);
    if (span == null || span.$1 >= _high || span.$2 < _low) {
      return;
    }

    final value = _original.value;
    if (_start == _end) {
      _subset.drive(value.getIndexUnchecked(_start));
    } else {
      final range = value.getRangeUnchecked(_low, _high);
      _subset.drive(_end < _start ? range.reversed : range);
    }
  }
}
