// Copyright (C) 2021-2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// conditional.dart
// Definition for conditionallly executed hardware constructs
//
// 2021 May 7
// Author: Max Korbel <max.korbel@intel.com>

import 'package:meta/meta.dart';
import 'package:rohd/rohd.dart';
import 'package:rohd/src/modules/conditionals/always.dart';
import 'package:rohd/src/modules/conditionals/execution_plan.dart';
import 'package:rohd/src/modules/conditionals/ssa.dart';
import 'package:rohd/src/signals/signals.dart'
    show SimulationKernel, SimulationWire, WideSignals;

/// A value of a [Conditional]'s driver input sampled by its block, such as a
/// [Sequential]'s value from before a clock edge, used in place of the
/// input's current value.
@internal
final class SampledDriverValue {
  /// The sampled value, if there is an object for it, which there is unless
  /// [holdsBits].
  LogicValue? _value;

  /// The width of the value if it is held as bits, or -1.
  int _width = -1;

  /// Where [heldBy] holds the value, or a negative number if it is held here,
  /// or by [WideSignals].
  int _kernel = -1;

  /// The kernel which holds the value, if one does.
  SimulationKernel? get heldBy => _heldBy;
  SimulationKernel? _heldBy;

  int _bits = 0;
  int _invalidBits = 0;

  /// Where [WideSignals] holds the value, which is then of [_width] bits, more
  /// than 64, or a negative number if it does not.
  int _wide = -1;

  /// Which change of the value held by [WideSignals] [_value] is of.
  int _madeAt = -1;

  /// If [holdsBits], a bit set for each bit of the value which is `1` or `z`.
  int get bits => _kernel >= 0 ? _heldBy!.bitsOf(_kernel) : _bits;

  /// If [holdsBits], a bit set for each bit of the value which is `x` or `z`.
  int get invalidBits =>
      _kernel >= 0 ? _heldBy!.invalidBitsOf(_kernel) : _invalidBits;

  /// Creates a sample holding [value].
  SampledDriverValue(LogicValue value) : _value = value;

  /// The sampled value.
  LogicValue get value {
    if (_wide >= 0) {
      // the object last made is only the value if it has not changed since
      final version = WideSignals.versionOf(_heldBy!, _wide);
      final made = _value;
      if (made != null && _madeAt == version) {
        return made;
      }
      _madeAt = version;
      return _value = WideSignals.valueOf(_heldBy!, _wide, _width);
    }

    if (_kernel < 0) {
      return _value ??= LogicValue.ofSmallBits(_bits, _invalidBits, _width);
    }

    // the object last made is only the value if the bits are still the same
    final bits = _heldBy!.bitsOf(_kernel);
    final invalidBits = _heldBy!.invalidBitsOf(_kernel);
    final made = _value;
    return made != null &&
            made.smallValueBits == bits &&
            made.smallInvalidBits == invalidBits
        ? made
        : _value = LogicValue.ofSmallBits(bits, invalidBits, _width);
  }

  set value(LogicValue value) {
    if (_kernel >= 0 || _wide >= 0) {
      // a value of another width, as an unknown value is given, is filled out
      // as it would be when driven onto a signal of this width
      final ofWidth =
          value.width == _width ? value : LogicValue.of(value, width: _width);
      if (_wide >= 0) {
        WideSignals.setSample(_heldBy!, _wide, ofWidth);
      } else {
        _heldBy!.setSample(
            _kernel, ofWidth.smallValueBits, ofWidth.smallInvalidBits);
      }
      return;
    }

    _value = value;
    _width = -1;
  }

  /// Whether the value is held as [bits] and [invalidBits].
  bool get holdsBits => _width >= 0 && _wide < 0;

  /// The value, if there is an object for it.
  LogicValue? get valueIfMade => _kernel >= 0 || _wide >= 0 ? null : _value;

  /// Where [SimulationKernel] holds the value, or a negative number if it is
  /// held here, or by [WideSignals].
  int get kernelSample => _kernel;

  /// Where [WideSignals] holds the value, or a negative number if it does not.
  int get wideSample => _wide;

  /// Has the value, which is of [width] bits, held by [kernel] at [sample]
  /// from now on.
  void holdInKernel(SimulationKernel kernel, int sample, int width) {
    _heldBy = kernel;
    _kernel = sample;
    _width = width;
  }

  /// Has the value, which is of [width] bits, more than 64, held by
  /// [WideSignals] for [kernel] at [sample] from now on.
  void holdWide(SimulationKernel kernel, int sample, int width) {
    _heldBy = kernel;
    _wide = sample;
    _width = width;
    _value = null;
  }

  /// Samples the current value of [wire].
  void sample(SimulationWire wire) {
    if (_wide >= 0) {
      WideSignals.sampleFrom(_heldBy!, _wide, wire);
    } else if (_kernel >= 0) {
      _heldBy!.setSample(_kernel, wire.bits, wire.invalidBits);
    } else if (wire.holdsBits) {
      _bits = wire.bits;
      _invalidBits = wire.invalidBits;
      _width = wire.width;
      _value = wire.valueIfMade;
    } else {
      value = wire.value;
    }
  }
}

/// Reads a [Conditional]'s driver: the [input] port it is connected through,
/// or its sampled value when its block samples it.
@internal
final class DriverValueReader {
  /// The input port of the driver.
  final Logic input;

  final SampledDriverValue? _sample;

  /// The wire of [input], if it is read directly rather than through [input].
  final SimulationWire? _wire;

  /// Creates a reader of [input], which reads [_sample] if there is one.
  ///
  /// If [direct], which requires the design to be complete, the value is read
  /// from the wire of [input] without going through [input] each time.
  DriverValueReader(this.input, this._sample, {bool direct = false})
      : _wire = direct && _sample == null ? input.simulationWire : null;

  /// The sample read, if there is one.
  SampledDriverValue? get sample => _sample;

  /// The wire read directly, if it is.
  SimulationWire? get wire => _wire;

  /// The value of the driver to use for execution.
  LogicValue get value {
    final sample = _sample;
    if (sample != null) {
      return sample.value;
    }

    final wire = _wire;
    return wire != null ? wire.value : input.value;
  }
}

/// Represents an some logical assignments or actions that will only happen
/// under certain conditions.
abstract class Conditional {
  /// A [Map] from receiver [Logic] signals passed into this [Conditional] to
  /// the appropriate output logic port.
  late Map<Logic, Logic> _assignedReceiverToOutputMap;

  /// A [Map] from driver [Logic] signals passed into this [Conditional] to
  /// the appropriate input logic port.
  late Map<Logic, Logic> _assignedDriverToInputMap;

  /// Input ports specific to this [Conditional] that take precedence over
  /// [_assignedDriverToInputMap], when a driver's type-paired port differs.
  ///
  /// Kept separately so the shared map is not copied for each such
  /// [Conditional].
  Map<Logic, Logic>? _driverInputOverrides;

  /// Sampled values used in place of the values of driver input [Logic]s of
  /// this [Conditional].
  ///
  /// This is used for things like [Sequential]'s pre-tick values.
  Map<Logic, SampledDriverValue> _driverValueOverrideMap = const {};

  /// The [Conditional] that contains this [Conditional], if there is one.
  ///
  /// This is only initialized after it's been included inside an [Always].
  late final Conditional? _parentConditional;

  /// The [Always] parent of this [Conditional], if there is one.
  ///
  /// This is only initialized after it's been included inside an [Always].
  late final Always _parentAlways;

  /// A string representing the hierarchical path to this [Conditional],
  /// including the module path to the [_parentAlways] and the names of
  /// [Conditional]s within that [Always] down to `this` one.
  ///
  /// If this [Conditional] is not yet registered within an [Always], or if the
  /// [_parentAlways] has not yet been built, this will only include the runtime
  /// type of this [Conditional].
  @protected
  @internal
  String get hierarchyString => [
        if (_isRegistered && _parentAlways.hasBuilt)
          _parentConditional?.hierarchyString ?? _parentAlways.hierarchicalName,
        runtimeType
      ].join('.');

  /// Indicates whether [updateRegistration] has been called on this
  /// [Conditional] already.
  bool _isRegistered = false;

  /// Updates registration information for the [Conditional], passed down from
  /// the parent [Always] or [Conditional].
  ///
  /// Updates the values of [_assignedReceiverToOutputMap] and
  /// [_assignedDriverToInputMap] and passes them down to all sub-[Conditional]s
  /// as well.
  @internal
  void updateRegistration({
    required Map<Logic, Logic> assignedReceiverToOutputMap,
    required Map<Logic, Logic> assignedDriverToInputMap,
    required Conditional? parentConditional,
    required Always parentAlways,
  }) {
    if (_isRegistered) {
      throw InvalidConditionalException('Conditional $this is already included'
          ' as part of another block: $hierarchyString');
    }

    _assignedReceiverToOutputMap = assignedReceiverToOutputMap;
    _assignedDriverToInputMap = assignedDriverToInputMap;
    _parentConditional = parentConditional;
    _parentAlways = parentAlways;
    for (final entry in portTypePairs.entries) {
      final port = parentAlways.registerTypePairedInput(
          entry.key, registeredPort(entry.value), this);
      if (port != _assignedDriverToInputMap[entry.key]) {
        (_driverInputOverrides ??= {})[entry.key] = port;
      }
    }
    for (final conditional in conditionals) {
      conditional.updateRegistration(
        assignedReceiverToOutputMap: assignedReceiverToOutputMap,
        assignedDriverToInputMap: assignedDriverToInputMap,
        parentConditional: this,
        parentAlways: parentAlways,
      );
    }

    _isRegistered = true;
  }

  /// Updates the value of [_driverValueOverrideMap] and passes it down to all
  /// sub-[Conditional]s as well.
  @internal
  void updateOverrideMap(
      Map<Logic, SampledDriverValue> driverValueOverrideMap) {
    // this is for always_ff pre-tick values
    _driverValueOverrideMap = driverValueOverrideMap;
    resetDriverReaders();
    for (final conditional in conditionals) {
      conditional.updateOverrideMap(driverValueOverrideMap);
    }
  }

  /// Discards [DriverValueReader]s cached by this [Conditional], because how
  /// its drivers are read has changed.
  @protected
  @internal
  void resetDriverReaders() {}

  /// Gets the value that should be used for execution for the input port
  /// associated with [driver].
  @protected
  LogicValue driverValue(Logic driver) {
    final input = driverInput(driver);
    return _driverValueOverrideMap[input]?.value ?? input.value;
  }

  /// Gets a [DriverValueReader] of [driver], which a [Conditional] can keep to
  /// read the value that [driverValue] would return without looking it up.
  ///
  /// Readers must be discarded in [resetDriverReaders].
  @protected
  @internal
  DriverValueReader driverReader(Logic driver) {
    final input = driverInput(driver);
    return DriverValueReader(input, _driverValueOverrideMap[input],
        direct: _isRegistered && _parentAlways.hasBuilt);
  }

  /// Called when the block that this is in has been built, at which point the
  /// design is complete, to hold what executing this needs directly rather
  /// than reaching it through signals on every execution.
  @internal
  void bindSimulation() {
    // readers made from now on read their wires directly
    resetDriverReaders();
    for (final conditional in conditionals) {
      conditional.bindSimulation();
    }
  }

  /// Adds what executing this does to [builder], once the block this is in
  /// has been built.
  ///
  /// By default, the plan executes this as usual.
  @internal
  void compileInto(ExecutionPlanBuilder builder) => builder.execute(this);

  /// Gets the input port associated with [driver].
  @protected
  Logic driverInput(Logic driver) =>
      _driverInputOverrides?[driver] ?? _assignedDriverToInputMap[driver]!;

  /// Gets the output port associated with [receiver].
  @protected
  Logic receiverOutput(Logic receiver) =>
      _assignedReceiverToOutputMap[receiver]!;

  /// Gets the port registered for [driverOrReceiver] by the enclosing block.
  @internal
  Logic registeredPort(Logic driverOrReceiver) {
    final port = _driverInputOverrides?[driverOrReceiver] ??
        _assignedDriverToInputMap[driverOrReceiver] ??
        _assignedReceiverToOutputMap[driverOrReceiver];
    if (port == null) {
      throw StateError(
          'Logic $driverOrReceiver is not registered in this Conditional.');
    }
    return port;
  }

  /// Executes the functionality of this [Conditional] and
  /// populates [drivenSignals] with all [Logic]s that were driven
  /// during execution.
  ///
  /// The [drivenSignals] are used by the caller to determine if signals
  /// were driven an appropriate number of times.
  ///
  /// The [guard] function should be called on drivers *prior* to any execution
  /// which consumes the current value of those drivers.  It is used to check
  /// that signals are not "written after read", for example.
  @protected
  void execute(Set<Logic>? drivenSignals, void Function(Logic toGuard)? guard);

  /// The same as [receivers], but uncached for situations where the list of
  /// [conditionals] may still be modified or to compute the cached result
  /// for [receivers] itself.
  @visibleForOverriding
  @protected
  List<Logic> calculateReceivers();

  /// Lists *all* receivers, recursively including all sub-[Conditional]s
  /// receivers.
  List<Logic> get receivers;

  /// Lists *all* drivers, recursively including all sub-[Conditional]s drivers.
  List<Logic> get drivers;

  /// Lists of *all* [Conditional]s directly contained within this [Conditional]
  /// (not including itself).
  ///
  /// Does *not* recursively call down through sub-[Conditional]s.
  List<Conditional> get conditionals;

  /// Type references for this conditional's own input uses.
  ///
  /// Child [conditionals] register their pairs independently with the enclosing
  /// [Combinational] or [Sequential], preserving distinct uses of one driver.
  ///
  /// NOTE: This is for internal usage only, and the API will not be guaranteed
  /// to be stable.
  @internal
  Map<Logic, Logic> get portTypePairs => const {};

  /// Whether synthesis should apply [reference]'s resolved type to this use.
  ///
  /// A null [constantValue] indicates a non-constant input.
  /// May throw if [constantValue] is invalid for the paired type in this use.
  @internal
  bool shouldPropagateType(Logic reference, LogicValue? constantValue) => true;

  /// Returns a [String] of SystemVerilog to be used in generated output.
  ///
  /// The [indent] is used for pretty-printing, and should generally be
  /// incremented for sub-[Conditional]s. The [inputsNameMap] and
  /// [outputsNameMap] are a mapping from port names to SystemVerilog variable
  /// names for inputs and outputs, respectively.  The [assignOperator] is the
  /// SystemVerilog operator that should be used for any assignments within
  /// this [Conditional].
  String verilogContents(int indent, Map<String, String> inputsNameMap,
      Map<String, String> outputsNameMap, String assignOperator);

  /// Calculates an amount of padding to provide at the beginning of each new
  /// line based on [indent].
  static String calcPadding(int indent) => List.filled(indent, '  ').join();

  /// Connects [driver] to drive all appropriate SSA nodes based on [mappings]
  /// which match the provided [context].
  @protected
  static void connectSsaDriverFromMappings(
      Logic driver, Map<Logic, Logic> mappings,
      {required int context}) {
    final ssaDrivers = Conditional._findSsaDriversFrom(driver, context);

    // take all the "current" names for these signals
    for (final ssaDriver in ssaDrivers) {
      final reference = SsaLogic.referenceOf(ssaDriver, context: context);
      if (!mappings.containsKey(reference)) {
        throw UninitializedSignalException(reference.name);
      }

      // if these are already connected, just skip it, we're fine already
      if (ssaDriver.srcConnection != null &&
          ssaDriver.srcConnection == mappings[reference]!) {
        continue;
      }

      // if these are the same signal, also just skip it
      if (ssaDriver == mappings[reference]!) {
        continue;
      }

      // if at this point there's still a srcConnection, then something is wrong
      // and someone probably reused a signal when they shouldn't have
      if (ssaDriver.srcConnection != null) {
        throw MappedSignalAlreadyAssignedException(reference.name);
      }

      ssaDriver <= mappings[reference]!;
    }
  }

  /// Searches for SSA nodes from a source [driver] which match the [context].
  static List<Logic> _findSsaDriversFrom(Logic driver, int context) {
    if (SsaLogic.isSsaProxy(driver, context: context)) {
      return [driver];
    }

    // no need to check for context on this map since it clears each time
    return Combinational.signalToSsaDrivers[driver]
            ?.where(
              (signal) => SsaLogic.isSsaProxy(signal, context: context),
            )
            .toList() ??
        const [];
  }

  /// Given existing [currentMappings], connects [drivers] and [receivers]
  /// accordingly to [SsaLogic]s and returns an updated set of mappings.
  ///
  /// This function may add new [Conditional]s to existing [Conditional]s.
  ///
  /// This is used for [Combinational.ssa].
  @protected
  @visibleForOverriding
  Map<Logic, Logic> processSsa(Map<Logic, Logic> currentMappings,
      {required int context});

  /// A cached list of [receiverOutput]s for all [receivers] that can be
  /// iterated across quickly.
  late final List<Logic> _receiverOutputs =
      receivers.map(receiverOutput).toList(growable: false);

  /// Drives X to all receivers.
  @protected
  void driveX(Set<Logic>? drivenSignals) {
    try {
      for (final receiverOutput in _receiverOutputs) {
        receiverOutput.put(LogicValue.x);
      }
    } on WriteAfterReadException catch (e) {
      throw e.cloneWithAddedPath('  at (driving X) $this  [$hierarchyString]');
    }

    // A receiver assigned in several branches is listed once for each, but
    // driving X assigns it once.
    drivenSignals?.addAll(receivers.toSet());
  }
}

/// Controls characteristics about [Case] blocks.
///
/// The default type is [none].  The [unique] and [priority] values have
/// behavior similar to what is implemented in SystemVerilog.
///
/// [priority] indicates that the decisions must be executed in the same order
/// that they are listed, and that every legal scenario is included.
/// An exception will be thrown if there is no match to a scenario.
///
/// [unique] indicates that for a given expression, only one item will match.
/// If multiple items match the expression, an exception will be thrown.
/// If there is no match and no default item, an exception will also be thrown.
enum ConditionalType {
  /// There are no special checking or expectations.
  none,

  /// Expect that exactly one condition is true.
  unique,

  /// Expect that at least one condition is true, and the first one is executed.
  priority
}
