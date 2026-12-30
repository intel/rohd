// Copyright (C) 2021-2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// sequential.dart
// Definition for sequential blocks.
//
// 2024 December
// Author: Max Korbel <max.korbel@intel.com>

import 'dart:async';
import 'dart:collection';

import 'package:meta/meta.dart';
import 'package:rohd/rohd.dart';
import 'package:rohd/src/collections/duplicate_detection_set.dart';
import 'package:rohd/src/modules/conditionals/always.dart';
import 'package:rohd/src/modules/conditionals/conditional.dart';
import 'package:rohd/src/modules/conditionals/execution_plan.dart';
import 'package:rohd/src/signals/signals.dart'
    show
        KernelGate,
        KernelGates,
        KernelTrigger,
        SimulationKernel,
        SimulationWire;
import 'package:rohd/src/utilities/sanitizer.dart';
import 'package:rohd/src/utilities/synchronous_propagator.dart';

/// A tracking construct for triggers of [Sequential]s, which listens to the
/// trigger for changes.
class _SequentialTrigger extends SynchronousSubscription<LogicValueChanged>
    implements KernelGate, KernelTrigger {
  /// The signal for this trigger.
  final Logic signal;

  /// Whether this triggers on a positive edge (`true`) or a negative edge
  /// (`false`).
  final bool isPosedge;

  /// The record [SimulationKernel] keeps for this, once it decides whether the
  /// block executes, or a negative number.
  int _kernel = -1;

  /// The kernel which keeps that record, if one does.
  SimulationKernel? _heldBy;

  /// The value of the trigger before it first changed since its block last
  /// executed, if it has and that still applies.
  LogicValue? get preTickValue {
    final heldBy = _heldBy;
    if (heldBy != null) {
      final preTick = heldBy.preTickOfTrigger(_kernel);
      return preTick < 0
          ? null
          : LogicValue.ofSmallBits(preTick & 1, preTick >> 1, 1);
    }

    return _keptDuring == _untilExecuted ||
            _keptDuring == Simulator.clkStablePhasesStarted
        ? _preTickValue
        : null;
  }

  LogicValue? _preTickValue;

  /// The [Simulator.clkStablePhasesStarted] when [_preTickValue] was kept
  /// without the block being scheduled to execute, so that it applies only
  /// until the clocks are next stable, or [_untilExecuted].
  int _keptDuring = _untilExecuted;

  /// Marks a [_preTickValue] which applies until the block executes.
  static const _untilExecuted = -1;

  /// Keeps [previousValue] as the [preTickValue], unless there is one already,
  /// until the block executes.
  void keepUntilExecuted(LogicValue previousValue) {
    final heldBy = _heldBy;
    if (heldBy != null) {
      heldBy.keepPreTickOfTrigger(
          _kernel, previousValue.smallValueBits, previousValue.smallInvalidBits,
          untilExecuted: true);
      return;
    }

    _preTickValue = preTickValue ?? previousValue;
    _keptDuring = _untilExecuted;
  }

  /// Keeps [previousValue] as the [preTickValue] until the clocks are next
  /// stable, which is when the block would have executed had it been scheduled.
  void keepUntilClocksStable(LogicValue previousValue) {
    final heldBy = _heldBy;
    if (heldBy != null) {
      heldBy.keepPreTickOfTrigger(
          _kernel, previousValue.smallValueBits, previousValue.smallInvalidBits,
          untilExecuted: false);
      return;
    }

    _preTickValue = previousValue;
    _keptDuring = Simulator.clkStablePhasesStarted;
  }

  /// Forgets the [preTickValue], since the block has executed.
  void clearPreTickValue() {
    final heldBy = _heldBy;
    if (heldBy != null) {
      heldBy.clearPreTickOfTrigger(_kernel);
      return;
    }

    _preTickValue = null;
    _keptDuring = _untilExecuted;
  }

  @override
  void describeTo(KernelGates gates) {
    // the kernel decides whether the block executes, for a block with nothing
    // under way which this alone triggers
    final sequential = _sequential;
    final wire = _wire;
    final tracker = sequential._raceTracker;
    if (wire == null ||
        !wire.holdsBits ||
        wire.width != 1 ||
        sequential._triggers.length != 1 ||
        sequential._pendingExecute ||
        tracker._triggerOccurred ||
        tracker._nonTriggerOccurred) {
      return;
    }

    final preTick = preTickValue;
    final plan = sequential._plan;
    _kernel = sequential._kernelTrigger = gates.trigger(
        isPosedge: isPosedge,
        action: sequential.allowMultipleAssignments ? plan : null,
        preTickBits: preTick?.smallValueBits ?? 0,
        preTickInvalidBits: preTick?.smallInvalidBits ?? 0,
        preTickKeptDuring: preTick == null ? null : _keptDuring);
    _heldBy = sequential._triggerKernel = gates.kernel;
  }

  @override
  void executeWithCare() => _sequential._executeScheduled();

  /// Whether a change from [previousValue] to [newValue], both valid, is the
  /// edge this triggers on.
  bool isEdge(LogicValue previousValue, LogicValue newValue) =>
      _edgeCheck(previousValue, newValue);

  /// Creates a tracking object for triggers.
  _SequentialTrigger(this._sequential, this.signal, {required this.isPosedge})
      : _edgeCheck = isPosedge ? LogicValue.isPosedge : LogicValue.isNegedge,
        super.direct();

  /// The block that this triggers.
  final Sequential _sequential;

  /// The wire of [signal], once the block has been built.
  SimulationWire? _wire;

  /// The current value of [signal].
  LogicValue get _value => _wire?.value ?? signal.value;

  @override
  void notify(LogicValueChanged args) =>
      _sequential._triggerChanged(this, args);

  /// The method for checking whether an edge has occurred.
  final bool Function(LogicValue previousValue, LogicValue newValue) _edgeCheck;

  /// The previous value of the signal.
  LogicValue get _previousValue =>
      // if the pre-tick value is null, then it should have the same value as
      // it currently does
      preTickValue ?? _value;

  /// Whether this trigger has been triggered.
  bool get isTriggered => isValid && _edgeCheck(_previousValue, _value);

  /// Whether this trigger is valid.
  bool get isValid => _value.isValid && _previousValue.isValid;

  /// The SystemVerilog keyword for this trigger.
  String get verilogTriggerKeyword => isPosedge ? 'posedge' : 'negedge';

  // Debug-only representation of a private trigger; no public API exposes the
  // trigger object except through exceptions/assertions.
  // coverage:ignore-start
  @override
  String toString() => '@$verilogTriggerKeyword ${signal.name}';
  // coverage:ignore-end
}

/// A tracking construct for potential race conditions between triggers and
/// non-triggers in [Sequential]s.
///
/// In general, if a trigger and non-trigger toggle "simulatneously" during the
/// same time step, then the relevant inputs of the [Sequential] should be
/// treated as [LogicValue.x], since it is unpredictable how those inputs will
/// be sampled.
class _SequentialTriggerRaceTracker {
  /// Tracks whether a trigger has occurred in this timestep.
  bool _triggerOccurred = false;

  /// Tracks whether a non-trigger has occurred in this timestep.
  bool _nonTriggerOccurred = false;

  /// Indicates whether the current timestep has violated the rules for the race
  /// condition.
  bool get isInViolation => _triggerOccurred && _nonTriggerOccurred;

  /// The non-trigger inputs that have changed this tick, each once.
  final List<_SampledInput> _nonTriggeredInputs = [];

  /// Should be called when a trigger has occurred.
  void triggered() {
    _triggerOccurred = true;
    _registerPostTick();
  }

  /// Should be called when a non-trigger has occurred.
  void nonTriggered(_SampledInput input) {
    _nonTriggerOccurred = true;
    if (!input.hasChangedThisTick) {
      input.hasChangedThisTick = true;
      _nonTriggeredInputs.add(input);
    }
    _registerPostTick();
  }

  /// Applies [action] to all [nonTriggered] inputs.
  void applyToNonTriggeredInputs(void Function(Logic input) action) {
    for (final nonTriggeredInput in _nonTriggeredInputs) {
      action(nonTriggeredInput.input);
    }
  }

  /// An action to be taken before clearing [_nonTriggeredInputs].
  void Function()? _preNonTriggerClearAction;

  /// Registers an action to be taken before clearing [_nonTriggeredInputs].
  void registerPreNonTriggerClearAction(void Function() action) {
    _registerPostTick();
    _preNonTriggerClearAction = action;
  }

  /// Whether a post-tick has been registered already for this timestep.
  bool _registeredPostTick = false;

  /// The trackers to clear once the current tick completes.
  static final _afterTick = _RaceTrackersAfterTick();

  /// Registers a post-tick event to clear the flags.
  void _registerPostTick() {
    if (!_registeredPostTick) {
      _registeredPostTick = true;
      _afterTick.add(this);
    }
  }

  /// Forgets what has occurred, ready for the next timestep.
  void _clear() {
    _registeredPostTick = false;
    _triggerOccurred = false;
    _nonTriggerOccurred = false;
    _preNonTriggerClearAction?.call();
    for (final nonTriggeredInput in _nonTriggeredInputs) {
      nonTriggeredInput.hasChangedThisTick = false;
    }
    _nonTriggeredInputs.clear();
    _preNonTriggerClearAction = null;
  }
}

/// Handles items together the next time an event of the [Simulator] occurs.
///
/// One listener is shared by every item added before the event, rather than
/// each item listening for the event itself.
abstract class _NextEvent<T extends Object> {
  /// The stream of the event, which changes when the [Simulator] is reset.
  Stream<void> get _event;

  /// Called with each item, in the order added, when the event occurs.
  void _handle(T item);

  /// Called with each item if the [Simulator] is reset before the event occurs.
  void _abandon(T item) {}

  /// Called once every item has been handled, or abandoned.
  void _done() {}

  /// The items added since the last event, if any.
  _Batch<T>? _waiting;

  /// A batch whose items have been handled, for the next items.
  _Batch<T>? _spare;

  /// Called when a batch starts to wait for the event.
  void _startedWaiting() {}

  /// Called when the event occurs, or never will, before anything is handled
  /// or abandoned.
  void _stoppedWaiting() {}

  /// Has [item] handled the next time the event occurs.
  void add(T item) => (_waiting ?? _wait()).add(item);

  /// Waits for the event, for the items of the batch returned.
  _Batch<T> _wait() {
    final batch = _waiting = _spare ?? _Batch<T>();
    _spare = null;
    _startedWaiting();

    unawaited(_event.first.then<void>((_) {
      _waiting = null;
      _stoppedWaiting();

      var next = 0;
      void handleRemaining() {
        while (next < batch.count) {
          try {
            _handle(batch.items[next++]!);
          } on Exception catch (exception, stackTrace) {
            Simulator.throwException(exception, stackTrace);
          }
        }
      }

      // a failure in one item must not keep the others from being handled
      try {
        handleRemaining();
      } finally {
        handleRemaining();
        batch.clear();
        _spare = batch;
        _done();
      }
    }, onError: (Object error, StackTrace stackTrace) {
      _waiting = null;
      _stoppedWaiting();
      if (error is StateError) {
        // Reset closes the stream before `first` receives an event.
        for (var i = 0; i < batch.count; i++) {
          _abandon(batch.items[i]!);
        }
        batch.clear();
        _done();
        return;
      }
      Error.throwWithStackTrace(error, stackTrace);
    }));

    return batch;
  }
}

/// Items for a [_NextEvent], in a list which keeps its room from one event to
/// the next, but not the items, which it would otherwise keep from ever being
/// forgotten.
final class _Batch<T extends Object> {
  /// The items, of which the first [count] are current.
  final List<T?> items = [];

  /// How many of [items] are current.
  int count = 0;

  /// Forgets the items.
  void clear() {
    items.fillRange(0, count, null);
    count = 0;
  }

  /// Adds [item].
  void add(T item) {
    final count = this.count;
    if (count < items.length) {
      items[count] = item;
    } else {
      items.add(item);
    }
    this.count = count + 1;
  }
}

/// Clears each tracker once the current tick completes.
class _RaceTrackersAfterTick extends _NextEvent<_SequentialTriggerRaceTracker> {
  @override
  Stream<void> get _event => Simulator.postTick;

  @override
  void _handle(_SequentialTriggerRaceTracker item) => item._clear();

  // what has occurred within a tick is of no account once there is no tick
  @override
  void _abandon(_SequentialTriggerRaceTracker item) => item._clear();

  @override
  void _startedWaiting() => SimulationKernel.isEndOfTickAwaited = true;

  @override
  void _stoppedWaiting() => SimulationKernel.isEndOfTickAwaited = false;

  /// Has each tracker added before the current tick completes cleared then,
  /// including one added by a listener for the tick having completed which is
  /// called before this is.
  ///
  /// Otherwise such a tracker would wait for the next tick to complete, and a
  /// change of an input made by such a listener, such as by a test waiting for
  /// an edge of a clock, would be taken to have occurred within the next tick.
  void expectMore() {
    if (_waiting == null) {
      _wait();
    }
  }
}

/// Executes each block once the clocks are stable in the current tick, each
/// of which is either a [Sequential] or the gate of its trigger in
/// [SimulationKernel].
///
/// A kernel is followed by the gates which are its.
class _ExecutionsWhenClocksStable extends _NextEvent<Object> {
  @override
  Stream<void> get _event => Simulator.clkStable;

  /// The kernel of the gates being handled.
  SimulationKernel? _kernel;

  @override
  void _done() {
    _kernel = null;
    _lastAdded = null;
  }

  /// The kernel last added, if nothing has been handled since.
  SimulationKernel? _lastAdded;

  /// Has the block whose trigger is [gate] of [kernel] executed.
  void addTriggered(SimulationKernel kernel, int gate) {
    if (!identical(kernel, _lastAdded) || _waiting == null) {
      add(kernel);
      _lastAdded = kernel;
    }
    add(gate);
  }

  @override
  void _handle(Object item) {
    _lastAdded = null;
    if (item is int) {
      _kernel!.executeTriggered(item);
    } else if (item is SimulationKernel) {
      _kernel = item;
    } else {
      (item as Sequential)._executeScheduled();
    }
  }

  @override
  void _abandon(Object item) {
    _lastAdded = null;
    if (item is int) {
      _kernel!.abandonTriggered(item);
    } else if (item is SimulationKernel) {
      _kernel = item;
    } else {
      (item as Sequential)._pendingExecute = false;
    }
  }
}

/// Samples the inputs of each block which changed while the clocks were
/// stable, once the current tick completes.
class _StableInputsAfterTick extends _NextEvent<Sequential> {
  @override
  Stream<void> get _event => Simulator.postTick;

  @override
  void _handle(Sequential item) {
    item
      .._updatePendingStableInputs()
      .._pendingPostUpdate = false;
  }

  // the tick completes, in effect, when the simulator is reset during it
  @override
  void _abandon(Sequential item) => _handle(item);
}

/// Has each kernel take the samples of inputs which changed while the clocks
/// were stable, once the current tick completes.
class _KernelSamplesAfterTick extends _NextEvent<SimulationKernel> {
  @override
  Stream<void> get _event => Simulator.postTick;

  @override
  void _handle(SimulationKernel item) => item.takePendingSamples();

  @override
  void _abandon(SimulationKernel item) => item.takePendingSamples();
}

/// An input of a [Sequential] which is not a trigger, with the value sampled
/// from it for use on the next edge, which listens to it for changes.
class _SampledInput extends SynchronousSubscription<LogicValueChanged>
    implements KernelGate {
  /// The block that [input] is an input of.
  final Sequential _sequential;

  /// The input which is sampled.
  final Logic input;

  /// The wire of [input], once the block has been built.
  SimulationWire? _wire;

  /// The value last sampled from [input].
  final SampledDriverValue sample;

  /// Whether [input] has changed while clocks were stable, so that [sample]
  /// is to be updated once the tick completes.
  bool isPending = false;

  /// Whether [input] has changed in the current tick while the clocks were not
  /// stable, which the race tracker of its block has noted.
  bool hasChangedThisTick = false;

  _SampledInput(this._sequential, this.input, this.sample) : super.direct();

  @override
  void describeTo(KernelGates gates) {
    // the kernel keeps the sample, and takes it when the input changes while
    // the clocks are stable, which is when nothing else needs to be done
    final wire = _wire;
    final sampled = sample.value;
    if (wire == null || sampled.width != wire.width || isPending) {
      return;
    }

    if (wire.holdsBits) {
      sample.holdInKernel(
          gates.kernel,
          gates.sample(
              bits: sampled.smallValueBits,
              invalidBits: sampled.smallInvalidBits),
          wire.width);
    } else {
      final held = gates.sampleWide(sampled);
      if (held >= 0) {
        sample.holdWide(gates.kernel, held, wire.width);
      }
    }
  }

  /// The current value of [input].
  LogicValue get value => _wire?.value ?? input.value;

  /// Samples the current value of [input].
  void sampleNow() {
    final wire = _wire;
    if (wire != null) {
      sample.sample(wire);
    } else {
      sample.value = input.value;
    }
  }

  @override
  void notify(LogicValueChanged args) => _sequential._inputChanged(this);
}

/// Represents a block of sequential logic.
///
/// This is similar to an `always_ff` block in SystemVerilog. Edge triggered by
/// either one trigger or multiple with [Sequential.multi].
class Sequential extends Always {
  /// The input edge triggers used in this block.
  final List<_SequentialTrigger> _triggers = [];

  /// Returns the edge polarity for each trigger input port.
  ///
  /// Each entry pairs the trigger input port name with whether the trigger
  /// fires on a positive edge (`true`) or negative edge (`false`).
  List<({String portName, bool isPosedge})> get triggerEdges => _triggers
      .map((t) => (portName: t.signal.name, isPosedge: t.isPosedge))
      .toList();

  /// When `false`, an [SignalRedrivenException] will be thrown during
  /// simulation if the same signal is driven multiple times within this
  /// [Sequential].
  final bool allowMultipleAssignments;

  /// Indicates whether provided `reset` signals should be treated as an async
  /// reset. If no `reset` is provided, this will have no effect.
  final bool asyncReset;

  /// Constructs a [Sequential] single-triggered by the positive edge of [clk].
  ///
  /// If `reset` is provided, then all signals driven by this block will be
  /// conditionally reset when the signal is high. The default reset value is to
  /// `0`, but if `resetValues` is provided then the corresponding value
  /// associated with the driven signal will be set to that value instead upon
  /// reset. If a signal is in `resetValues` but not driven by any other
  /// [Conditional] in this block, it will be driven to the specified reset
  /// value.
  ///
  /// If [asyncReset] is true, the [reset] signal (if provided) will be treated
  /// as an async reset. If [asyncReset] is false, the reset signal will be
  /// treated as synchronous.
  ///
  /// An async reset with a non-constant [resetValues] driver can infer
  /// independently timed async set and clear pins in synthesis. Prefer a
  /// constant async reset value followed by a synchronous load. ROHD logs a
  /// warning when it detects this combination.
  Sequential(
    Logic clk,
    List<Conditional> conditionals, {
    Logic? reset,
    Map<Logic, dynamic>? resetValues,
    bool asyncReset = false,
    bool allowMultipleAssignments = true,
    String name = 'sequential',
  }) : this.multi(
          [clk],
          conditionals,
          name: name,
          reset: reset,
          asyncReset: asyncReset,
          resetValues: resetValues,
          allowMultipleAssignments: allowMultipleAssignments,
        );

  /// Constructs a [Sequential] multi-triggered by any of [posedgeTriggers] and
  /// [negedgeTriggers] (on positive and negative edges, respectively).
  ///
  /// If [reset] is provided, then all signals driven by this block will be
  /// conditionally reset when the signal is high. The default reset value is to
  /// `0`, but if [resetValues] is provided then the corresponding value
  /// associated with the driven signal will be set to that value instead upon
  /// reset. If a signal is in [resetValues] but not driven by any other
  /// [Conditional] in this block, it will be driven to the specified reset
  /// value.
  ///
  /// If [asyncReset] is true, the [reset] signal (if provided) will be treated
  /// as an async reset. If [asyncReset] is false, the reset signal will be
  /// treated as synchronous.
  ///
  /// An async reset with a non-constant [resetValues] driver can infer
  /// independently timed async set and clear pins in synthesis. Prefer a
  /// constant async reset value followed by a synchronous load. ROHD logs a
  /// warning when it detects this combination.
  ///
  /// If a trigger signal is sampled within the `conditionals`, the value will
  /// be the "new" value of that trigger, as opposed to the "old" value as with
  /// other non-trigger signals. This is meant to help model how an asynchronous
  /// trigger (e.g. async reset) could affect the behavior of the sequential
  /// elements implied. One must be careful to describe logic which is
  /// synthesizable. The [Sequential] will attempt to drive `X` in scenarios it
  /// can detect may not simulate and synthesize the same way, but it cannot
  /// guarantee it. If both a trigger and an input that is not a trigger glitch
  /// simultaneously during the phases of the [Simulator], then applicable
  /// inputs will be treated as [LogicValue.x] since it is unpredictable which
  /// value would be sampled.
  Sequential.multi(
    List<Logic> posedgeTriggers,
    super._conditionals, {
    Logic? reset,
    Map<Logic, dynamic>? resetValues,
    this.asyncReset = false,
    super.name = 'sequential',
    this.allowMultipleAssignments = true,
    List<Logic> negedgeTriggers = const [],
  }) : super(reset: reset, resetValues: resetValues) {
    _warnOnDynamicAsyncResetValues(reset, resetValues);

    _registerInputTriggers([
      ...posedgeTriggers,
      if (reset != null && asyncReset) reset,
    ], isPosedge: true);
    _registerInputTriggers(negedgeTriggers, isPosedge: false);

    if (_triggers.isEmpty) {
      throw IllegalConfigurationException('Must provide at least one trigger.');
    }

    _setup();
  }

  /// Warns when an async reset uses a dynamically driven reset value.
  void _warnOnDynamicAsyncResetValues(
    Logic? reset,
    Map<Logic, dynamic>? resetValues,
  ) {
    if (!asyncReset || reset == null || resetValues == null) {
      return;
    }

    final dynamicReceivers = [
      for (final entry in resetValues.entries)
        if (!_isConstantResetValue(entry.value)) entry.key,
    ];
    if (dynamicReceivers.isEmpty) {
      return;
    }

    Simulator.logger.warning(
      'Sequential "$name" uses asyncReset with non-constant resetValues for '
      '${dynamicReceivers.map((receiver) => receiver.name).join(', ')}. '
      'This can infer independently timed async set and clear pins. Prefer a '
      'constant async reset value followed by a synchronous load.',
    );
  }

  /// Returns whether [value] resolves entirely to compile-time constants.
  static bool _isConstantResetValue(dynamic value) {
    if (value is LogicStructure) {
      return value.leafElements.every(_isConstantLogic);
    }
    return value is! Logic || _isConstantLogic(value);
  }

  /// Returns whether [logic] is a [Const] or a connected alias of one.
  static bool _isConstantLogic(Logic logic) {
    final visited = <Logic>{};
    while (visited.add(logic)) {
      if (logic is Const) {
        return true;
      }

      final source = logic.srcConnection;
      if (source == null) {
        return false;
      }
      logic = source;
    }
    return false;
  }

  /// Registers either positive or negative edge trigger inputs for
  /// [providedTriggers] based on [isPosedge].
  void _registerInputTriggers(List<Logic> providedTriggers,
      {required bool isPosedge}) {
    for (var i = 0; i < providedTriggers.length; i++) {
      final trigger = providedTriggers[i];
      if (trigger.width != 1) {
        throw Exception('Each clk or trigger must be 1 bit, but saw $trigger.');
      }

      _driverInputsThatAreTriggers.addAll(driverInputs(trigger));

      _triggers.add(_SequentialTrigger(
          this,
          addInput(
              portUniquifier.getUniqueName(
                  initialName: Sanitizer.sanitizeSV(
                      Naming.unpreferredName('trigger${i}_${trigger.name}'))),
              trigger),
          isPosedge: isPosedge));
    }
  }

  /// A map from input [Logic]s to the values that should be used for
  /// computations on the edge.
  final Map<Logic, SampledDriverValue> _inputToPreTickInputValuesMap =
      HashMap<Logic, SampledDriverValue>();

  /// Keeps track of whether the clock has glitched and an [_execute] is
  /// necessary.
  bool get _pendingExecute => _kernelTrigger >= 0
      ? _triggerKernel!.isExecutePending(_kernelTrigger)
      : _isExecutePendingHere;
  set _pendingExecute(bool isPending) {
    if (_kernelTrigger >= 0) {
      _triggerKernel!.setExecutePending(_kernelTrigger, isPending: isPending);
    } else {
      _isExecutePendingHere = isPending;
    }
  }

  bool _isExecutePendingHere = false;

  /// The record [_triggerKernel] keeps for the only trigger of this, once it
  /// decides whether this executes, or a negative number.
  int _kernelTrigger = -1;

  /// The kernel which decides whether this executes, if one does.
  SimulationKernel? _triggerKernel;

  /// Notes that a trigger has changed within the current tick.
  void _noteTriggered() {
    if (_kernelTrigger >= 0) {
      _triggerKernel!.noteTriggered(_kernelTrigger);
      _SequentialTriggerRaceTracker._afterTick.expectMore();
    } else {
      _raceTracker.triggered();
    }
  }

  /// Whether a trigger and another input have both changed within the current
  /// tick, so that how the input is sampled is unpredictable.
  bool get _isInRaceViolation => _kernelTrigger >= 0
      ? _raceTracker._nonTriggerOccurred &&
          _triggerKernel!.hasTriggeredThisTick(_kernelTrigger)
      : _raceTracker.isInViolation;

  /// Executes this, which was scheduled to once the clocks are stable.
  void _executeScheduled() {
    try {
      _execute();
    } finally {
      _pendingExecute = false;
    }
  }

  /// The inputs whose samples in [_inputToPreTickInputValuesMap] need updating
  /// after the tick completes, in the order they changed.
  final List<_SampledInput> _inputsPendingPostUpdate = [];

  /// Keeps track of whether values need to be updated post-tick.
  bool _pendingPostUpdate = false;

  /// All [input]s which are also triggers.
  final Set<Logic> _driverInputsThatAreTriggers = {};

  /// Updates the [_inputToPreTickInputValuesMap], if appropriate.
  ///
  /// Returns `true` only if the map was updated.  If `false`, then the input
  /// was a trigger.
  bool _updateInputToPreTickInputValue(Logic driverInput,
      {LogicValue? overrideValue}) {
    if (_driverInputsThatAreTriggers.contains(driverInput)) {
      // triggers should be sampled at the new value, not the previous value
      return false;
    }

    final value = overrideValue ?? driverInput.value;
    final sample = _inputToPreTickInputValuesMap[driverInput];
    if (sample == null) {
      _inputToPreTickInputValuesMap[driverInput] = SampledDriverValue(value);
    } else {
      sample.value = value;
    }
    return true;
  }

  /// A tracking construct for potential race conditions between triggers and
  /// non-triggers.
  final _SequentialTriggerRaceTracker _raceTracker =
      _SequentialTriggerRaceTracker();

  /// What executing the conditionals of this does, once it has been built.
  ExecutionPlan? _plan;

  /// Performs setup steps for custom functional behavior of this block.
  void _setup() {
    // one time is enough, it's a final map
    for (final element in conditionals) {
      element.updateOverrideMap(_inputToPreTickInputValuesMap);
    }

    // listen to every input of this `Sequential` for changes
    for (final driverInput in registeredDriverInputs) {
      // pre-fill the _inputToPreTickInputValuesMap so that nothing ever
      // uses values directly
      _updateInputToPreTickInputValue(driverInput);

      final sample = _inputToPreTickInputValuesMap[driverInput];
      if (sample == null) {
        // triggers are sampled at their new value, so are not held here
        continue;
      }

      // kept with the listener so that a change needs no lookup
      final sampled = _SampledInput(this, driverInput, sample);
      _sampledInputs.add(sampled);
      driverInput.glitch.subscribe(sampled);
    }

    // listen to every clock glitch to see if we need to execute
    for (final trigger in _triggers) {
      trigger.signal.glitch.subscribe(trigger);
    }
  }

  /// The non-trigger inputs, each listened to for changes.
  final List<_SampledInput> _sampledInputs = [];

  @override
  @internal
  void bindSimulation() {
    super.bindSimulation();

    for (final trigger in _triggers) {
      trigger._wire = trigger.signal.simulationWire;
    }
    for (final sampled in _sampledInputs) {
      sampled._wire = sampled.input.simulationWire;
      SimulationKernel.pend(sampled);
    }
    SimulationKernel.onSamplePending ??= _kernelSamplesAfterTick.add;
    SimulationKernel.onTriggered ??= _executeWhenClocksStable.addTriggered;
    SimulationKernel.onTriggerChangedInTick ??=
        _SequentialTriggerRaceTracker._afterTick.expectMore;

    final builder = ExecutionPlanBuilder();
    for (final conditional in conditionals) {
      conditional.compileInto(builder);
    }
    _plan = builder.toPlan();

    // after the plan, which the kernel may run for a trigger
    _triggers.forEach(SimulationKernel.pend);
  }

  /// Has the kernel take its pending samples once the current tick completes.
  static final _kernelSamplesAfterTick = _KernelSamplesAfterTick();

  /// Handles a change of the non-trigger input of [sampled].
  void _inputChanged(_SampledInput sampled) {
    if (Simulator.phase != SimulatorPhase.clkStable) {
      // if the change happens not when the clocks are stable, immediately
      // update the sample
      sampled.sampleNow();

      if (Simulator.phase != SimulatorPhase.outOfTick) {
        _raceTracker.nonTriggered(sampled);
        if (_kernelTrigger >= 0) {
          _triggerKernel!.noteNonTriggered(_kernelTrigger);
        }
      }
    } else if (!sampled.isPending) {
      // if this is during stable clocks, it's probably another flop
      // driving it, so hold onto it for later
      sampled.isPending = true;
      _inputsPendingPostUpdate.add(sampled);
      if (!_pendingPostUpdate) {
        _pendingPostUpdate = true;
        _stableInputsAfterTick.add(this);
      }
    }
  }

  /// Handles [event], a change of [trigger].
  void _triggerChanged(_SequentialTrigger trigger, LogicValueChanged event) {
    if (_hasNothingToExecuteFor(trigger, event)) {
      // only remember where the trigger started, in case it changes again
      trigger.keepUntilClocksStable(event.previousValue);
      if (Simulator.phase != SimulatorPhase.outOfTick) {
        _SequentialTriggerRaceTracker._afterTick.expectMore();
      }
      return;
    }

    // we want the first previousValue from the first glitch of this tick
    trigger.keepUntilExecuted(event.previousValue);

    if (Simulator.phase != SimulatorPhase.outOfTick) {
      _noteTriggered();
    }

    if (Simulator.phase == SimulatorPhase.clkStable) {
      // A Sequential output can directly clock another Sequential. Queue
      // execution after the producer completes so all of its output
      // assignments, including reset changes, are visible to the child.
      if (!_pendingExecute) {
        _pendingExecute = true;
        Simulator.registerClkStableAction(() {
          try {
            _updatePendingStableInputs();
            _execute();
          } finally {
            _pendingExecute = false;
          }
        });
      }
    } else if (!_pendingExecute) {
      _pendingExecute = true;
      _executeWhenClocksStable.add(this);
    }
  }

  /// The blocks to execute once the clocks are stable in the current tick.
  static final _executeWhenClocksStable = _ExecutionsWhenClocksStable();

  /// The blocks whose inputs changed while the clocks were stable, to sample
  /// once the current tick completes.
  static final _stableInputsAfterTick = _StableInputsAfterTick();

  /// Samples inputs updated by a producer during the current clock-stable
  /// phase before this block runs from that producer's derived clock edge.
  void _updatePendingStableInputs() {
    for (final sampled in _inputsPendingPostUpdate) {
      sampled
        ..isPending = false
        ..sampleNow();
    }
    _inputsPendingPostUpdate.clear();

    // those whose samples the kernel keeps are pending there
    for (final sampled in _sampledInputs) {
      final sample = sampled.sample;
      final held =
          sample.wideSample >= 0 ? sample.wideSample : sample.kernelSample;
      if (held >= 0) {
        sample.heldBy!.takeSampleIfPending(held);
      }
    }
  }

  /// Drives [LogicValue.x] on all outputs of this [Sequential].
  void _driveX() {
    for (final receiverOutput in assignedReceiverToOutputMap.values) {
      receiverOutput.put(LogicValue.x);
    }
  }

  void _execute() {
    var anyTriggered = false;
    var anyTriggerInvalid = false;
    for (final trigger in _triggers) {
      if (!trigger.isValid) {
        anyTriggerInvalid = true;
      } else if (trigger.isTriggered) {
        anyTriggered = true;
      }
    }

    if (anyTriggerInvalid) {
      _driveX();
    } else if (anyTriggered) {
      if (_isInRaceViolation) {
        _raceTracker
          // update affected inputs to have an overridden value of X
          ..applyToNonTriggeredInputs((nti) =>
              _updateInputToPreTickInputValue(nti, overrideValue: LogicValue.x))
          // now, remember to change the values back to safe values after exec
          ..registerPreNonTriggerClearAction(() => _raceTracker
              .applyToNonTriggeredInputs(_updateInputToPreTickInputValue));
      }

      final plan = _plan;
      if (allowMultipleAssignments) {
        if (plan != null) {
          plan.run(null, null, 0);
        } else {
          // indexed, since this runs too often to make an iterator each time
          final toExecute = conditionalsToExecute;
          for (var i = 0; i < toExecute.length; i++) {
            // ignore: invalid_use_of_protected_member - special case, always
            toExecute[i].execute(null, null);
          }
        }
      } else {
        final allDrivenSignals = DuplicateDetectionSet<Logic>();
        if (plan != null) {
          plan.run(allDrivenSignals, null, 0);
        } else {
          final toExecute = conditionalsToExecute;
          for (var i = 0; i < toExecute.length; i++) {
            // ignore: invalid_use_of_protected_member - special case, always
            toExecute[i].execute(allDrivenSignals, null);
          }
        }
        if (allDrivenSignals.hasDuplicates) {
          throw SignalRedrivenException(allDrivenSignals.duplicates);
        }
      }
    }

    // clear out all the pre-tick value of clocks
    for (final trigger in _triggers) {
      trigger.clearPreTickValue();
    }
  }

  /// Whether executing this block in response to [change] of [trigger] would
  /// do nothing, so that it need not be scheduled.
  ///
  /// That is so for a change which is not the edge [trigger] responds to, such
  /// as the falling edge of a clock, provided that every trigger is valid and
  /// none has changed since the block last executed.
  bool _hasNothingToExecuteFor(
      _SequentialTrigger trigger, LogicValueChanged change) {
    if (_pendingExecute || Simulator.phase == SimulatorPhase.clkStable) {
      // already scheduled, or about to execute within this phase
      return false;
    }

    final previousValue = change.previousValue;
    final newValue = change.newValue;
    if (!newValue.isValid ||
        !previousValue.isValid ||
        trigger.isEdge(previousValue, newValue)) {
      return false;
    }

    for (var i = 0; i < _triggers.length; i++) {
      final other = _triggers[i];
      if (other.preTickValue != null || !other._value.isValid) {
        return false;
      }
    }

    return true;
  }

  @override
  String alwaysVerilogStatement(Map<String, String> inputs) {
    final svTriggers = _triggers
        .map((trigger) =>
            '${trigger.verilogTriggerKeyword} ${inputs[trigger.signal.name]}')
        .join(' or ');
    return 'always_ff @($svTriggers)';
  }

  @override
  String assignOperator() => '<=';
}
