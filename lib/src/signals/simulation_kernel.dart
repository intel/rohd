// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// simulation_kernel.dart
// Arrays which hold the simulation state of signals and gates of built designs.
//
// 2026 December 30
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

part of 'signals.dart';

/// A listener to a signal whose work [SimulationKernel] can do itself, from
/// its arrays, once the design is complete.
@internal
// ignore: one_member_abstracts - what listeners of several classes share
abstract interface class KernelGate {
  /// Describes to [gates] what this does when it is notified.
  ///
  /// If every signal it uses can be held by the kernel, the kernel does that
  /// from then on, and this is no longer notified.
  void describeTo(KernelGates gates);
}

/// What a block which executes on an edge of a trigger does on that edge, for
/// [SimulationKernel] to have it done without reaching the block.
@internal
// ignore: one_member_abstracts - only the plan of a block is this
abstract interface class KernelEdgeAction {
  /// Does what the block does on the edge.
  void runOnEdge();
}

/// A listener to a trigger of a block, when [SimulationKernel] decides whether
/// the block is to execute.
@internal
// ignore: one_member_abstracts - for a listener which is also a gate
abstract interface class KernelTrigger {
  /// Executes the block as it would have been once the clocks are stable,
  /// when that is not just running its [KernelEdgeAction].
  void executeWithCare();
}

/// The values of the signals of a built design, and what its gates do with
/// them, in arrays, so that simulating reaches a few bytes for each signal and
/// gate, next to those of its neighbours, rather than objects spread across
/// memory.
///
/// A signal held here still has its wire, which reads its value from here. A
/// change of it is heard of in the order its listeners were added, as it would
/// have been by them: a gate held here is evaluated where the listener it
/// replaced was notified, and a listener which was among those and is not a
/// gate is told of the change in its place among them. Its wire is notified
/// of a change only for listeners which come after all of those.
///
/// Each design has a kernel of its own, which is reached only from the design
/// and so lasts as long as it does, unless it shares a signal with a design
/// which was built before it, when the kernel of that one holds it too.
@internal
final class SimulationKernel {
  SimulationKernel._();

  /// Whether built designs are held here.
  static bool enabled = !kIsJs;

  /// Whether every signal of a built design is held here, rather than only
  /// those which something held here uses, to test that a signal behaves the
  /// same wherever its value is held.
  static bool holdsEverySignal = false;

  /// How many signals are held here, including the state of gates.
  int get signalCount => _wires.length;

  /// How many gates are held here.
  int get gateCount => _gateCount;

  // A signal is eight words: its value as two words, as a wire holds it, the
  // tick in which it last changed for the first time, its value before that,
  // its flags, and where its gates are in [_fan].
  static const int _invalidAt = 1;
  static const int _tickAt = 2;
  static const int _preBitsAt = 3;
  static const int _preInvalidAt = 4;
  static const int _flagsAt = 5;
  static const int _fanStartAt = 6;
  static const int _fanEndAt = 7;
  static const int _signalWords = 8;

  /// The signals, each [_signalWords] words, which a signal is identified by
  /// the position of.
  Int64List _signals = Int64List(0);

  /// How many words of [_signals] are used.
  int _signalsUsed = 0;

  /// The wire of each signal, or `null` for one which is the state of a gate.
  final List<_Wire?> _wires = [];

  /// In the flags of a signal while it is propagating a change, to detect
  /// reentrance.
  static const int _putting = 1;

  /// In the flags of a signal whose wire is watched for [_Wire.changed].
  static const int _watched = 2;

  /// In the flags of a signal which must be driven through its wire, because
  /// it is immutable or its values are constrained.
  static const int _needsWire = 4;

  /// In the flags of a signal whose wire has listeners to notify.
  static const int _emits = 8;

  // A gate is four words: its operation and a small operand, two inputs, its
  // output and a third signal, and a mask.
  static const int _gateWords = 4;
  static const int _low32 = 0xffffffff;

  /// The gates, each [_gateWords] words.
  Int64List _gates = Int64List(0);

  /// How many gates there are.
  int _gateCount = 0;

  /// For each gate, the listener it was described by, for what is rare.
  final List<SynchronousSubscription<LogicValueChanged>?> _slow = [];

  /// The gates to evaluate when a signal changes, for each signal in turn.
  Int32List _fan = Int32List(0);

  /// How much of [_fan] is used.
  int _fanUsed = 0;

  static const int _and = 1;
  static const int _or = 2;
  static const int _xor = 3;
  static const int _invert = 4;
  static const int _equals = 5;
  static const int _notEquals = 6;
  static const int _mux = 7;
  static const int _add = 8;
  static const int _subset = 9;
  static const int _concat = 10;
  static const int _copy = 11;
  static const int _sample = 12;
  static const int _trigger = 13;

  // these take or drive signals of more than 64 bits, as [WideSignals] does
  static const int _subsetOfWide = 14;
  static const int _wideSubset = 15;
  static const int _concatIntoWide = 16;
  static const int _wideConcat = 17;
  static const int _wideCopy = 18;
  static const int _wideMux = 19;
  static const int _wideSample = 20;

  /// For an input of a block which re-executes when its inputs change, whose
  /// output is the record of the block, and whose operand is whether a change
  /// of this input re-executes it.
  static const int _block = 21;

  /// In the flags of the record of a block, when it is waiting to execute.
  static const int _blockPending = 1;

  /// In the flags of the record of a block, when it is executing.
  static const int _blockExecuting = 2;

  /// For a listener to a signal which is not a gate, but is among its gates
  /// in the order they hear of a change, and is told of each change there.
  static const int _tell = 22;

  /// In the flags of a signal which has a [_tell] among its gates.
  static const int _tells = 256;

  /// Has [replacement] told of the changes of [wire] in the place of
  /// [listener], if that is told of them here, and returns whether it is.
  bool _retell(_Wire wire, SynchronousSubscription<LogicValueChanged> listener,
      SynchronousSubscription<LogicValueChanged> replacement) {
    final signal = wire._kernel;
    final end = _signals[signal + _fanEndAt];
    for (var at = _signals[signal + _fanStartAt]; at < end; at++) {
      final gate = _fan[at];
      if (identical(_slow[gate], listener) &&
          _gates[gate * _gateWords] & 0xff == _tell) {
        _slow[gate] = replacement;
        return true;
      }
    }
    return false;
  }

  /// In the flags of a signal of more than 64 bits, and of a sample of one,
  /// which [WideSignals] holds.
  static const int _isWide = 128;

  /// In the flags of the sample of an input of a block, when the input has
  /// changed while the clocks were stable, so that the sample is to be taken
  /// once the tick completes.
  static const int _samplePending = 16;

  /// The samples which are pending, of which there are [_pendingSampleCount].
  Int32List _pendingSamples = Int32List(64);
  int _pendingSampleCount = 0;

  /// Called when a sample is pending and none was, to have
  /// [takePendingSamples] called once the tick completes.
  static void Function(SimulationKernel kernel)? onSamplePending;

  /// Takes each sample which is pending.
  void takePendingSamples() {
    final pending = _pendingSamples;
    final count = _pendingSampleCount;
    _pendingSampleCount = 0;
    for (var i = 0; i < count; i++) {
      takeSampleIfPending(pending[i]);
    }
  }

  /// Has [sample] taken once the tick completes.
  void _pendSample(int sample) {
    final count = _pendingSampleCount;
    if (count == 0) {
      onSamplePending!(this);
    } else if (count == _pendingSamples.length) {
      _pendingSamples = Int32List(2 * count)
        ..setRange(0, count, _pendingSamples);
    }
    _pendingSamples[count] = sample;
    _pendingSampleCount = count + 1;
  }

  /// Takes [sample] if it is pending.
  void takeSampleIfPending(int sample) {
    final signals = _signals;
    final flags = signals[sample + _flagsAt];
    if (flags & _samplePending != 0) {
      signals[sample + _flagsAt] = flags & ~_samplePending;
      if (flags & _isWide != 0) {
        WideSignals._takeSample(this, sample);
        return;
      }

      // a sample keeps the signal it is of where a signal keeps a value
      final sampled = signals[sample + _preBitsAt];
      signals[sample] = signals[sampled];
      signals[sample + _invalidAt] = signals[sampled + _invalidAt];
    }
  }

  /// Makes [sample] the value given by [bits] and [invalidBits].
  void setSample(int sample, int bits, int invalidBits) {
    _signals[sample] = bits;
    _signals[sample + _invalidAt] = invalidBits;
  }

  /// An event for a listener which makes no use of it.
  static const LogicValueChanged _noEvent =
      LogicValueChanged(LogicValue.empty, LogicValue.empty);

  /// Listeners which may be [KernelGate]s to hold here.
  static final List<SynchronousSubscription<LogicValueChanged>> _pendingGates =
      [];

  /// Wires to hold, with what to call with the kernel which holds those it
  /// can, once it does.
  static final List<
          (List<SimulationWire>, void Function(SimulationKernel kernel))>
      _pendingLinks = [];

  /// Has [listener] considered for being held by a kernel by the next
  /// [absorb], if it is a [KernelGate].
  static void pend(SynchronousSubscription<LogicValueChanged> listener) {
    if (enabled && listener is KernelGate) {
      _pendingGates.add(listener);
    }
  }

  /// Forgets what has been pended, which is all from a design which was not
  /// built to the end if a design is only now starting to be built.
  static void forgetPending() {
    _pendingGates.clear();
    _pendingLinks.clear();
  }

  /// Has [wires] held by a kernel by the next [absorb], where they can be,
  /// after which [link] is called with that kernel.
  static void pendLink(
      List<SimulationWire> wires, void Function(SimulationKernel kernel) link) {
    if (enabled) {
      _pendingLinks.add((wires, link));
    }
  }

  /// Whether [wire] can be held here, which one that another kernel holds
  /// cannot.
  bool _canHold(_Wire wire) =>
      wire is! _WireNet &&
      wire._holdsBits &&
      (wire._heldBy == null || identical(wire._heldBy, this));

  /// The signal of [wire], which is held here from now on if it was not.
  int _hold(_Wire wire) {
    var signal = wire._kernel;
    if (signal >= 0) {
      return signal;
    }

    signal = _newSignal(wire);
    _signals[signal] = wire._bits;
    _signals[signal + _invalidAt] = wire._invalidBits;
    _signals[signal + _tickAt] = wire._changedTick;
    _signals[signal + _preBitsAt] = wire._preTickBits;
    _signals[signal + _preInvalidAt] = wire._preTickInvalidBits;
    wire
      .._heldBy = this
      .._kernel = signal;
    _flagsChanged(wire);
    return signal;
  }

  /// Makes room for a signal, of [wire] if given, and returns it.
  int _newSignal(_Wire? wire) {
    final signal = _allotWords(_signalWords);
    _wires.add(wire);
    return signal;
  }

  /// Makes room for [count] more words of signals, and returns where.
  int _allotWords(int count) {
    final at = _signalsUsed;
    if (at + count > _signals.length) {
      _signals = Int64List(max(1024, max(at + count, 2 * _signals.length)))
        ..setRange(0, at, _signals);
    }
    _signalsUsed = at + count;
    return at;
  }

  /// Makes a gate and returns it.
  int _newGate(int operation, int operand, int in0, int in1, int out, int third,
      int mask, SynchronousSubscription<LogicValueChanged>? slow) {
    final gate = _gateCount++;
    final at = gate * _gateWords;
    if (at + _gateWords > _gates.length) {
      _gates = Int64List(max(1024, 2 * _gates.length))..setRange(0, at, _gates);
    }
    _gates[at] = operation | (operand << 8);
    _gates[at + 1] = in0 | (in1 << 32);
    _gates[at + 2] = out | (third << 32);
    _gates[at + 3] = mask;
    _slow.add(slow);
    return gate;
  }

  /// Takes up the flags of [wire], which is held here, from the wire.
  void _flagsChanged(_Wire wire) {
    final at = wire._kernel + _flagsAt;
    final extras = wire._extras;
    _signals[at] = (_signals[at] & (_putting | _isWide | _tells)) |
        (wire._changedBeingWatched ? _watched : 0) |
        (extras != null &&
                (extras.immutableOwner != null ||
                    extras.valueConstraints != null)
            ? _needsWire
            : 0) |
        (wire.hasListeners ? _emits : 0);
  }

  /// Holds here what has been pended since this was last called.
  ///
  /// This is for when a design has been built, with [top] at the top of it,
  /// after which what drives its signals can no longer change.
  static void absorb([Module? top]) {
    if (enabled && top != null) {
      // find the connections by value into the design, and every signal of it
      // if they are all to be held
      final everySignal = <SimulationWire>[];
      final modules = [top];
      while (modules.isNotEmpty) {
        final module = modules.removeLast();
        for (final declared in [
          ...module.inputs.values,
          ...module.outputs.values,
          ...module.internalSignals,
        ]) {
          for (final signal in declared is LogicStructure
              ? declared.leafElements
              : [declared]) {
            final connection = Logic._valueConnections[signal];
            if (connection != null) {
              _pendingGates.add(connection);
            }
            if (holdsEverySignal) {
              if (signal.simulationWire case final wire?) {
                everySignal.add(wire);
              }
            }
          }
        }
        modules.addAll(module.subModules);
      }
      if (holdsEverySignal) {
        pendLink(everySignal, (_) {});
      }
    }

    if (_pendingGates.isEmpty && _pendingLinks.isEmpty) {
      return;
    }

    if (SettleQueue.isHeld) {
      // the arrays must not be replaced under a change which is propagating
      scheduleMicrotask(absorb);
      return;
    }

    // a design which shares a signal with one already held is held with it,
    // since each keeps the other alive through that signal anyway, and
    // otherwise has a kernel of its own, which lasts only as long as it does
    SimulationKernel? kernel;
    for (final listener in _pendingGates) {
      final input = listener.emitter;
      if (input is _Wire && input._heldBy != null) {
        kernel = input._heldBy;
        break;
      }
    }
    if (kernel == null) {
      findHeld:
      for (final (wires, _) in _pendingLinks) {
        for (final wire in wires) {
          if (wire._wire._heldBy != null) {
            kernel = wire._wire._heldBy;
            break findHeld;
          }
        }
      }
    }
    (kernel ?? SimulationKernel._())._absorbPending();
  }

  /// Holds here what has been pended.
  void _absorbPending() {
    final gates = KernelGates._(this);
    final gateOf =
        HashMap<SynchronousSubscription<LogicValueChanged>, int>.identity();
    final listenedTo = <_Wire>[];
    final isListenedTo = HashSet<_Wire>.identity();
    for (final listener in _pendingGates) {
      final input = listener.emitter;
      if (input is! _Wire ||
          !(_canHold(input) || WideSignals._canHold(this, input)) ||
          input.isEmitting) {
        continue;
      }

      gates
        .._listener = listener
        .._input = input
        .._gate = -1;
      (listener as KernelGate).describeTo(gates);
      if (gates._gate >= 0) {
        _holdEither(input);
        gateOf[listener] = gates._gate;
        if (isListenedTo.add(input)) {
          listenedTo.add(input);
        }
      }
    }
    _pendingGates.clear();

    for (final (wires, _) in _pendingLinks) {
      for (final wire in wires) {
        if (_canHold(wire._wire) || WideSignals._canHold(this, wire._wire)) {
          _holdEither(wire._wire);
        }
      }
    }

    // gates take the place of their listeners, in the same order, and a
    // listener before one of them which is not a gate is told of each change
    // in its place among them, so that everything hears of a change in the
    // order it would have
    listenedTo.sort((a, b) => a._kernel.compareTo(b._kernel));
    for (final wire in listenedTo) {
      final signal = wire._kernel;
      final oldStart = _signals[signal + _fanStartAt];
      final oldEnd = _signals[signal + _fanEndAt];

      // one which was told of changes may be a gate now, in the same place
      for (var at = oldStart; at < oldEnd; at++) {
        final told = _slow[_fan[at]];
        if (told != null && _gates[_fan[at] * _gateWords] & 0xff == _tell) {
          _fan[at] = gateOf[told] ?? _fan[at];
        }
      }

      final listeners = wire.listeners;
      var count = 0;
      for (var i = 0; i < listeners.length; i++) {
        if (gateOf.containsKey(listeners[i])) {
          count = i + 1;
        }
      }
      final taken = wire.takeFirst(count, isForgotten: gateOf.containsKey);
      if (taken.isEmpty) {
        continue;
      }

      final start = _fanUsed;
      final end = start + (oldEnd - oldStart) + taken.length;
      if (end > _fan.length) {
        _fan = Int32List(max(1024, max(end, 2 * _fan.length)))
          ..setRange(0, start, _fan);
      }
      _fan.setRange(start, start + (oldEnd - oldStart), _fan, oldStart);
      var at = start + (oldEnd - oldStart);
      for (final listener in taken) {
        var gate = gateOf[listener];
        if (gate == null) {
          gate = _newGate(_tell, 0, signal, 0, 0, 0, 0, listener);
          _signals[signal + _flagsAt] |= _tells;
        }
        _fan[at++] = gate;
      }
      _fanUsed = end;
      _signals[signal + _fanStartAt] = start;
      _signals[signal + _fanEndAt] = end;
    }

    final links = _pendingLinks.toList();
    _pendingLinks.clear();
    for (final (_, link) in links) {
      link(this);
    }
  }

  /// The signal of [wire], which is of at most 64 bits, or a negative number
  /// if it is not held here.
  int signalOf(SimulationWire wire) =>
      wire._wire._holdsBits && identical(wire._wire._heldBy, this)
          ? wire._wire._kernel
          : -1;

  /// The signal of [wire], which can be held here or by [WideSignals], and is
  /// from now on if it was not.
  int _holdEither(_Wire wire) =>
      wire._holdsBits ? _hold(wire) : WideSignals._hold(this, wire);

  /// A bit set for each bit of the value of [signal] which is `1` or `z`.
  @pragma('vm:prefer-inline')
  int bitsOf(int signal) => _signals[signal];

  /// A bit set for each bit of the value of [signal] which is `x` or `z`.
  @pragma('vm:prefer-inline')
  int invalidBitsOf(int signal) => _signals[signal + _invalidAt];

  /// Updates the value of [signal] to the one given by [bits] and
  /// [invalidBits], as [SimulationWire.driveBits] would for its wire.
  @pragma('vm:prefer-inline')
  void drive(int signal, int bits, int invalidBits) {
    final signals = _signals;
    final flags = signals[signal + _flagsAt];
    if (flags & (_needsWire | _putting) != 0) {
      _driveWithCare(signal, bits, invalidBits, flags);
    } else if (signals[signal] != bits ||
        signals[signal + _invalidAt] != invalidBits) {
      _change(signal, bits, invalidBits);
    }
  }

  /// Updates the value of [signal], which is unusual in a way given by
  /// [flags], as [drive] would.
  void _driveWithCare(int signal, int bits, int invalidBits, int flags) {
    final wire = _wires[signal ~/ _signalWords]!;
    if (flags & _needsWire != 0) {
      // the wire rejects the value, or constrains it, in the usual way
      wire._drive(LogicValue.ofSmallBits(bits, invalidBits, wire.width));
      return;
    }

    // this is the result of a cycle, so contention!
    final mask = LogicValue.smallMask(wire.width);
    if (_signals[signal] != 0 || _signals[signal + _invalidAt] != mask) {
      _change(signal, 0, mask);
    }
  }

  /// Updates the value of [signal] to the one given by [bits] and
  /// [invalidBits], for a wire which has checked that it may.
  void _update(int signal, int bits, int invalidBits) {
    if (_signals[signal] != bits ||
        _signals[signal + _invalidAt] != invalidBits) {
      _change(signal, bits, invalidBits);
    }
  }

  /// Changes the value of [signal] to the one given by [bits] and
  /// [invalidBits], which differs from what it was, and has what depends on it
  /// follow.
  void _change(int signal, int bits, int invalidBits) {
    final signals = _signals;
    final previousBits = signals[signal];
    final previousInvalidBits = signals[signal + _invalidAt];
    signals[signal] = bits;
    signals[signal + _invalidAt] = invalidBits;

    final flags = signals[signal + _flagsAt];
    final tick = _WireLifecycle._tick;
    if (signals[signal + _tickAt] != tick) {
      // the first change since the tick started, so this was its value then
      signals[signal + _tickAt] = tick;
      signals[signal + _preBitsAt] = previousBits;
      signals[signal + _preInvalidAt] = previousInvalidBits;
      if (flags & _watched != 0) {
        _WireLifecycle.noteWatchedChange(_wires[signal ~/ _signalWords]!);
      }
    }

    final fanEnd = signals[signal + _fanEndAt];
    final fanStart = signals[signal + _fanStartAt];
    if (fanStart == fanEnd && flags & _emits == 0) {
      // nothing can be scheduled by a change that nothing hears
      return;
    }

    if (SettleQueue.isHeld) {
      // whatever is holding the queue lets it settle, or abandons it
      _propagate(signal, flags, fanStart, fanEnd, bits, invalidBits,
          previousBits, previousInvalidBits);
      return;
    }

    // nothing is part evaluated when nothing holds the queue, though a failure
    // may have left some of the stack in use
    _stackUsed = 0;
    SettleQueue.hold();
    var completed = false;
    try {
      _propagate(signal, flags, fanStart, fanEnd, bits, invalidBits,
          previousBits, previousInvalidBits);
      completed = true;
    } finally {
      completed ? SettleQueue.release() : SettleQueue.abandon();
    }
  }

  /// Has what depends on [signal] follow its change to the value given by
  /// [bits] and [invalidBits] from the one given by [previousBits] and
  /// [previousInvalidBits], where its [flags] were, and its gates are from
  /// [fanStart] up to [fanEnd].
  ///
  /// The gates of a signal which one of those changes are evaluated, and its
  /// listeners notified, before the next of those gates, as they would be if
  /// each gate were a listener which drove its output. That is done in a loop
  /// here, with the signals whose gates are part evaluated kept in [_stack],
  /// rather than by a call for each, since a design is many gates deep and
  /// returning from calls that deep is slow.
  void _propagate(int signal, int flags, int fanStart, int fanEnd, int bits,
      int invalidBits, int previousBits, int previousInvalidBits) {
    final signals = _signals;
    final gates = _gates;
    final fan = _fan;
    final base = _stackUsed;
    var stack = _stack;
    var used = base;

    // the signal whose gates are being evaluated, and its change
    var changed = signal;
    var changedTo = bits;
    var changedToInvalid = invalidBits;
    var changedFrom = previousBits;
    var changedFromInvalid = previousInvalidBits;
    var changedBits =
        (bits ^ previousBits) | (invalidBits ^ previousInvalidBits);
    var at = fanStart;
    var end = fanEnd;
    signals[changed + _flagsAt] = flags | _putting;

    while (true) {
      if (at == end) {
        // a listener may have been added while the gates were evaluated
        if (signals[changed + _flagsAt] & _emits != 0) {
          _stackUsed = used;
          final wire = _wires[changed ~/ _signalWords]!;
          wire.emit(SmallValueChanged._(wire.width, changedTo, changedToInvalid,
              changedFrom, changedFromInvalid));
          stack = _stack;
        }
        signals[changed + _flagsAt] &= ~_putting;

        if (used == base) {
          break;
        }

        // back to the signal one of whose gates changed that one
        used -= _frameWords;
        final where = stack[used];
        changed = where & _low32;
        at = where >>> 32;
        end = stack[used + 1];
        changedTo = stack[used + 2];
        changedToInvalid = stack[used + 3];
        changedFrom = stack[used + 4];
        changedFromInvalid = stack[used + 5];
        changedBits =
            (changedTo ^ changedFrom) | (changedToInvalid ^ changedFromInvalid);
        continue;
      }

      final gate = fan[at++];
      final gateAt = gate * _gateWords;
      final operation = gates[gateAt];
      final inputs = gates[gateAt + 1];
      final in0 = inputs & _low32;
      final in1 = inputs >>> 32;
      final others = gates[gateAt + 2];
      final out = others & _low32;

      // each of these does what the listener it was described by would
      int newBits;
      int newInvalidBits;
      switch (operation & 0xff) {
        case _and:
          final a = signals[in0];
          final aInvalid = signals[in0 + _invalidAt];
          final b = signals[in1];
          final bInvalid = signals[in1 + _invalidAt];
          final eitherInvalid = aInvalid | bInvalid;
          final eitherZero = (~a & ~aInvalid) | (~b & ~bInvalid);
          final mask = gates[gateAt + 3];
          newBits = ~eitherInvalid & ~eitherZero & mask;
          newInvalidBits = eitherInvalid & ~eitherZero & mask;
        case _or:
          final aInvalid = signals[in0 + _invalidAt];
          final bInvalid = signals[in1 + _invalidAt];
          final eitherInvalid = aInvalid | bInvalid;
          final eitherOne =
              (signals[in0] & ~aInvalid) | (signals[in1] & ~bInvalid);
          final mask = gates[gateAt + 3];
          newBits = eitherOne & mask;
          newInvalidBits = eitherInvalid & ~eitherOne & mask;
        case _xor:
          final eitherInvalid =
              signals[in0 + _invalidAt] | signals[in1 + _invalidAt];
          final mask = gates[gateAt + 3];
          newBits = (signals[in0] ^ signals[in1]) & ~eitherInvalid & mask;
          newInvalidBits = eitherInvalid & mask;
        case _invert:
          newInvalidBits = signals[in0 + _invalidAt];
          newBits = ~signals[in0] & ~newInvalidBits & gates[gateAt + 3];
        case _equals:
        case _notEquals:
          if ((signals[in0 + _invalidAt] | signals[in1 + _invalidAt]) != 0) {
            // some bits which are known may still decide it
            _stackUsed = used;
            _slow[gate]!.notify(_noEvent);
            stack = _stack;
            continue;
          }
          final equal = signals[in0] == signals[in1];
          newBits = equal == (operation & 0xff == _equals) ? 1 : 0;
          newInvalidBits = 0;
        case _mux:
          if (signals[in0 + _invalidAt] != 0) {
            _stackUsed = used;
            _slow[gate]!.notify(_noEvent);
            stack = _stack;
            continue;
          }
          final selected = signals[in0] == 0 ? in1 : others >>> 32;
          newBits = signals[selected];
          newInvalidBits = signals[selected + _invalidAt];
        case _subset:
          final low = operation >>> 8;
          final mask = gates[gateAt + 3];
          if ((changedBits >>> low) & mask == 0) {
            // the subset is up to date unless one of its bits changed
            continue;
          }
          newBits = (signals[in0] >>> low) & mask;
          newInvalidBits = (signals[in0 + _invalidAt] >>> low) & mask;
        case _concat:
          // only this input's bits of the output change
          final offset = operation >>> 8;
          final mask = gates[gateAt + 3];
          final state = others >>> 32;
          newBits = (signals[state] & ~mask) | ((changedTo << offset) & mask);
          newInvalidBits = (signals[state + _invalidAt] & ~mask) |
              ((changedToInvalid << offset) & mask);
          signals[state] = newBits;
          signals[state + _invalidAt] = newInvalidBits;
        case _copy:
          newBits = signals[in0];
          newInvalidBits = signals[in0 + _invalidAt];
        case _sample:
          if (Simulator.phase == SimulatorPhase.clkStable) {
            // probably another flop driving it, so the sample is taken later
            final sampleFlags = signals[out + _flagsAt];
            if (sampleFlags & _samplePending == 0) {
              signals[out + _flagsAt] = sampleFlags | _samplePending;
              _pendSample(out);
            }
          } else {
            _stackUsed = used;
            _slow[gate]!.notify(_noEvent);
            stack = _stack;
          }
          continue;
        case _block:
          // nothing to tell a block which is already waiting to execute, or
          // one which does not execute for this input
          final blockFlags = signals[out + _flagsAt];
          if (blockFlags & _blockExecuting != 0 ||
              (blockFlags == 0 && operation >>> 8 != 0)) {
            _stackUsed = used;
            _slow[gate]!.notify(_noEvent);
            stack = _stack;
          }
          continue;
        case _tell:
          final told = _slow[gate]!;
          if (told.isActive) {
            _stackUsed = used;
            told.notify(SmallValueChanged._(
                _wires[changed ~/ _signalWords]!.width,
                changedTo,
                changedToInvalid,
                changedFrom,
                changedFromInvalid));
            stack = _stack;
          }
          continue;
        default:
          _stackUsed = used;
          _evaluateOther(gate, changedTo, changedToInvalid);
          stack = _stack;
          continue;
      }

      // drive the output, as [drive] does
      final outFlags = signals[out + _flagsAt];
      if (outFlags & (_needsWire | _putting) != 0) {
        _stackUsed = used;
        _driveWithCare(out, newBits, newInvalidBits, outFlags);
        stack = _stack;
        continue;
      }

      final outBits = signals[out];
      final outInvalidBits = signals[out + _invalidAt];
      if (outBits == newBits && outInvalidBits == newInvalidBits) {
        continue;
      }

      // change it, as [_change] does
      signals[out] = newBits;
      signals[out + _invalidAt] = newInvalidBits;
      final tick = _WireLifecycle._tick;
      if (signals[out + _tickAt] != tick) {
        signals[out + _tickAt] = tick;
        signals[out + _preBitsAt] = outBits;
        signals[out + _preInvalidAt] = outInvalidBits;
        if (outFlags & _watched != 0) {
          _WireLifecycle.noteWatchedChange(_wires[out ~/ _signalWords]!);
        }
      }

      final outFanStart = signals[out + _fanStartAt];
      final outFanEnd = signals[out + _fanEndAt];
      if (outFanStart == outFanEnd && outFlags & _emits == 0) {
        continue;
      }

      // what depends on the output follows before the rest of these gates
      if (used + _frameWords > stack.length) {
        stack = _stack = Int64List(2 * stack.length)..setRange(0, used, stack);
      }
      stack[used] = changed | (at << 32);
      stack[used + 1] = end;
      stack[used + 2] = changedTo;
      stack[used + 3] = changedToInvalid;
      stack[used + 4] = changedFrom;
      stack[used + 5] = changedFromInvalid;
      used += _frameWords;

      changed = out;
      changedTo = newBits;
      changedToInvalid = newInvalidBits;
      changedFrom = outBits;
      changedFromInvalid = outInvalidBits;
      changedBits = (newBits ^ outBits) | (newInvalidBits ^ outInvalidBits);
      at = outFanStart;
      end = outFanEnd;
      signals[out + _flagsAt] = outFlags | _putting;
    }

    _stackUsed = base;
  }

  /// For each signal whose gates are part evaluated by [_propagate], innermost
  /// last, [_frameWords] words: the signal with which of its gates is next,
  /// where its gates end, and the value it changed to and the one it changed
  /// from, each as two words.
  static Int64List _stack = Int64List(64 * _frameWords);
  static const int _frameWords = 6;

  /// How much of [_stack] is used, other than by a [_propagate] which is
  /// evaluating gates, which keeps count itself until it calls out.
  static int _stackUsed = 0;

  /// Evaluates [gate], which is not one that just drives an output, after its
  /// input has changed to the value given by [bits] and [invalidBits].
  void _evaluateOther(int gate, int bits, int invalidBits) {
    final gates = _gates;
    final signals = _signals;
    final at = gate * _gateWords;
    final operation = gates[at];
    final inputs = gates[at + 1];
    final in0 = inputs & _low32;
    final in1 = inputs >>> 32;
    final others = gates[at + 2];
    final out = others & _low32;

    switch (operation & 0xff) {
      case _add:
        final carry = others >>> 32;
        if ((signals[in0 + _invalidAt] | signals[in1 + _invalidAt]) != 0) {
          // any unknown bit makes the whole sum unknown
          drive(out, 0, gates[at + 3]);
          drive(carry, 0, 1);
        } else {
          final fullSum = signals[in0] + signals[in1];
          drive(out, fullSum & gates[at + 3], 0);
          drive(carry, (fullSum >>> (operation >>> 8)) & 1, 0);
        }
      case _trigger:
        // the record of a trigger keeps what it was, to tell an edge by
        final previousBits = signals[out];
        final previousInvalidBits = signals[out + _invalidAt];
        signals[out] = bits;
        signals[out + _invalidAt] = invalidBits;

        final phase = Simulator.phase;
        if (phase != SimulatorPhase.clkStable &&
            (invalidBits | previousInvalidBits) == 0) {
          final flags = signals[out + _flagsAt];
          final started = Simulator.clkStablePhasesStarted;
          final keptDuring = signals[out + _keptDuringAt];
          final keepsPreTick = flags & _keepsPreTick != 0 &&
              (keptDuring == _untilExecuted || keptDuring == started);
          final edgeFrom = operation >>> 8;
          if (previousBits == edgeFrom && bits == edgeFrom ^ 1) {
            // the edge, so the block executes once the clocks are stable
            if (!keepsPreTick) {
              signals[out + _preBitsAt] = previousBits;
              signals[out + _preInvalidAt] = 0;
            }
            signals[out + _keptDuringAt] = _untilExecuted;
            if (phase != SimulatorPhase.outOfTick) {
              signals[out + _triggeredAt] = started + 1;
              if (!isEndOfTickAwaited) {
                onTriggerChangedInTick!();
              }
            }
            if (flags & _executePending == 0) {
              signals[out + _flagsAt] = flags | _keepsPreTick | _executePending;
              onTriggered!(this, gate);
            } else {
              signals[out + _flagsAt] = flags | _keepsPreTick;
            }
            return;
          } else if (flags & _executePending == 0 && !keepsPreTick) {
            // executing would do nothing, so only remember where the trigger
            // started, in case it changes again before the clocks are stable
            signals[out + _preBitsAt] = previousBits;
            signals[out + _preInvalidAt] = 0;
            signals[out + _keptDuringAt] = started;
            signals[out + _flagsAt] = flags | _keepsPreTick;
            if (phase != SimulatorPhase.outOfTick && !isEndOfTickAwaited) {
              onTriggerChangedInTick!();
            }
            return;
          }
        }
        _slow[gate]!.notify(SmallValueChanged._(
            1, bits, invalidBits, previousBits, previousInvalidBits));
      default:
        WideSignals._evaluateForNarrow(
            this, gate, operation, bits, invalidBits);
    }
  }

  // The record of a trigger of a block, which is the only trigger of it, is
  // the eight words of a signal: what the trigger was when it last changed as
  // two words, when its value before it first changed since the block last
  // executed applies until, that value as two words, its flags, and the ticks
  // in which the trigger and another input of the block last changed.
  static const int _keptDuringAt = _tickAt;
  static const int _triggeredAt = _fanStartAt;
  static const int _nonTriggeredAt = _fanEndAt;

  /// In the flags of a trigger, when its block is to execute.
  static const int _executePending = 32;

  /// In the flags of a trigger, when it has a value from before it first
  /// changed since its block last executed, which applies as long as
  /// [_keptDuringAt] says.
  static const int _keepsPreTick = 64;

  /// For a value of a trigger which applies until its block executes, rather
  /// than during a clocks stable phase.
  static const int _untilExecuted = -1;

  /// What the block of each trigger does on its edge, if that is all that
  /// executing it does when nothing is unusual.
  final List<KernelEdgeAction?> _edgeActions = [];

  /// Called with the gate of a trigger when its block is to execute once the
  /// clocks are stable, which is by [executeTriggered] being called with it.
  static void Function(SimulationKernel kernel, int gate)? onTriggered;

  /// Called when a trigger changes within a tick, unless
  /// [isEndOfTickAwaited], to have what is noted of the tick forgotten when it
  /// completes.
  ///
  /// A change of an input made by a listener for the tick having completed,
  /// such as by a test waiting for an edge of a clock, is noted only once that
  /// listener is called, which would be too late to wait for the tick to
  /// complete, and the change would be taken to have occurred within the next
  /// tick.
  static void Function()? onTriggerChangedInTick;

  /// Whether something already waits for the current tick to complete, to
  /// forget what is noted of it.
  static bool isEndOfTickAwaited = false;

  /// The number of the current tick, for telling what has happened within it.
  static int get _tickNow =>
      Simulator.clkStablePhasesStarted +
      (Simulator.phase == SimulatorPhase.clkStable ? 0 : 1);

  /// The value of the trigger of [record] before it first changed since its
  /// block last executed, as its bit and twice its invalid bit, or a negative
  /// number if there is none.
  int preTickOfTrigger(int record) {
    final signals = _signals;
    if (signals[record + _flagsAt] & _keepsPreTick == 0) {
      return -1;
    }
    final keptDuring = signals[record + _keptDuringAt];
    return keptDuring == _untilExecuted ||
            keptDuring == Simulator.clkStablePhasesStarted
        ? signals[record + _preBitsAt] | (signals[record + _preInvalidAt] << 1)
        : -1;
  }

  /// Keeps the value given by [bits] and [invalidBits] as the one the trigger
  /// of [record] had before it first changed, either [untilExecuted], unless
  /// there is one already, or until the clocks are next stable.
  void keepPreTickOfTrigger(int record, int bits, int invalidBits,
      {required bool untilExecuted}) {
    final signals = _signals;
    if (!untilExecuted || preTickOfTrigger(record) < 0) {
      signals[record + _preBitsAt] = bits;
      signals[record + _preInvalidAt] = invalidBits;
    }
    signals[record + _keptDuringAt] =
        untilExecuted ? _untilExecuted : Simulator.clkStablePhasesStarted;
    signals[record + _flagsAt] |= _keepsPreTick;
  }

  /// Forgets the value the trigger of [record] had before it first changed,
  /// since its block has executed.
  void clearPreTickOfTrigger(int record) {
    _signals[record + _flagsAt] &= ~_keepsPreTick;
    _signals[record + _keptDuringAt] = _untilExecuted;
  }

  /// Whether the block of the trigger of [record] is to execute.
  bool isExecutePending(int record) =>
      _signals[record + _flagsAt] & _executePending != 0;

  /// Sets whether the block of the trigger of [record] [isPending] execution.
  void setExecutePending(int record, {required bool isPending}) {
    if (isPending) {
      _signals[record + _flagsAt] |= _executePending;
    } else {
      _signals[record + _flagsAt] &= ~_executePending;
    }
  }

  /// Notes that the trigger of [record] has changed within the current tick.
  void noteTriggered(int record) => _signals[record + _triggeredAt] = _tickNow;

  /// Notes that an input of the block of the trigger of [record], other than
  /// the trigger, has changed within the current tick.
  void noteNonTriggered(int record) =>
      _signals[record + _nonTriggeredAt] = _tickNow;

  /// Whether the trigger of [record] has changed within the current tick.
  bool hasTriggeredThisTick(int record) =>
      _signals[record + _triggeredAt] == _tickNow;

  /// Executes the block of the trigger which is [gate], now that the clocks
  /// are stable.
  void executeTriggered(int gate) {
    final at = gate * _gateWords;
    final clock = _gates[at + 1] & _low32;
    final others = _gates[at + 2];
    final record = others & _low32;
    final signals = _signals;

    final bits = signals[clock];
    final invalidBits = signals[clock + _invalidAt];
    final preTick = preTickOfTrigger(record);
    final action = _edgeActions[others >>> 32];
    final tick = Simulator.clkStablePhasesStarted;
    if (action == null ||
        invalidBits != 0 ||
        preTick > 1 ||
        (signals[record + _triggeredAt] == tick &&
            signals[record + _nonTriggeredAt] == tick)) {
      // no action alone does it, an invalid trigger, or a trigger which
      // changed in the same tick as another input
      (_slow[gate]! as KernelTrigger).executeWithCare();
      return;
    }

    var completed = false;
    try {
      // without a value from before, the trigger has not changed
      if (preTick == _gates[at] >>> 8 && bits != preTick) {
        action.runOnEdge();
      }
      completed = true;
    } finally {
      final flagsAt = record + _flagsAt;
      if (completed) {
        _signals[flagsAt] &= ~(_executePending | _keepsPreTick);
        _signals[record + _keptDuringAt] = _untilExecuted;
      } else {
        _signals[flagsAt] &= ~_executePending;
      }
    }
  }

  /// Has the block of the trigger which is [gate] no longer to execute, since
  /// the simulator was reset before the clocks were stable.
  void abandonTriggered(int gate) =>
      setExecutePending(_gates[gate * _gateWords + 2] & _low32,
          isPending: false);

  /// Whether the block of [record] is waiting to execute.
  bool isBlockPending(int record) =>
      _signals[record + _flagsAt] & _blockPending != 0;

  /// Whether the block of [record] is executing.
  bool isBlockExecuting(int record) =>
      _signals[record + _flagsAt] & _blockExecuting != 0;

  /// Sets whether the block of [record] [isPending] execution.
  void setBlockPending(int record, {required bool isPending}) {
    if (isPending) {
      _signals[record + _flagsAt] |= _blockPending;
    } else {
      _signals[record + _flagsAt] &= ~_blockPending;
    }
  }

  /// Sets whether the block of [record] [isExecuting].
  void setBlockExecuting(int record, {required bool isExecuting}) {
    if (isExecuting) {
      _signals[record + _flagsAt] |= _blockExecuting;
    } else {
      _signals[record + _flagsAt] &= ~_blockExecuting;
    }
  }
}

/// Drives a signal with the value of another whenever that changes, for a
/// connection which does not merge their wires.
final class _ValueConnection extends SynchronousSubscription<LogicValueChanged>
    implements KernelGate {
  /// The signal whose value is taken.
  final Logic _source;

  /// The signal which is driven.
  final Logic _receiver;

  _ValueConnection(this._source, this._receiver) : super.direct();

  @override
  void notify(LogicValueChanged args) => _receiver.put(_source.value);

  @override
  void describeTo(KernelGates gates) {
    // only once what drives the receiver can no longer change
    final module = _receiver._parentModule;
    if (module != null &&
        module.isDesignLocked &&
        _source is! LogicStructure &&
        _receiver is! LogicStructure) {
      gates.copy(
          SimulationWire._(_source._wire), SimulationWire._(_receiver._wire));
    }
  }
}

/// What [KernelGate]s describe themselves to, for [SimulationKernel] to do
/// what they do.
///
/// A gate is only held by the kernel if each of its signals holds its value as
/// bits, of the widths that computing on those bits needs.
@internal
final class KernelGates {
  KernelGates._(this.kernel);

  /// The kernel which holds what is described.
  final SimulationKernel kernel;

  /// The listener which is describing itself.
  SynchronousSubscription<LogicValueChanged>? _listener;

  /// The wire which [_listener] listens to.
  late _Wire _input;

  /// The gate which [_listener] has been described as, if it has.
  int _gate = -1;

  /// The gate which drives each wire, so that the listeners to each input of a
  /// gate share it.
  final Map<_Wire, int> _gateDriving = HashMap<_Wire, int>.identity();

  bool _allHeld(List<SimulationWire> wires) =>
      wires.every((wire) => kernel._canHold(wire._wire));

  int _signal(SimulationWire wire) => kernel._hold(wire._wire);

  void _bitwise(int operation, SimulationWire in0, SimulationWire in1,
      SimulationWire out) {
    if (_allHeld([in0, in1, out]) &&
        in0.width == out.width &&
        in1.width == out.width) {
      _gate = _gateDriving[out._wire] ??= kernel._newGate(
          operation,
          0,
          _signal(in0),
          _signal(in1),
          _signal(out),
          0,
          LogicValue.smallMask(out.width),
          null);
    }
  }

  /// Drives [out] with the bit-wise AND of [in0] and [in1].
  void and(SimulationWire in0, SimulationWire in1, SimulationWire out) =>
      _bitwise(SimulationKernel._and, in0, in1, out);

  /// Drives [out] with the bit-wise OR of [in0] and [in1].
  void or(SimulationWire in0, SimulationWire in1, SimulationWire out) =>
      _bitwise(SimulationKernel._or, in0, in1, out);

  /// Drives [out] with the bit-wise XOR of [in0] and [in1].
  void xor(SimulationWire in0, SimulationWire in1, SimulationWire out) =>
      _bitwise(SimulationKernel._xor, in0, in1, out);

  /// Drives [out] with the inverse of [in_].
  void invert(SimulationWire in_, SimulationWire out) {
    if (_allHeld([in_, out]) && in_.width == out.width) {
      _gate = _gateDriving[out._wire] ??= kernel._newGate(
          SimulationKernel._invert,
          0,
          _signal(in_),
          0,
          _signal(out),
          0,
          LogicValue.smallMask(out.width),
          null);
    }
  }

  /// Drives [out] with whether [in0] and [in1] are [equal], if both are
  /// valid, and otherwise notifies the listener which is describing itself.
  void equality(SimulationWire in0, SimulationWire in1, SimulationWire out,
      {required bool equal}) {
    if (_allHeld([in0, in1, out]) && in0.width == in1.width) {
      _gate = _gateDriving[out._wire] ??= kernel._newGate(
          equal ? SimulationKernel._equals : SimulationKernel._notEquals,
          0,
          _signal(in0),
          _signal(in1),
          _signal(out),
          0,
          0,
          _listener);
    }
  }

  /// Drives [out] with [d0] or [d1] as [control] is 0 or 1, and otherwise
  /// notifies the listener which is describing itself.
  void mux(SimulationWire control, SimulationWire d0, SimulationWire d1,
      SimulationWire out) {
    if (control.width != 1 ||
        !kernel._canHold(control._wire) ||
        d0.width != out.width ||
        d1.width != out.width) {
      return;
    }

    if (_allHeld([d0, d1, out])) {
      _gate = _gateDriving[out._wire] ??= kernel._newGate(
          SimulationKernel._mux,
          0,
          _signal(control),
          _signal(d0),
          _signal(out),
          _signal(d1),
          0,
          _listener);
    } else if (_allHeldWide([d0, d1, out])) {
      _gate = _gateDriving[out._wire] ??= kernel._newGate(
          SimulationKernel._wideMux,
          0,
          _signal(control),
          WideSignals._hold(kernel, d0._wire),
          WideSignals._hold(kernel, out._wire),
          WideSignals._hold(kernel, d1._wire),
          0,
          _listener);
    }
  }

  /// Drives [sum] and [carry] with the sum of [in0] and [in1], which are
  /// [width] bits.
  void add(SimulationWire in0, SimulationWire in1, SimulationWire sum,
      SimulationWire carry, int width) {
    if (_allHeld([in0, in1, sum, carry]) &&
        width < INT_BITS &&
        in0.width == width &&
        in1.width == width &&
        sum.width == width &&
        carry.width == 1) {
      _gate = _gateDriving[sum._wire] ??= kernel._newGate(
          SimulationKernel._add,
          width,
          _signal(in0),
          _signal(in1),
          _signal(sum),
          _signal(carry),
          LogicValue.smallMask(width),
          null);
    }
  }

  /// Drives [receiver] with the value of [source].
  void copy(SimulationWire source, SimulationWire receiver) {
    if (source.width != receiver.width) {
      return;
    }

    if (_allHeld([source, receiver])) {
      _gate = _gateDriving[receiver._wire] ??= kernel._newGate(
          SimulationKernel._copy,
          0,
          _signal(source),
          0,
          _signal(receiver),
          0,
          0,
          null);
    } else if (_allHeldWide([source, receiver])) {
      _gate = _gateDriving[receiver._wire] ??= kernel._newGate(
          SimulationKernel._wideCopy,
          0,
          WideSignals._hold(kernel, source._wire),
          0,
          WideSignals._hold(kernel, receiver._wire),
          0,
          0,
          null);
    }
  }

  bool _allHeldWide(List<SimulationWire> wires) =>
      wires.every((wire) => WideSignals._canHold(kernel, wire._wire));

  /// Keeps a sample of the signal listened to, which is the value given by
  /// [bits] and [invalidBits] to start with, and returns where it is kept.
  ///
  /// When the signal changes while the clocks are stable, the sample is taken
  /// once the tick completes. Otherwise, the listener which is describing
  /// itself is notified.
  int sample({required int bits, required int invalidBits}) {
    final sampled = kernel._hold(_input);
    final sample = kernel._newSignal(null);
    kernel._signals[sample] = bits;
    kernel._signals[sample + SimulationKernel._invalidAt] = invalidBits;
    kernel._signals[sample + SimulationKernel._preBitsAt] = sampled;
    _gate = kernel._newGate(
        SimulationKernel._sample, 0, sampled, 0, sample, 0, 0, _listener);
    return sample;
  }

  /// Tells the listener which is describing itself of a change of the signal
  /// listened to, which is an input of a block, only when the block is
  /// executing or, if the input [reexecutes] it, is not yet waiting to, which
  /// is all a change of an input does to a block.
  ///
  /// Returns the record of the block, which is [record] if that is not
  /// negative. The block keeps whether it is waiting or executing there, with
  /// [SimulationKernel.setBlockPending] and
  /// [SimulationKernel.setBlockExecuting].
  int block(int record, {required bool reexecutes}) {
    final held = record >= 0 ? record : kernel._newSignal(null);
    _gate = kernel._newGate(SimulationKernel._block, reexecutes ? 1 : 0,
        kernel._holdEither(_input), 0, held, 0, 0, _listener);
    return held;
  }

  /// Decides whether a block executes from the changes of the signal listened
  /// to, which is its only trigger, on a positive edge if [isPosedge] and on a
  /// negative edge otherwise, and returns the record kept for the trigger.
  ///
  /// The value the trigger had before it first changed since the block last
  /// executed is the one given by [preTickBits] and [preTickInvalidBits], kept
  /// as long as [preTickKeptDuring] says, if that is given.
  ///
  /// The block executes by its [action] being run, or by the listener which is
  /// describing itself, a [KernelTrigger], when the action is not all that it
  /// does. That listener is notified of each change which does not simply
  /// decide whether the block executes.
  int trigger(
      {required bool isPosedge,
      required KernelEdgeAction? action,
      int preTickBits = 0,
      int preTickInvalidBits = 0,
      int? preTickKeptDuring}) {
    final clock = kernel._hold(_input);
    final record = kernel._newSignal(null);
    final signals = kernel._signals;
    signals[record] = signals[clock];
    signals[record + SimulationKernel._invalidAt] =
        signals[clock + SimulationKernel._invalidAt];
    signals[record + SimulationKernel._keptDuringAt] =
        preTickKeptDuring ?? SimulationKernel._untilExecuted;
    signals[record + SimulationKernel._preBitsAt] = preTickBits;
    signals[record + SimulationKernel._preInvalidAt] = preTickInvalidBits;
    signals[record + SimulationKernel._flagsAt] =
        preTickKeptDuring == null ? 0 : SimulationKernel._keepsPreTick;
    signals[record + SimulationKernel._triggeredAt] = -1;
    signals[record + SimulationKernel._nonTriggeredAt] = -1;

    kernel._edgeActions.add(action);
    _gate = kernel._newGate(SimulationKernel._trigger, isPosedge ? 0 : 1, clock,
        0, record, kernel._edgeActions.length - 1, 0, _listener);
    return record;
  }

  /// Drives [subset] with the [width] bits of [original] from [low], whenever
  /// any of them change.
  void subset(
      SimulationWire original, SimulationWire subset, int low, int width) {
    if (subset.width != width || low + width > original.width) {
      return;
    }

    if (_allHeld([original, subset])) {
      _gate = _gateDriving[subset._wire] ??= kernel._newGate(
          SimulationKernel._subset,
          low,
          _signal(original),
          0,
          _signal(subset),
          0,
          LogicValue.smallMask(width),
          null);
    } else if (WideSignals._canHold(kernel, original._wire) &&
        (kernel._canHold(subset._wire) ||
            WideSignals._canHold(kernel, subset._wire))) {
      _gate = _gateDriving[subset._wire] ??= kernel._newGate(
          subset.holdsBits
              ? SimulationKernel._subsetOfWide
              : SimulationKernel._wideSubset,
          low,
          WideSignals._hold(kernel, original._wire),
          0,
          kernel._holdEither(subset._wire),
          0,
          width,
          null);
    }
  }

  /// Drives [out], of more than 64 bits, with a concatenation, in which the
  /// [width] bits from [offset] are those of the signal listened to.
  ///
  /// Returns where the concatenation is kept, which is [concatenation] if
  /// that is not negative, and is otherwise somewhere new, where it is [value]
  /// to start with. If nothing is driven, returns [concatenation].
  int concatWide(SimulationWire out, int offset, int width, LogicValue value,
      {required int concatenation}) {
    final input = _input;
    final isWide = WideSignals._canHold(kernel, input);
    if (!WideSignals._canHold(kernel, out._wire) ||
        !(isWide || kernel._canHold(input)) ||
        input.width != width ||
        offset + width > out.width ||
        value.width != out.width) {
      return concatenation;
    }

    var state = concatenation;
    if (state < 0) {
      state = WideSignals._allot(kernel, null, out.width);
      WideSignals.setSample(kernel, state, value);
    }
    _gate = kernel._newGate(
        isWide
            ? SimulationKernel._wideConcat
            : SimulationKernel._concatIntoWide,
        offset,
        kernel._holdEither(input),
        0,
        WideSignals._hold(kernel, out._wire),
        state,
        width,
        null);
    return state;
  }

  /// Keeps a sample of the signal listened to, which is of more than 64 bits,
  /// and is [value] to start with, and returns where it is kept, or a negative
  /// number if it cannot be.
  ///
  /// The sample is taken as that of [sample] is.
  int sampleWide(LogicValue value) {
    if (!WideSignals._canHold(kernel, _input) || value.width != _input.width) {
      return -1;
    }

    final sampled = WideSignals._hold(kernel, _input);
    final sample = WideSignals._newSample(kernel, sampled, value);
    _gate = kernel._newGate(
        SimulationKernel._wideSample, 0, sampled, 0, sample, 0, 0, _listener);
    return sample;
  }

  /// Drives [out] with a concatenation, in which the [width] bits from
  /// [offset] are those of the signal listened to.
  ///
  /// Returns where the concatenation is kept, which is [concatenation] if
  /// that is not negative, and is otherwise somewhere new, where it is the
  /// value given by [bits] and [invalidBits] to start with. If nothing is
  /// driven, returns [concatenation].
  int concat(SimulationWire out, int offset, int width,
      {required int concatenation,
      required int bits,
      required int invalidBits}) {
    final input = _input;
    if (!kernel._canHold(out._wire) ||
        input.width != width ||
        offset + width > out.width) {
      return concatenation;
    }

    var kept = concatenation;
    if (kept < 0) {
      kept = kernel._newSignal(null);
      kernel.setSample(kept, bits, invalidBits);
    }
    _gate = kernel._newGate(
        SimulationKernel._concat,
        offset,
        kernel._hold(input),
        0,
        _signal(out),
        kept,
        LogicValue.smallMask(width) << offset,
        null);
    return kept;
  }
}
