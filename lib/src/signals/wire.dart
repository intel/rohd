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
/// The registry keeps only weak references to wires so discarded elaborations
/// cannot be retained by simulator-global stream subscriptions.
///
/// A wire's value before a tick is what it was at the start of the tick.
/// Most wires do not change in most ticks, so only those whose value may
/// differ from what was last taken are visited when a tick starts.
class _WireLifecycle {
  static final List<WeakReference<_Wire>> _wires = [];

  /// Watched wires whose value is derived, which must be compared every tick
  /// because their changes are not noted.
  static final List<WeakReference<_Wire>> _watchedDerived = [];

  /// Wires whose [_Wire.changed] stream has listeners, held strongly so that
  /// a pending listener (such as a `nextPosedge` being awaited) still fires
  /// when nothing else references the wire, until [Simulator.reset].
  static final Set<_Wire> _listened = {};

  /// The order in which the next watched wire emits changed events.
  static int _nextWatchIndex = 0;

  /// Wires whose value may differ from their pre-tick value: those that are
  /// new or have changed since it was last taken.
  static final List<WeakReference<_Wire>> _stale = [];

  /// Wires whose value changes without their being told, and so is taken
  /// every tick.
  static final List<WeakReference<_Wire>> _derived = [];

  /// The length of [_wires] at which wires that are gone are next dropped.
  static int _pruneAt = 1024;

  /// The length of [_stale] at which wires that are gone are next dropped,
  /// so that it stays bounded in a program that never ticks.
  static int _stalePruneAt = 1024;

  // Replaced and cancelled together when Simulator.reset replaces its streams.
  // ignore: cancel_subscriptions
  static StreamSubscription<void>? _preTickSubscription;
  // Replaced and cancelled together when Simulator.reset replaces its streams.
  // ignore: cancel_subscriptions
  static StreamSubscription<void>? _postTickSubscription;
  static bool _awaitingReset = false;

  /// Registers [wire] for pre-tick value snapshots.
  static void register(_Wire wire) {
    if (_wires.length >= _pruneAt) {
      _wires.removeWhere((reference) {
        final wire = reference.target;
        return wire == null || !wire._lifecycleActive;
      });
      _pruneAt = _wires.length < 512 ? 1024 : 2 * _wires.length;
    }
    _wires.add(wire._self);
    if (wire._valueIsDerived) {
      _derived.add(wire._self);
    } else {
      wire._noteValueMayDiffer();
    }
    _ensureSubscriptions();
  }

  /// Has the pre-tick value of [wire] taken at the next tick.
  static void noteValueMayDiffer(_Wire wire) {
    _notedWhileEmitting?.add(wire);
    if (_stale.length >= _stalePruneAt) {
      _stale.removeWhere((reference) => reference.target == null);
      _stalePruneAt = _stale.length < 512 ? 1024 : 2 * _stale.length;
    }
    _stale.add(wire._self);
  }

  /// Takes the pre-tick value of every wire whose value may differ from it.
  static void _takePreTickValues() {
    for (final reference in _stale) {
      final wire = reference.target;
      if (wire != null) {
        wire._preTickValueIsStale = false;
        if (wire._lifecycleActive) {
          wire._preTickValue = wire.value;
        }
      }
    }
    _stale.clear();
    _forEachLiveWire(_derived, (wire) {
      wire._preTickValue = wire.value;
    });
  }

  /// Registers [wire] to emit changed events at the end of each tick.
  static void watchChanged(_Wire wire) {
    wire._watchIndex = _nextWatchIndex++;
    if (wire._valueIsDerived) {
      _watchedDerived.add(wire._self);
    }
  }

  /// Emits changed events for watched wires whose value differs from their
  /// pre-tick value, in the order they were first watched.
  ///
  /// Every wire that changed during the tick has been noted in [_stale] since
  /// the pre-tick values were taken, so only those, and watched derived wires,
  /// need to be compared.
  static void _emitChanged() {
    final candidates = <_Wire>[];
    for (final reference in _stale) {
      final wire = reference.target;
      if (wire != null &&
          wire._changedBeingWatched &&
          !wire._valueIsDerived &&
          wire._lifecycleActive) {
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
      final preTickValue = wire._preTickValue;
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
      _takePreTickValues();
    });
    _postTickSubscription ??= Simulator.postTick.listen((_) {
      _emitChanged();
    });

    if (!_awaitingReset) {
      _awaitingReset = true;
      unawaited(Simulator.resetRequested.then((_) {
        _listened.clear();
        _forEachLiveWire(_wires, (wire) {
          wire._preTickValue = wire.value;
        });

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
class _Wire {
  _Wire({required this.width})
      : _currentValue = LogicValue.filled(width, LogicValue.z) {
    _WireLifecycle.register(this);
  }

  /// The one weak reference to this wire that the lifecycle lists hold.
  late final WeakReference<_Wire> _self = WeakReference(this);

  /// Whether [value] may differ from [_preTickValue], in which case this
  /// wire is among those whose pre-tick value is taken at the next tick.
  bool _preTickValueIsStale = false;

  /// Whether [value] can change without [_updateValue] being called on this
  /// wire.
  bool get _valueIsDerived => false;

  /// Has the pre-tick value of this wire taken at the next tick.
  void _noteValueMayDiffer() {
    if (!_preTickValueIsStale) {
      _preTickValueIsStale = true;
      _WireLifecycle.noteValueMayDiffer(this);
    }
  }

  /// The current active value of this signal.
  LogicValue get value => _currentValue;

  /// The number of bits in this signal.
  final int width;

  /// The current active value of this signal.
  LogicValue _currentValue;

  /// The [Logic] whose immutability makes this wire immutable.
  Logic? _immutableOwner;

  /// Additional context explaining why this wire is immutable.
  String? _immutableReason;

  /// Makes this wire immutable on behalf of [owner].
  ///
  /// If this wire is already immutable, the original owner and reason are
  /// preserved.
  void makeImmutable(Logic owner, {String? reason}) {
    _immutableOwner ??= owner;
    _immutableReason ??= reason;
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

  /// The last value of this signal before the [Simulator] tick.
  ///
  /// This is useful for detecting when to trigger an edge.
  LogicValue? _preTickValue;

  /// A stream of [LogicValueChanged] events for every time the signal
  /// transitions at any time during a [Simulator] tick.
  ///
  /// This event can occur more than once per edge, or even if there is no edge.
  final SynchronousEmitter<LogicValueChanged> glitch =
      SynchronousEmitter<LogicValueChanged>();

  /// Controller for stable events that can be safely consumed at the
  /// end of a [Simulator] tick.
  ///
  /// The controller remains open after wire adoption so existing listeners
  /// continue receiving forwarded [changed] events from the adopted wire.
  // ignore: close_sinks
  late final StreamController<LogicValueChanged> _changedController =
      StreamController<LogicValueChanged>.broadcast(
    sync: true,
    onListen: () => _WireLifecycle._listened.add(this),
    onCancel: () => _WireLifecycle._listened.remove(this),
  );

  /// Tracks whether is being subscribed to by anything/anyone.
  bool _changedBeingWatched = false;

  /// The order in which this wire emits changed events relative to other
  /// watched wires.
  int _watchIndex = 0;

  /// A [Stream] of [LogicValueChanged] events which triggers at most once
  /// per [Simulator] tick, iff the value of the [Logic] has changed.
  Stream<LogicValueChanged> get changed {
    _watchChanged();
    return _changedController.stream;
  }

  /// Callbacks run, in the order added, whenever [changed] would emit.
  List<void Function()>? _changedCallbacks;

  /// Runs [callback] whenever [changed] would emit, without creating events.
  void _addChangedCallback(void Function() callback) {
    _watchChanged();
    (_changedCallbacks ??= []).add(callback);
  }

  void _watchChanged() {
    if (!_changedBeingWatched) {
      _changedBeingWatched = true;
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
  LogicValue? get previousValue => _preTickValue;

  /// Whether this wire should receive simulator lifecycle updates.
  bool _lifecycleActive = true;

  /// Stops lifecycle updates and uses [other]'s [changed] as the source to
  /// replace all [changed] events for this [_Wire].
  void _migrateChangedTriggers(_Wire other) {
    _lifecycleActive = false;

    if (_changedBeingWatched) {
      other.changed.listen(_changedController.add);
      _changedCallbacks?.forEach(other._addChangedCallback);
      _changedCallbacks = null;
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
    if (_immutableOwner == null && other._immutableOwner != null) {
      _immutableOwner = other._immutableOwner;
      _immutableReason = other._immutableReason;
    }

    glitch.adopt(other.glitch);
    other._migrateChangedTriggers(this);
    final otherConstraints = other._valueConstraints;
    if (otherConstraints != null) {
      (_valueConstraints ??= {}).addAll(otherConstraints);
    }

    // ignore: avoid_returning_this - this is overriding a function that sometimes returns not this
    return this;
  }

  /// Store the [negedge] stream to avoid creating multiple copies
  /// of streams.
  Stream<LogicValueChanged>? _negedge;

  /// Store the [posedge] stream to avoid creating multiple copies
  /// of streams.
  Stream<LogicValueChanged>? _posedge;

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

    _negedge ??= changed.where((args) => LogicValue.isNegedge(
          args.previousValue,
          args.newValue,
          ignoreInvalid: true,
        ));

    return _negedge!;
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

    _posedge ??= changed.where((args) => LogicValue.isPosedge(
          args.previousValue,
          args.newValue,
          ignoreInvalid: true,
        ));

    return _posedge!;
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

  /// Keeps track of whether there is an active put, to detect reentrance.
  bool _isPutting = false;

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

    if (_isPutting) {
      // if this is the result of a cycle, then contention!
      newValue = LogicValue.filled(width, LogicValue.x);
    }

    _updateValue(
        _valueConstraints == null ? newValue : _applyValueConstraints(newValue),
        signalName: signalName);
  }

  /// Distinct value transformations applied in registration order before an
  /// update, if there are any.
  ///
  /// Very few wires have constraints, so no set is kept for those without.
  Set<_LogicValueConstraint>? _valueConstraints;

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
    (_valueConstraints ??= {}).add(constraint);
  }

  /// Updates the value of this signal to [newValue].
  void _updateValue(LogicValue newValue, {required String signalName}) {
    final prevValue = _currentValue;
    if (identical(newValue, prevValue) || newValue == prevValue) {
      return;
    }

    // sends out a glitch since the value deposited has changed
    _currentValue = newValue;
    _noteValueMayDiffer();
    if (!glitch.hasListeners) {
      // nothing can be scheduled by a change that nothing hears
      return;
    }

    SettleQueue.hold();
    var completed = false;
    try {
      _isPutting = true;
      glitch.emit(LogicValueChanged(newValue, prevValue));
      _isPutting = false;
      completed = true;
    } finally {
      completed ? SettleQueue.release() : SettleQueue.abandon();
    }
  }
}

/// Transforms a proposed wire value into the value that may be stored.
typedef _LogicValueConstraint = LogicValue Function(LogicValue origValue);
