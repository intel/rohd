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

import 'package:rohd/rohd.dart';
import 'package:rohd/src/collections/duplicate_detection_set.dart';
import 'package:rohd/src/collections/traverseable_collection.dart';
import 'package:rohd/src/modules/conditionals/always.dart';
import 'package:rohd/src/modules/conditionals/conditional.dart';
import 'package:rohd/src/utilities/sanitizer.dart';

/// A tracking construct for triggers of [Sequential]s.
class _SequentialTrigger {
  /// The signal for this trigger.
  final Logic signal;

  /// Whether this triggers on a positive edge (`true`) or a negative edge
  /// (`false`).
  final bool isPosedge;

  /// The value of the trigger before the tick.
  LogicValue? preTickValue;

  /// Creates a tracking object for triggers.
  _SequentialTrigger(this.signal, {required this.isPosedge})
      : _edgeCheck = isPosedge ? LogicValue.isPosedge : LogicValue.isNegedge;

  /// The method for checking whether an edge has occurred.
  final bool Function(LogicValue previousValue, LogicValue newValue) _edgeCheck;

  /// The previous value of the signal.
  LogicValue get _previousValue =>
      // if the pre-tick value is null, then it should have the same value as
      // it currently does
      preTickValue ?? signal.value;

  /// Whether this trigger has been triggered.
  bool get isTriggered => isValid && _edgeCheck(_previousValue, signal.value);

  /// Whether this trigger is valid.
  bool get isValid => signal.value.isValid && _previousValue.isValid;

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

  /// A collection of non-trigger inputs that have changed this tick.
  final TraverseableCollection<Logic> _nonTriggeredInputs =
      TraverseableCollection();

  /// Should be called when a trigger has occurred.
  void triggered() {
    _triggerOccurred = true;
    _registerPostTick();
  }

  /// Should be called when a non-trigger has occurred.
  void nonTriggered(Logic input) {
    _nonTriggerOccurred = true;
    _nonTriggeredInputs.add(input);
    _registerPostTick();
  }

  /// Applies [action] to all [nonTriggered] inputs.
  void applyToNonTriggeredInputs(void Function(Logic input) action) {
    _nonTriggeredInputs.forEach(action);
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
    _nonTriggeredInputs.clear();
    _preNonTriggerClearAction = null;
  }
}

/// Handles items together the next time an event of the [Simulator] occurs.
///
/// One listener is shared by every item added before the event, rather than
/// each item listening for the event itself.
abstract class _NextEvent<T> {
  /// The stream of the event, which changes when the [Simulator] is reset.
  Stream<void> get _event;

  /// Called with each item, in the order added, when the event occurs.
  void _handle(T item);

  /// Called with each item if the [Simulator] is reset before the event occurs.
  void _abandon(T item) {}

  /// The items added since the last event, if any.
  List<T>? _waiting;

  /// Has [item] handled the next time the event occurs.
  void add(T item) {
    var waiting = _waiting;
    if (waiting == null) {
      final items = waiting = _waiting = [];

      unawaited(_event.first.then<void>((_) {
        _waiting = null;

        var next = 0;
        void handleRemaining() {
          while (next < items.length) {
            try {
              _handle(items[next++]);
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
        }
      }, onError: (Object error, StackTrace stackTrace) {
        _waiting = null;
        if (error is StateError) {
          // Reset closes the stream before `first` receives an event.
          items.forEach(_abandon);
          return;
        }
        Error.throwWithStackTrace(error, stackTrace);
      }));
    }

    waiting.add(item);
  }
}

/// Clears each tracker once the current tick completes.
class _RaceTrackersAfterTick extends _NextEvent<_SequentialTriggerRaceTracker> {
  @override
  Stream<void> get _event => Simulator.postTick;

  @override
  void _handle(_SequentialTriggerRaceTracker item) => item._clear();
}

/// Executes each block once the clocks are stable in the current tick.
class _ExecutionsWhenClocksStable extends _NextEvent<Sequential> {
  @override
  Stream<void> get _event => Simulator.clkStable;

  @override
  void _handle(Sequential item) {
    try {
      item._execute();
    } finally {
      item._pendingExecute = false;
    }
  }

  @override
  void _abandon(Sequential item) => item._pendingExecute = false;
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
  bool _pendingExecute = false;

  /// A set of drivers whose values in [_inputToPreTickInputValuesMap] need
  /// updating after the tick completes.
  final Set<Logic> _driverInputsPendingPostUpdate = {};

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

      driverInput.glitch.listen((event) {
        if (Simulator.phase != SimulatorPhase.clkStable) {
          // if the change happens not when the clocks are stable, immediately
          // update the map
          final didUpdate = _updateInputToPreTickInputValue(driverInput);

          if (didUpdate && Simulator.phase != SimulatorPhase.outOfTick) {
            _raceTracker.nonTriggered(driverInput);
          }
        } else {
          // if this is during stable clocks, it's probably another flop
          // driving it, so hold onto it for later
          _driverInputsPendingPostUpdate.add(driverInput);
          if (!_pendingPostUpdate) {
            _pendingPostUpdate = true;
            _stableInputsAfterTick.add(this);
          }
        }
      });
    }

    // listen to every clock glitch to see if we need to execute
    for (final trigger in _triggers) {
      trigger.signal.glitch.listen((event) {
        // we want the first previousValue from the first glitch of this tick
        trigger.preTickValue ??= event.previousValue;

        if (Simulator.phase != SimulatorPhase.outOfTick) {
          _raceTracker.triggered();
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
      });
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
    _driverInputsPendingPostUpdate
      ..forEach(_updateInputToPreTickInputValue)
      ..clear();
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
      if (_raceTracker.isInViolation) {
        _raceTracker
          // update affected inputs to have an overridden value of X
          ..applyToNonTriggeredInputs((nti) =>
              _updateInputToPreTickInputValue(nti, overrideValue: LogicValue.x))
          // now, remember to change the values back to safe values after exec
          ..registerPreNonTriggerClearAction(() => _raceTracker
              .applyToNonTriggeredInputs(_updateInputToPreTickInputValue));
      }

      if (allowMultipleAssignments) {
        for (final element in conditionals) {
          // ignore: invalid_use_of_protected_member - special case, always
          element.execute(null, null);
        }
      } else {
        final allDrivenSignals = DuplicateDetectionSet<Logic>();
        for (final element in conditionals) {
          // ignore: invalid_use_of_protected_member - special case, always
          element.execute(allDrivenSignals, null);
        }
        if (allDrivenSignals.hasDuplicates) {
          throw SignalRedrivenException(allDrivenSignals.duplicates);
        }
      }
    }

    // clear out all the pre-tick value of clocks
    for (final trigger in _triggers) {
      trigger.preTickValue = null;
    }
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
