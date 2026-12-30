// Copyright (C) 2023-2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// wire.dart
// Definition of underlying structure for storing information on a signal.
//
// 2023 May 26
// Author: Max Korbel <max.korbel@intel.com>

part of 'signals.dart';

/// Shares simulator lifecycle listeners among all [_Wire] instances.
///
/// A wire's value before a tick is what it was at the start of the tick. A
/// wire keeps that itself, from the first time it changes after the tick has
/// started, so that nothing needs to visit the wires when a tick starts.
///
/// Wires are only referenced weakly here, apart from those being watched, so
/// discarded elaborations cannot be retained by simulator-global stream
/// subscriptions.
class _WireLifecycle {
  /// Counts the ticks which have started, and the resets, of the [Simulator].
  ///
  /// A wire compares this with when it last changed to tell whether it has
  /// changed since the current tick started.
  static int _tick = 0;

  /// Watched wires whose value is derived, which must be compared every tick
  /// because their changes are not noted.
  static final List<WeakReference<_Wire>> _watchedDerived = [];

  /// Wires whose [_Wire.changed] stream has listeners, held strongly so that
  /// a pending listener (such as a `nextPosedge` being awaited) still fires
  /// when nothing else references the wire, until [Simulator.reset].
  static final Set<_Wire> _listened = {};

  /// The order in which the next watched wire emits changed events.
  static int _nextWatchIndex = 0;

  /// Watched wires which have changed since the current tick started, apart
  /// from those whose value is derived.
  static final List<_Wire> _changedWatched = [];

  /// Wires whose value changes without their being told, and so is taken
  /// every tick.
  static final List<WeakReference<_Wire>> _derived = [];

  // Replaced and cancelled together when Simulator.reset replaces its streams.
  // ignore: cancel_subscriptions
  static StreamSubscription<void>? _preTickSubscription;
  // Replaced and cancelled together when Simulator.reset replaces its streams.
  // ignore: cancel_subscriptions
  static StreamSubscription<void>? _postTickSubscription;
  static bool _awaitingReset = false;

  /// Registers [wire] for simulator lifecycle updates.
  static void register(_Wire wire) {
    if (wire._valueIsDerived) {
      _derived.add(wire._self);
    }
    _ensureSubscriptions();
  }

  /// Has [wire], which is watched, considered for a changed event when the
  /// current tick completes.
  static void noteWatchedChange(_Wire wire) {
    _notedWhileEmitting?.add(wire);
    _changedWatched.add(wire);
  }

  /// Starts a tick, from which the value of each wire before the tick is
  /// measured.
  static void _startTick() {
    _tick++;
    _changedWatched.clear();
    _forEachLiveWire(_derived, (wire) {
      wire._preTickValue = wire.value;
    });
  }

  /// Registers [wire] to emit changed events at the end of each tick.
  static void watchChanged(_Wire wire) {
    wire._watchIndex = _nextWatchIndex++;
    if (wire._valueIsDerived) {
      _watchedDerived.add(wire._self);
    } else if (wire._hasChangedThisTick) {
      // it changed before it was watched
      _changedWatched.add(wire);
    }
  }

  /// Emits changed events for watched wires whose value differs from their
  /// pre-tick value, in the order they were first watched.
  ///
  /// Every watched wire that changed during the tick has been noted in
  /// [_changedWatched], so only those, and watched derived wires, need to be
  /// compared.
  static void _emitChanged() {
    final candidates = <_Wire>[];
    for (final wire in _changedWatched) {
      if (wire._changedBeingWatched && wire._lifecycleActive) {
        candidates.add(wire);
      }
    }
    _forEachLiveWire(_watchedDerived, (wire) {
      if (wire._changedBeingWatched) {
        candidates.add(wire);
      }
    });
    candidates.sort((a, b) => a._watchIndex.compareTo(b._watchIndex));

    // A listener may change a wire that is watched later, which is compared
    // when its turn comes, as if every watched wire were visited in order.
    _notedWhileEmitting = [];
    for (var i = 0; i < candidates.length; i++) {
      final wire = candidates[i];
      final preTickValue = wire.previousValue;
      if (preTickValue != null && wire.value != preTickValue) {
        final callbacks = wire._changedCallbacks;
        if (callbacks != null) {
          for (final callback in callbacks) {
            callback();
          }
        }
        if (wire._changedController.hasListener) {
          wire._changedController
              .add(LogicValueChanged(wire.value, preTickValue));
        }
      }

      final noted = _notedWhileEmitting!;
      if (noted.isNotEmpty) {
        for (final late in noted) {
          if (late._changedBeingWatched &&
              !late._valueIsDerived &&
              late._lifecycleActive &&
              late._watchIndex > wire._watchIndex) {
            var at = i + 1;
            while (at < candidates.length &&
                candidates[at]._watchIndex < late._watchIndex) {
              at++;
            }
            candidates.insert(at, late);
          }
        }
        noted.clear();
      }
    }
    _notedWhileEmitting = null;
  }

  /// Wires noted as changed while changed events are being emitted.
  static List<_Wire>? _notedWhileEmitting;

  static void _ensureSubscriptions() {
    _preTickSubscription ??= Simulator.preTick.listen((_) {
      _startTick();
    });
    _postTickSubscription ??= Simulator.postTick.listen((_) {
      _emitChanged();
    });

    if (!_awaitingReset) {
      _awaitingReset = true;
      unawaited(Simulator.resetRequested.then((_) {
        _listened.clear();

        // every wire now counts as unchanged since the reset
        _startTick();

        final oldPreTickSubscription = _preTickSubscription;
        final oldPostTickSubscription = _postTickSubscription;
        _preTickSubscription = null;
        _postTickSubscription = null;
        _awaitingReset = false;

        unawaited(oldPreTickSubscription?.cancel());
        unawaited(oldPostTickSubscription?.cancel());
        _ensureSubscriptions();
      }));
    }
  }

  static void _forEachLiveWire(
    List<WeakReference<_Wire>> references,
    void Function(_Wire wire) action,
  ) {
    final liveWires = <_Wire>[];
    references.removeWhere((reference) {
      final wire = reference.target;
      if (wire == null || !wire._lifecycleActive) {
        return true;
      }

      liveWires.add(wire);
      return false;
    });

    liveWires.forEach(action);
  }
}

/// Represents a physical wire which shares a common value with one or
/// more [Logic]s.
///
/// The wire is itself the emitter of its changes, rather than having one, so
/// that a change reaches its listeners without going through another object.
class _Wire extends SynchronousEmitter<LogicValueChanged> {
  _Wire({required this.width}) : _holdsBits = width <= INT_BITS {
    if (_holdsBits) {
      final mask = LogicValue.smallMask(width);
      _bits = mask;
      _invalidBits = mask;
    }
    _value = LogicValue.filled(width, LogicValue.z);
    _WireLifecycle.register(this);
  }

  // The fields used on every change come first, and together, since fields
  // are laid out in the order they are declared. Those used rarely are kept
  // in [_extras], so that a wire spans as few cache lines as possible.

  /// Whether the value is held as [_bits] and [_invalidBits], which it is for
  /// a wire of at most [INT_BITS] bits.
  ///
  /// Such a wire can then be updated, and compared, without any object for
  /// its value, which is only made, as [_value], when something asks for it.
  final bool _holdsBits;

  /// If [_holdsBits], a bit set for each bit of the value which is `1` or `z`.
  int _bits = 0;

  /// If [_holdsBits], a bit set for each bit of the value which is `x` or `z`.
  int _invalidBits = 0;

  /// The current value, if there is an object for it, which there always is
  /// unless [_holdsBits].
  LogicValue? _value;

  /// The number of bits in this signal.
  final int width;

  /// The [_WireLifecycle._tick] in which [value] last changed for the first
  /// time since that tick started, which is when [_preTickValue] was kept.
  int _changedTick = -1;

  /// Keeps track of whether there is an active put, to detect reentrance.
  bool _isPutting = false;

  /// Tracks whether is being subscribed to by anything/anyone.
  bool _changedBeingWatched = false;

  /// What few wires need, if this one needs any of it.
  _WireExtras? _extras;

  /// The signal of [SimulationKernel] which holds the value of this, or a
  /// negative number if this holds it itself.
  ///
  /// Once the kernel holds it, [_bits], [_invalidBits], [_changedTick],
  /// [_isPutting] and what was before the tick are no longer kept here.
  int _kernel = -1;

  /// The kernel which holds the value of this, as its signal [_kernel], if one
  /// does.
  SimulationKernel? _heldBy;

  /// A bit set for each bit of the value which is `1` or `z`, wherever the
  /// value is held, if [_holdsBits].
  int get _bitsNow {
    final heldBy = _heldBy;
    return heldBy != null ? heldBy._signals[_kernel] : _bits;
  }

  /// A bit set for each bit of the value which is `x` or `z`, wherever the
  /// value is held, if [_holdsBits].
  int get _invalidBitsNow {
    final heldBy = _heldBy;
    return heldBy != null
        ? heldBy._signals[_kernel + SimulationKernel._invalidAt]
        : _invalidBits;
  }

  /// Whether there is an active put, to detect reentrance, wherever that is
  /// kept.
  bool get _isPuttingNow {
    final heldBy = _heldBy;
    return heldBy != null
        ? heldBy._signals[_kernel + SimulationKernel._flagsAt] &
                SimulationKernel._putting !=
            0
        : _isPutting;
  }

  /// Whether [value] has changed since the current tick started.
  bool get _hasChangedThisTick {
    final heldBy = _heldBy;
    return (heldBy != null
            ? heldBy._signals[_kernel + SimulationKernel._tickAt]
            : _changedTick) ==
        _WireLifecycle._tick;
  }

  @override
  void listenersChanged() => _heldBy?._flagsChanged(this);

  @override
  bool replaceTaken(SynchronousSubscription<LogicValueChanged> subscription,
          SynchronousSubscription<LogicValueChanged> replacement) =>
      _heldBy?._retell(this, subscription, replacement) ?? false;

  /// If [_holdsBits], [_bits] before the first time the value changed in the
  /// tick counted by [_changedTick].
  int _preTickBits = 0;

  /// If [_holdsBits], [_invalidBits] before the first time the value changed
  /// in the tick counted by [_changedTick].
  int _preTickInvalidBits = 0;

  /// The value of this signal before the first time it changed in the tick
  /// counted by [_changedTick], if there is an object for it, which there
  /// always is unless [_holdsBits]. If the value is derived, this is instead
  /// what it was when the current tick started.
  ///
  /// This is useful for detecting when to trigger an edge.
  LogicValue? _preTickValue;

  /// The [_WireLifecycle._tick] in which this wire was created.
  final int _createdTick = _WireLifecycle._tick;

  /// Whether this wire should receive simulator lifecycle updates.
  bool _lifecycleActive = true;

  /// [_extras], created if there are none yet.
  _WireExtras get _ensureExtras => _extras ??= _WireExtras();

  /// A weak reference to this wire, for the lifecycle lists to hold.
  WeakReference<_Wire> get _self => WeakReference(this);

  /// Whether [value] can change without [_updateValue] being called on this
  /// wire.
  bool get _valueIsDerived => false;

  /// The current active value of this signal.
  LogicValue get value {
    final heldBy = _heldBy;
    if (heldBy == null) {
      return _value ??= LogicValue.ofSmallBits(_bits, _invalidBits, width);
    }
    if (!_holdsBits) {
      return WideSignals._valueOfWire(this);
    }

    // the object last made is only the value if the bits are still the same
    final bits = heldBy._signals[_kernel];
    final invalidBits = heldBy._signals[_kernel + SimulationKernel._invalidAt];
    final made = _value;
    return made != null &&
            made.smallValueBits == bits &&
            made.smallInvalidBits == invalidBits
        ? made
        : _value = LogicValue.ofSmallBits(bits, invalidBits, width);
  }

  /// The [Logic] whose immutability makes this wire immutable.
  Logic? get _immutableOwner => _extras?.immutableOwner;

  /// Additional context explaining why this wire is immutable.
  String? get _immutableReason => _extras?.immutableReason;

  /// Makes this wire immutable on behalf of [owner].
  ///
  /// If this wire is already immutable, the original owner and reason are
  /// preserved.
  void makeImmutable(Logic owner, {String? reason}) {
    _ensureExtras
      ..immutableOwner ??= owner
      ..immutableReason ??= reason;
    listenersChanged();
  }

  /// Throws an [UnassignableException] if this wire is immutable, identifying
  /// [signalName] as the signal through which the update was attempted.
  void _assertMutable({required String signalName}) {
    final immutableOwner = _immutableOwner;
    if (immutableOwner != null) {
      final attemptedUpdateReason =
          'Signal "$signalName" cannot be updated because it is driven by '
          'immutable signal "$immutableOwner".';
      throw UnassignableException(
        immutableOwner,
        reason: [
          attemptedUpdateReason,
          if (_immutableReason != null) _immutableReason,
        ].join(' '),
      );
    }
  }

  /// A stream of [LogicValueChanged] events for every time the signal
  /// transitions at any time during a [Simulator] tick.
  ///
  /// This event can occur more than once per edge, or even if there is no edge.
  SynchronousEmitter<LogicValueChanged> get glitch => this;

  /// Controller for stable events that can be safely consumed at the
  /// end of a [Simulator] tick.
  ///
  /// The controller remains open after wire adoption so existing listeners
  /// continue receiving forwarded [changed] events from the adopted wire.
  StreamController<LogicValueChanged> get _changedController =>
      _ensureExtras.changedController ??=
          StreamController<LogicValueChanged>.broadcast(
        sync: true,
        onListen: () => _WireLifecycle._listened.add(this),
        onCancel: () => _WireLifecycle._listened.remove(this),
      );

  /// The order in which this wire emits changed events relative to other
  /// watched wires.
  int get _watchIndex => _extras?.watchIndex ?? 0;
  set _watchIndex(int watchIndex) => _ensureExtras.watchIndex = watchIndex;

  /// A [Stream] of [LogicValueChanged] events which triggers at most once
  /// per [Simulator] tick, iff the value of the [Logic] has changed.
  Stream<LogicValueChanged> get changed {
    _watchChanged();
    return _changedController.stream;
  }

  /// Callbacks run, in the order added, whenever [changed] would emit.
  List<void Function()>? get _changedCallbacks => _extras?.changedCallbacks;

  /// Runs [callback] whenever [changed] would emit, without creating events.
  void _addChangedCallback(void Function() callback) {
    _watchChanged();
    (_ensureExtras.changedCallbacks ??= []).add(callback);
  }

  void _watchChanged() {
    if (!_changedBeingWatched) {
      _changedBeingWatched = true;
      listenersChanged();
      _WireLifecycle.watchChanged(this);
    }
  }

  /// The [value] of this signal before the most recent [Simulator.tick] had
  /// completed. It will be `null` before the first tick after this signal is
  /// created.
  ///
  /// If this is called mid-tick, it will be the value from before the tick
  /// started. If this is called post-tick, it will be the value from before
  /// that last tick started.
  ///
  /// This is useful for querying the value of a signal in a testbench before
  /// some change event occurred, for example sampling a signal before a clock
  /// edge for code that was triggered on that edge.
  ///
  /// Note that if a signal is connected to another signal, the listener may
  /// be reset.
  LogicValue? get previousValue {
    if (_valueIsDerived) {
      return _preTickValue;
    }

    final tick = _WireLifecycle._tick;
    if (_createdTick == tick) {
      // no tick has started since this was created
      return null;
    }

    final heldBy = _heldBy;
    if (heldBy != null) {
      final kernel = _kernel;
      final signals = heldBy._signals;
      if (signals[kernel + SimulationKernel._tickAt] != tick) {
        return value;
      }
      return _holdsBits
          ? LogicValue.ofSmallBits(
              signals[kernel + SimulationKernel._preBitsAt],
              signals[kernel + SimulationKernel._preInvalidAt],
              width)
          : WideSignals._valueBeforeTick(this, tick);
    }

    // if it has not changed since the tick started, it is still that value
    if (_changedTick != tick) {
      return value;
    }
    return _preTickValue ??=
        LogicValue.ofSmallBits(_preTickBits, _preTickInvalidBits, width);
  }

  /// Stops lifecycle updates and uses [other]'s [changed] as the source to
  /// replace all [changed] events for this [_Wire].
  void _migrateChangedTriggers(_Wire other) {
    _lifecycleActive = false;

    if (_changedBeingWatched) {
      other.changed.listen(_changedController.add);
      _changedCallbacks?.forEach(other._addChangedCallback);
      _extras?.changedCallbacks = null;
      _changedBeingWatched = false;
    }
  }

  /// Rejects constraint adoption that would change this immutable wire's value.
  void _assertCanAdopt(_Wire other, {required String signalName}) {
    final otherConstraints = other._valueConstraints;
    if (_immutableOwner == null || otherConstraints == null) {
      return;
    }

    var constrainedValue = value;
    for (final constraint in {...?_valueConstraints, ...otherConstraints}) {
      constrainedValue = constraint(constrainedValue);
    }
    if (constrainedValue != value) {
      _assertMutable(signalName: signalName);
    }
  }

  /// Tells this [_Wire] to adopt all the behavior of [other] so that
  /// it can replace [other]. Returns the [_Wire] that has adopted everything.
  _Wire _adopt(_Wire other) {
    final otherImmutableOwner = other._immutableOwner;
    if (_immutableOwner == null && otherImmutableOwner != null) {
      _ensureExtras
        ..immutableOwner = otherImmutableOwner
        ..immutableReason = other._immutableReason;
    }

    adopt(other);
    other._migrateChangedTriggers(this);
    final otherConstraints = other._valueConstraints;
    if (otherConstraints != null) {
      (_ensureExtras.valueConstraints ??= {}).addAll(otherConstraints);
    }
    listenersChanged();

    // ignore: avoid_returning_this - this is overriding a function that sometimes returns not this
    return this;
  }

  /// A [Stream] of [LogicValueChanged] events which triggers at most once
  /// per [Simulator] tick, iff the value of the [Logic] has changed
  /// from `1` to `0`.
  ///
  /// Throws an exception if [width] is not `1`.
  Stream<LogicValueChanged> get negedge {
    if (width != 1) {
      throw Exception(
          'Can only detect negedge when width is 1, but was $width');
    }

    return _ensureExtras.negedge ??=
        changed.where((args) => LogicValue.isNegedge(
              args.previousValue,
              args.newValue,
              ignoreInvalid: true,
            ));
  }

  /// A [Stream] of [LogicValueChanged] events which triggers at most once
  /// per [Simulator] tick, iff the value of the [Logic] has changed
  /// from `0` to `1`.
  ///
  /// Throws an exception if [width] is not `1`.
  Stream<LogicValueChanged> get posedge {
    if (width != 1) {
      throw Exception(
          'Can only detect posedge when width is 1, but was $width');
    }

    return _ensureExtras.posedge ??=
        changed.where((args) => LogicValue.isPosedge(
              args.previousValue,
              args.newValue,
              ignoreInvalid: true,
            ));
  }

  /// Triggers at most once, the next time that this [Logic] changes
  /// value at the end of a [Simulator] tick.
  Future<LogicValueChanged> get nextChanged => changed.first;

  /// Triggers at most once, the next time that this [Logic] changes
  /// value at the end of a [Simulator] tick from `0` to `1`.
  ///
  /// Throws an exception if [width] is not `1`.
  Future<LogicValueChanged> get nextPosedge => posedge.first;

  /// Triggers at most once, the next time that this [Logic] changes
  /// value at the end of a [Simulator] tick from `1` to `0`.
  ///
  /// Throws an exception if [width] is not `1`.
  Future<LogicValueChanged> get nextNegedge => negedge.first;

  /// Injects a value onto this signal in the current [Simulator] tick.
  ///
  /// This function calls [put()] in [Simulator.injectAction()].
  void inject(dynamic val, {required String signalName, bool fill = false}) {
    _assertMutable(signalName: signalName);
    Simulator.injectAction(() => put(val, signalName: signalName, fill: fill));
  }

  /// Puts a value [val] onto this signal, which may or may not be picked up
  /// for [changed] in this [Simulator] tick.
  ///
  /// The type of [val] and usage of [fill] should be supported by
  /// [LogicValue.of].
  ///
  /// This function is used for propagating glitches through connected signals.
  /// Use this function for custom definitions of [Module] behavior.
  void put(dynamic val, {required String signalName, bool fill = false}) {
    if (_immutableOwner != null) {
      _assertMutable(signalName: signalName);
    }

    LogicValue newValue;
    if (val is LogicValue && !fill && val.width == width) {
      newValue = val;
    } else {
      newValue = LogicValue.of(val, fill: fill, width: width);
      // LogicValue.of is called with this wire's width, so public inputs are
      // truncated/extended before this defensive mismatch check can fire.
      // coverage:ignore-start
      if (newValue.width != width) {
        throw PutException(
            signalName,
            'Updated value width mismatch. '
            'The width of $val should be $width.');
      }
      // coverage:ignore-end
    }

    if (_isPuttingNow) {
      // if this is the result of a cycle, then contention!
      newValue = LogicValue.filled(width, LogicValue.x);
    }

    _updateValue(
        _valueConstraints == null ? newValue : _applyValueConstraints(newValue),
        signalName: signalName);
  }

  /// Updates the value of this signal to [newValue], as [put] would, for a
  /// value which is already a [LogicValue].
  void _drive(LogicValue newValue) {
    final extras = _extras;
    if (newValue.width != width ||
        (extras != null && extras.immutableOwner != null)) {
      // anything unusual is handled, or rejected, in the usual way
      put(newValue, signalName: toString());
      return;
    }

    if (_isPuttingNow) {
      // if this is the result of a cycle, then contention!
      newValue = LogicValue.filled(width, LogicValue.x);
    }

    _updateValue(
        extras?.valueConstraints == null
            ? newValue
            : _applyValueConstraints(newValue),
        signalName: '');
  }

  /// Distinct value transformations applied in registration order before an
  /// update, if there are any.
  ///
  /// Very few wires have constraints, so no set is kept for those without.
  Set<_LogicValueConstraint>? get _valueConstraints =>
      _extras?.valueConstraints;

  /// Applies constraints without writing a value or emitting events.
  LogicValue _applyValueConstraints(LogicValue value) {
    final constraints = _valueConstraints;
    if (constraints == null) {
      return value;
    }
    for (final constraint in constraints) {
      value = constraint(value);
    }
    return value;
  }

  /// Adds a transformation that constrains every value written to this wire.
  void _constrainValue(_LogicValueConstraint constraint) {
    (_ensureExtras.valueConstraints ??= {}).add(constraint);
    listenersChanged();
  }

  /// Updates the value of this signal to [newValue].
  void _updateValue(LogicValue newValue, {required String signalName}) {
    final heldBy = _heldBy;
    if (heldBy != null) {
      if (_holdsBits) {
        heldBy._update(
            _kernel, newValue.smallValueBits, newValue.smallInvalidBits);
      } else {
        WideSignals._update(heldBy, this, newValue);
      }
      return;
    }

    if (_holdsBits) {
      final bits = newValue.smallValueBits;
      final invalidBits = newValue.smallInvalidBits;
      if (bits != _bits || invalidBits != _invalidBits) {
        _changeBits(bits, invalidBits, newValue);
      }
      return;
    }

    final prevValue = _value!;
    if (identical(newValue, prevValue) || newValue == prevValue) {
      return;
    }

    // sends out a glitch since the value deposited has changed
    _value = newValue;

    final tick = _WireLifecycle._tick;
    if (_changedTick != tick) {
      // the first change since the tick started, so this was its value then
      _changedTick = tick;
      _preTickValue = prevValue;
      if (_changedBeingWatched) {
        _WireLifecycle.noteWatchedChange(this);
      }
    }

    if (hasListeners) {
      _emitChange(LogicValueChanged(newValue, prevValue));
    }
  }

  /// Changes the value, which [_holdsBits], to [bits] and [invalidBits], which
  /// differ from what it was, where [newValue] is the value if there is an
  /// object for it.
  void _changeBits(int bits, int invalidBits, LogicValue? newValue) {
    final prevBits = _bits;
    final prevInvalidBits = _invalidBits;
    final prevValue = _value;
    _bits = bits;
    _invalidBits = invalidBits;
    _value = newValue;

    final tick = _WireLifecycle._tick;
    if (_changedTick != tick) {
      // the first change since the tick started, so this was its value then
      _changedTick = tick;
      _preTickBits = prevBits;
      _preTickInvalidBits = prevInvalidBits;
      _preTickValue = prevValue;
      if (_changedBeingWatched) {
        _WireLifecycle.noteWatchedChange(this);
      }
    }

    if (hasListeners) {
      _emitChange(SmallValueChanged._(width, bits, invalidBits, prevBits,
          prevInvalidBits, newValue, prevValue));
    }
  }

  /// Sends [change] to the listeners, letting what they schedule settle once
  /// they have all heard it.
  void _emitChange(LogicValueChanged change) {
    SettleQueue.hold();
    var completed = false;
    try {
      _isPutting = true;
      emit(change);
      _isPutting = false;
      completed = true;
    } finally {
      completed ? SettleQueue.release() : SettleQueue.abandon();
    }
  }

  /// Updates the value, which [_holdsBits], to [bits] and [invalidBits], as
  /// [_drive] would with a value of those bits, where [value] is that value if
  /// there is an object for it.
  void _driveBits(int bits, int invalidBits, [LogicValue? value]) {
    final heldBy = _heldBy;
    if (heldBy != null) {
      heldBy.drive(_kernel, bits, invalidBits);
    } else if (_extras != null || _isPutting) {
      // anything unusual is handled, or rejected, in the usual way
      _drive(value ?? LogicValue.ofSmallBits(bits, invalidBits, width));
    } else if (bits != _bits || invalidBits != _invalidBits) {
      _changeBits(bits, invalidBits, value);
    }
  }

  /// Updates the value to that of [other], as [_drive] would with it.
  void _driveFrom(_Wire other) {
    final heldBy = _heldBy;
    if (!_holdsBits || !other._holdsBits || other.width != width) {
      if (heldBy != null &&
          identical(other._heldBy, heldBy) &&
          !_holdsBits &&
          other.width == width) {
        // both are held as words, by the one kernel, which copies them
        WideSignals.driveFrom(heldBy, _kernel, other._kernel);
      } else {
        _drive(other.value);
      }
      return;
    }

    if (heldBy != null) {
      heldBy.drive(_kernel, other._bitsNow, other._invalidBitsNow);
      return;
    }

    if (_extras != null || _isPutting) {
      _drive(other.value);
      return;
    }

    final bits = other._bitsNow;
    final invalidBits = other._invalidBitsNow;
    if (bits != _bits || invalidBits != _invalidBits) {
      // the object for a value held by the kernel may be out of date
      _changeBits(bits, invalidBits, other._kernel >= 0 ? null : other._value);
    }
  }
}

/// What a [_Wire] keeps for being immutable, constrained or watched for
/// [_Wire.changed], which few wires are, kept apart so that the others stay
/// small.
class _WireExtras {
  /// See [_Wire._immutableOwner].
  Logic? immutableOwner;

  /// See [_Wire._immutableReason].
  String? immutableReason;

  /// See [_Wire._valueConstraints].
  Set<_LogicValueConstraint>? valueConstraints;

  /// See [_Wire._changedController].
  // ignore: close_sinks - remains open for listeners after adoption
  StreamController<LogicValueChanged>? changedController;

  /// See [_Wire._watchIndex].
  int watchIndex = 0;

  /// See [_Wire._changedCallbacks].
  List<void Function()>? changedCallbacks;

  /// The stream behind [_Wire.negedge], kept so that it is made only once.
  Stream<LogicValueChanged>? negedge;

  /// The stream behind [_Wire.posedge], kept so that it is made only once.
  Stream<LogicValueChanged>? posedge;
}

/// The wire behind a [Logic], for simulating without going through the
/// [Logic], or the [Module] it is a port of, on every change.
@internal
extension type const SimulationWire._(_Wire _wire) {
  /// The current value.
  LogicValue get value => _wire.value;

  /// Updates the value to [newValue], as [Logic.put] would.
  void drive(LogicValue newValue) => _wire._drive(newValue);

  /// Whether the value is held as [bits] and [invalidBits], so that it can be
  /// read and updated without objects for values, which it is for a wire of at
  /// most [INT_BITS] bits.
  bool get holdsBits => _wire._holdsBits;

  /// The number of bits.
  int get width => _wire.width;

  /// If [holdsBits], a bit set for each bit of the value which is `1` or `z`.
  int get bits => _wire._bitsNow;

  /// If [holdsBits], a bit set for each bit of the value which is `x` or `z`.
  int get invalidBits => _wire._invalidBitsNow;

  /// If [holdsBits], updates the value to the one given by [bits] and
  /// [invalidBits], as [drive] would, where [value] is that value if there is
  /// an object for it.
  void driveBits(int bits, int invalidBits, [LogicValue? value]) =>
      _wire._driveBits(bits, invalidBits, value);

  /// Updates the value to that of [other], as [drive] would with it.
  void driveFrom(SimulationWire other) => _wire._driveFrom(other._wire);

  /// The value, if there is an object for it, which there always is unless
  /// [holdsBits].
  ///
  /// There is taken to be none for a value held by [SimulationKernel], since
  /// the object last made for it may be out of date.
  LogicValue? get valueIfMade => _wire._kernel >= 0 ? null : _wire._value;

  /// The kernel which holds the value, if one does.
  SimulationKernel? get kernel => _wire._heldBy;
}

/// A change of a value held as bits by a wire, whose values are only made into
/// objects if asked for.
@internal
final class SmallValueChanged implements LogicValueChanged {
  /// The number of bits in the values.
  final int width;

  /// The bits of [newValue] which are `1` or `z`.
  final int newBits;

  /// The bits of [newValue] which are `x` or `z`.
  final int newInvalidBits;

  /// The bits of [previousValue] which are `1` or `z`.
  final int previousBits;

  /// The bits of [previousValue] which are `x` or `z`.
  final int previousInvalidBits;

  LogicValue? _newValue;
  LogicValue? _previousValue;

  SmallValueChanged._(this.width, this.newBits, this.newInvalidBits,
      this.previousBits, this.previousInvalidBits,
      [this._newValue, this._previousValue]);

  @override
  LogicValue get newValue =>
      _newValue ??= LogicValue.ofSmallBits(newBits, newInvalidBits, width);

  @override
  LogicValue get previousValue => _previousValue ??=
      LogicValue.ofSmallBits(previousBits, previousInvalidBits, width);

  @override
  String toString() => '$previousValue  -->  $newValue';
}

/// Transforms a proposed wire value into the value that may be stored.
typedef _LogicValueConstraint = LogicValue Function(LogicValue origValue);
