// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// wide_signals.dart
// Signals of more than 64 bits, as the simulation kernel holds them.
//
// 2026 December 30
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

part of 'signals.dart';

/// The signals of more than 64 bits which [SimulationKernel] holds, and the
/// gates which take them or drive them.
///
/// Such a signal is held as 64-bit words, the lowest first, so that a part of
/// it is taken, or put, by reaching a word or two of it, rather than by making
/// a number of arbitrary size for the whole of it, as its wire would.
///
/// It has the eight words of any signal held by the kernel, of which the first
/// two are instead how many words its value is and how many times it has
/// changed, and then, each as two runs of that many words, as a wire holds a
/// value: its value, its value before it first changed in the tick, and its
/// value before it last changed.
@internal
abstract final class WideSignals {
  static const int _wordsAt = 0;
  static const int _versionAt = 1;
  static const int _valueAt = SimulationKernel._signalWords;

  /// For a sample, the signal it is of, kept where no signal keeps anything.
  static const int _sampledAt = SimulationKernel._preBitsAt;

  /// Where a gate computes a value before it is driven, as two runs of words.
  static Int64List _scratch = Int64List(16);

  static Int64List _scratchFor(int words) =>
      _scratch.length >= 2 * words ? _scratch : _scratch = Int64List(4 * words);

  /// Whether [wire] can be held by [kernel], which one that another kernel
  /// holds cannot.
  static bool _canHold(SimulationKernel kernel, _Wire wire) =>
      wire is! _WireNet &&
      !wire._holdsBits &&
      (wire._heldBy == null || identical(wire._heldBy, kernel));

  /// Makes room for a signal of [width] bits, of [wire] if given, and returns
  /// it.
  static int _allot(SimulationKernel kernel, _Wire? wire, int width) {
    final words = (width + 63) >> 6;

    // whole signals, so that each still has its place among the wires
    final valueWords = (6 * words + SimulationKernel._signalWords - 1) &
        -SimulationKernel._signalWords;
    final signal =
        kernel._allotWords(SimulationKernel._signalWords + valueWords);
    kernel._wires.add(wire);
    for (var i = 0; i < valueWords; i += SimulationKernel._signalWords) {
      kernel._wires.add(null);
    }

    final signals = kernel._signals;
    signals[signal + _wordsAt] = words;
    signals[signal + _versionAt] = 0;
    signals[signal + SimulationKernel._tickAt] = -1;
    signals[signal + SimulationKernel._flagsAt] = SimulationKernel._isWide;
    return signal;
  }

  /// The signal of [wire], which is held here from now on if it was not.
  static int _hold(SimulationKernel kernel, _Wire wire) {
    var signal = wire._kernel;
    if (signal >= 0) {
      return signal;
    }

    signal = _allot(kernel, wire, wire.width);
    final signals = kernel._signals;
    final words = signals[signal];
    final at = signal + _valueAt;
    wire._value!.wideBitsInto(signals, at, at + words);
    signals[signal + SimulationKernel._tickAt] = wire._changedTick;
    final before = wire._preTickValue;
    if (before != null) {
      before.wideBitsInto(signals, at + 2 * words, at + 3 * words);
    } else {
      signals.setRange(at + 2 * words, at + 4 * words, signals, at);
    }
    signals.setRange(at + 4 * words, at + 6 * words, signals, at);

    // the wire keeps the objects last made for its value and for what it was
    // before the tick, with which change and which tick each is of, in what
    // it would use for bits if it held its value as bits
    wire
      .._heldBy = kernel
      .._kernel = signal
      .._bits = 0
      .._preTickBits = before == null ? -1 : wire._changedTick;
    kernel._flagsChanged(wire);
    return signal;
  }

  /// The signal of [wire], or a negative number if it is not held here.
  static int signalOf(SimulationKernel kernel, SimulationWire wire) =>
      !wire._wire._holdsBits && identical(wire._wire._heldBy, kernel)
          ? wire._wire._kernel
          : -1;

  /// How many times the value of [signal] has changed.
  static int versionOf(SimulationKernel kernel, int signal) =>
      kernel._signals[signal + _versionAt];

  /// The value of [signal], which is [width] bits.
  static LogicValue valueOf(SimulationKernel kernel, int signal, int width) {
    final signals = kernel._signals;
    final at = signal + _valueAt;
    return LogicValue.ofWideBits(signals, at, at + signals[signal], width);
  }

  /// The value of [wire], which is held here.
  static LogicValue _valueOfWire(_Wire wire) {
    final kernel = wire._heldBy!;
    final signal = wire._kernel;
    final version = kernel._signals[signal + _versionAt];
    final made = wire._value;
    if (made != null && wire._bits == version) {
      return made;
    }
    wire._bits = version;
    return wire._value = valueOf(kernel, signal, wire.width);
  }

  /// The value [wire], which is held here, had before it first changed in
  /// [tick], which it has changed in.
  static LogicValue _valueBeforeTick(_Wire wire, int tick) {
    final made = wire._preTickValue;
    if (made != null && wire._preTickBits == tick) {
      return made;
    }

    final signals = wire._heldBy!._signals;
    final words = signals[wire._kernel];
    final at = wire._kernel + _valueAt + 2 * words;
    wire._preTickBits = tick;
    return wire._preTickValue =
        LogicValue.ofWideBits(signals, at, at + words, wire.width);
  }

  /// Updates the value of [wire], which is held here, to [value], for a wire
  /// which has checked that it may.
  static void _update(SimulationKernel kernel, _Wire wire, LogicValue value) {
    final signal = wire._kernel;
    final words = kernel._signals[signal];
    final scratch = _scratchFor(words);
    value.wideBitsInto(scratch, 0, words);
    _updateFrom(kernel, signal, scratch, 0, words);
  }

  /// Updates the value of [signal] to that of [source], which is as wide, as
  /// driving its wire with that value would.
  static void driveFrom(SimulationKernel kernel, int signal, int source) {
    final at = source + _valueAt;
    _drive(kernel, signal, kernel._signals, at, at + kernel._signals[source]);
  }

  /// Updates the value of [signal] to the one whose words are in [from], from
  /// [bitsAt] and from [invalidBitsAt], as driving its wire with it would.
  static void _drive(SimulationKernel kernel, int signal, Int64List from,
      int bitsAt, int invalidBitsAt) {
    final flags = kernel._signals[signal + SimulationKernel._flagsAt];
    if (flags & (SimulationKernel._needsWire | SimulationKernel._putting) ==
        0) {
      _updateFrom(kernel, signal, from, bitsAt, invalidBitsAt);
      return;
    }

    final wire = kernel._wires[signal ~/ SimulationKernel._signalWords]!;
    if (flags & SimulationKernel._needsWire != 0) {
      // the wire rejects the value, or constrains it, in the usual way
      wire._drive(
          LogicValue.ofWideBits(from, bitsAt, invalidBitsAt, wire.width));
      return;
    }

    // this is the result of a cycle, so contention!
    final words = kernel._signals[signal];
    final scratch = _scratchFor(words)
      ..fillRange(0, words, 0)
      ..fillRange(words, 2 * words, -1);
    _clearBeyond(scratch, words, 2 * words, wire.width);
    _updateFrom(kernel, signal, scratch, 0, words);
  }

  /// Clears what is beyond [width] bits in the words of [list] up to [end],
  /// and in those up to [otherEnd].
  static void _clearBeyond(Int64List list, int end, int otherEnd, int width) {
    final beyond = width & 63;
    if (beyond != 0) {
      final within = (1 << beyond) - 1;
      list[end - 1] &= within;
      list[otherEnd - 1] &= within;
    }
  }

  /// Updates the value of [signal] to the one whose words are in [from], from
  /// [bitsAt] and from [invalidBitsAt], for a signal which may be.
  static void _updateFrom(SimulationKernel kernel, int signal, Int64List from,
      int bitsAt, int invalidBitsAt) {
    final signals = kernel._signals;
    final words = signals[signal];
    final at = signal + _valueAt;

    // which words differ, with those from the 64th on taken with the first 64
    var changedWords = 0;
    for (var i = 0; i < words; i++) {
      if (signals[at + i] != from[bitsAt + i] ||
          signals[at + words + i] != from[invalidBitsAt + i]) {
        changedWords |= 1 << (i & 63);
      }
    }
    if (changedWords == 0) {
      return;
    }

    final flags = signals[signal + SimulationKernel._flagsAt];
    final tick = _WireLifecycle._tick;
    if (signals[signal + SimulationKernel._tickAt] != tick) {
      // the first change since the tick started, so this was its value then
      signals[signal + SimulationKernel._tickAt] = tick;
      signals.setRange(at + 2 * words, at + 4 * words, signals, at);
      if (flags & SimulationKernel._watched != 0) {
        final wire = kernel._wires[signal ~/ SimulationKernel._signalWords]!;

        // the object for the value, if there is one, is now for what it was
        final isMade =
            wire._value != null && wire._bits == signals[signal + _versionAt];
        wire
          .._preTickValue = isMade ? wire._value : null
          .._preTickBits = tick;
        _WireLifecycle.noteWatchedChange(wire);
      }
    }

    // a listener is told what the value was and what it is, which may both be
    // gone by the time it asks, so they are kept for it
    Int64List? change;
    if (flags & (SimulationKernel._emits | SimulationKernel._tells) != 0) {
      change = Int64List(4 * words)
        ..setRange(2 * words, 4 * words, signals, at);
    }

    signals.setRange(at + 4 * words, at + 6 * words, signals, at);
    for (var i = 0; i < words; i++) {
      signals[at + i] = from[bitsAt + i];
      signals[at + words + i] = from[invalidBitsAt + i];
    }
    signals[signal + _versionAt]++;
    change?.setRange(0, 2 * words, signals, at);

    final fanStart = signals[signal + SimulationKernel._fanStartAt];
    final fanEnd = signals[signal + SimulationKernel._fanEndAt];
    if (fanStart == fanEnd && flags & SimulationKernel._emits == 0) {
      // nothing can be scheduled by a change that nothing hears
      return;
    }

    if (SettleQueue.isHeld) {
      // whatever is holding the queue lets it settle, or abandons it
      _propagate(kernel, signal, flags, fanStart, fanEnd, changedWords, change);
      return;
    }

    SimulationKernel._stackUsed = 0;
    SettleQueue.hold();
    var completed = false;
    try {
      _propagate(kernel, signal, flags, fanStart, fanEnd, changedWords, change);
      completed = true;
    } finally {
      completed ? SettleQueue.release() : SettleQueue.abandon();
    }
  }

  /// Has what depends on [signal] follow its change in [changedWords], where
  /// its [flags] were, its gates are from [fanStart] up to [fanEnd], and
  /// [change] is what it changed to and from, if that was kept.
  static void _propagate(SimulationKernel kernel, int signal, int flags,
      int fanStart, int fanEnd, int changedWords, Int64List? change) {
    final signals = kernel._signals;
    final fan = kernel._fan;
    signals[signal + SimulationKernel._flagsAt] =
        flags | SimulationKernel._putting;

    for (var at = fanStart; at < fanEnd; at++) {
      _evaluate(kernel, fan[at], changedWords, change);
    }

    // a listener may have been added while the gates were evaluated
    if (signals[signal + SimulationKernel._flagsAt] & SimulationKernel._emits !=
        0) {
      final wire = kernel._wires[signal ~/ SimulationKernel._signalWords]!;
      var changed = change;
      if (changed == null) {
        // what it is now, and what it was before it last changed, which are
        // those of this change unless it has changed again since
        final words = signals[signal];
        final at = signal + _valueAt;
        changed = Int64List(4 * words)
          ..setRange(0, 2 * words, signals, at)
          ..setRange(2 * words, 4 * words, signals, at + 4 * words);
      }
      wire.emit(WideValueChanged._(wire.width, changed));
    }

    signals[signal + SimulationKernel._flagsAt] &= ~SimulationKernel._putting;
  }

  /// Puts the [width] bits of [value], at most 64, into the words from [at],
  /// from the bit at [offset].
  static void _deposit(
      SimulationKernel kernel, int at, int offset, int width, int value) {
    final signals = kernel._signals;
    final word = at + (offset >> 6);
    final shift = offset & 63;
    final mask = width == 64 ? -1 : (1 << width) - 1;
    final bits = value & mask;
    signals[word] = (signals[word] & ~(mask << shift)) | (bits << shift);
    if (shift + width > 64) {
      final below = 64 - shift;
      signals[word + 1] =
          (signals[word + 1] & ~(mask >>> below)) | (bits >>> below);
    }
  }

  /// Evaluates [gate] after its input, which is held here, has changed in
  /// [changedWords].
  static void _evaluate(
      SimulationKernel kernel, int gate, int changedWords, Int64List? change) {
    final gates = kernel._gates;
    final signals = kernel._signals;
    final at = gate * SimulationKernel._gateWords;
    final operation = gates[at];
    final inputs = gates[at + 1];
    final in0 = inputs & SimulationKernel._low32;
    final others = gates[at + 2];
    final out = others & SimulationKernel._low32;

    switch (operation & 0xff) {
      case SimulationKernel._subsetOfWide:
        // at most 64 bits, which are in one word or two
        final low = operation >>> 8;
        final width = gates[at + 3];
        final word = low >> 6;
        final last = (low + width - 1) >> 6;
        if (changedWords & ((1 << (word & 63)) | (1 << (last & 63))) == 0) {
          // the subset is up to date unless one of its words changed
          return;
        }

        final from = in0 + _valueAt;
        final words = signals[in0];
        final shift = low & 63;
        var bits = signals[from + word] >>> shift;
        var invalidBits = signals[from + words + word] >>> shift;
        if (last != word) {
          bits |= signals[from + last] << (64 - shift);
          invalidBits |= signals[from + words + last] << (64 - shift);
        }
        final mask = width == 64 ? -1 : (1 << width) - 1;
        kernel.drive(out, bits & mask, invalidBits & mask);
      case SimulationKernel._wideSubset:
        final low = operation >>> 8;
        final width = gates[at + 3];
        final from = in0 + _valueAt + (low >> 6);
        final words = signals[in0];
        final end = in0 + _valueAt + words;
        final shift = low & 63;
        final subsetWords = (width + 63) >> 6;
        final scratch = _scratchFor(subsetWords);
        for (var i = 0; i < subsetWords; i++) {
          var bits = signals[from + i] >>> shift;
          var invalidBits = signals[from + words + i] >>> shift;
          if (shift != 0 && from + i + 1 < end) {
            bits |= signals[from + i + 1] << (64 - shift);
            invalidBits |= signals[from + words + i + 1] << (64 - shift);
          }
          scratch[i] = bits;
          scratch[subsetWords + i] = invalidBits;
        }
        _clearBeyond(scratch, subsetWords, 2 * subsetWords, width);
        _drive(kernel, out, scratch, 0, subsetWords);
      case SimulationKernel._wideConcat:
        // only this input's bits of the concatenation change
        final offset = operation >>> 8;
        final width = gates[at + 3];
        final concatenation = others >>> 32;
        final concatenated = concatenation + _valueAt;
        final concatenatedWords = signals[concatenation];
        final from = in0 + _valueAt;
        final words = signals[in0];
        for (var i = 0; i < words; i++) {
          final bits = min(64, width - 64 * i);
          _deposit(
              kernel, concatenated, offset + 64 * i, bits, signals[from + i]);
          _deposit(kernel, concatenated + concatenatedWords, offset + 64 * i,
              bits, signals[from + words + i]);
        }
        _drive(kernel, out, signals, concatenated,
            concatenated + concatenatedWords);
      case SimulationKernel._wideCopy:
        driveFrom(kernel, out, in0);
      case SimulationKernel._tell:
        // what it changed to and from was kept for this
        final told = kernel._slow[gate]!;
        if (told.isActive) {
          told.notify(WideValueChanged._(
              kernel._wires[in0 ~/ SimulationKernel._signalWords]!.width,
              change!));
        }
      case SimulationKernel._block:
        final flags = signals[out + SimulationKernel._flagsAt];
        if (flags & SimulationKernel._blockExecuting != 0 ||
            (flags == 0 && operation >>> 8 != 0)) {
          kernel._slow[gate]!.notify(SimulationKernel._noEvent);
        }
      case SimulationKernel._wideMux:
        _select(kernel, gate, in0, inputs >>> 32, others >>> 32, out);
      case SimulationKernel._wideSample:
        if (Simulator.phase == SimulatorPhase.clkStable) {
          // probably another flop driving it, so the sample is taken later
          final flags = signals[out + SimulationKernel._flagsAt];
          if (flags & SimulationKernel._samplePending == 0) {
            signals[out + SimulationKernel._flagsAt] =
                flags | SimulationKernel._samplePending;
            kernel._pendSample(out);
          }
        } else {
          kernel._slow[gate]!.notify(SimulationKernel._noEvent);
        }
    }
  }

  /// Evaluates [gate], which is one of [operation] that drives a signal held
  /// here, after an input of at most 64 bits has changed to the value given
  /// by [bits] and [invalidBits].
  static void _evaluateForNarrow(SimulationKernel kernel, int gate,
      int operation, int bits, int invalidBits) {
    final gates = kernel._gates;
    final at = gate * SimulationKernel._gateWords;
    final others = gates[at + 2];
    final out = others & SimulationKernel._low32;
    if (operation & 0xff == SimulationKernel._wideMux) {
      final inputs = gates[at + 1];
      _select(kernel, gate, inputs & SimulationKernel._low32, inputs >>> 32,
          others >>> 32, out);
      return;
    }

    // only this input's bits of the concatenation change
    final signals = kernel._signals;
    final concatenation = others >>> 32;
    final concatenated = concatenation + _valueAt;
    final words = signals[concatenation];
    final offset = operation >>> 8;
    final width = gates[at + 3];
    _deposit(kernel, concatenated, offset, width, bits);
    _deposit(kernel, concatenated + words, offset, width, invalidBits);
    _drive(kernel, out, signals, concatenated, concatenated + words);
  }

  /// Drives [out] with [d0] or [d1] as [control] is 0 or 1, and otherwise
  /// notifies the listener which described [gate].
  static void _select(
      SimulationKernel kernel, int gate, int control, int d0, int d1, int out) {
    final signals = kernel._signals;
    if (signals[control + SimulationKernel._invalidAt] != 0) {
      kernel._slow[gate]!.notify(SimulationKernel._noEvent);
    } else {
      driveFrom(kernel, out, signals[control] == 0 ? d0 : d1);
    }
  }

  /// Makes room for a sample of [sampled], which is [value] to start with,
  /// and returns it.
  static int _newSample(
      SimulationKernel kernel, int sampled, LogicValue value) {
    final sample = _allot(kernel, null, value.width);
    kernel._signals[sample + _sampledAt] = sampled;
    setSample(kernel, sample, value);
    return sample;
  }

  /// Takes [sample], which is of a signal held here.
  static void _takeSample(SimulationKernel kernel, int sample) {
    final signals = kernel._signals;
    final words = signals[sample];
    final from = signals[sample + _sampledAt] + _valueAt;
    signals.setRange(
        sample + _valueAt, sample + _valueAt + 2 * words, signals, from);
    signals[sample + _versionAt]++;
  }

  /// Makes [sample] the value [value], which is as wide.
  static void setSample(SimulationKernel kernel, int sample, LogicValue value) {
    final signals = kernel._signals;
    final at = sample + _valueAt;
    value.wideBitsInto(signals, at, at + signals[sample]);
    signals[sample + _versionAt]++;
  }

  /// Makes [sample] the value of [wire], which is as wide.
  static void sampleFrom(
      SimulationKernel kernel, int sample, SimulationWire wire) {
    if (signalOf(kernel, wire) >= 0) {
      final signals = kernel._signals;
      final at = sample + _valueAt;
      signals.setRange(
          at, at + 2 * signals[sample], signals, wire._wire._kernel + _valueAt);
      signals[sample + _versionAt]++;
    } else {
      setSample(kernel, sample, wire.value);
    }
  }
}

/// A change of a value of more than 64 bits held by [SimulationKernel], whose
/// values are only made into objects if asked for.
@internal
final class WideValueChanged implements LogicValueChanged {
  /// The number of bits in the values.
  final int width;

  /// The words of [newValue] and then those of [previousValue], each as
  /// [WideSignals] holds a value.
  final Int64List _words;

  LogicValue? _newValue;
  LogicValue? _previousValue;

  WideValueChanged._(this.width, this._words);

  @override
  LogicValue get newValue =>
      _newValue ??= LogicValue.ofWideBits(_words, 0, _words.length >> 2, width);

  @override
  LogicValue get previousValue => _previousValue ??= LogicValue.ofWideBits(
      _words, _words.length >> 1, 3 * (_words.length >> 2), width);

  @override
  String toString() => '$previousValue  -->  $newValue';
}
