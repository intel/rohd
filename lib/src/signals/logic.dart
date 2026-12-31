// Copyright (C) 2021-2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// logic.dart
// Definition of basic signals, like Logic, and their behavior in the
// simulator, as well as basic operations on them
//
// 2021 August 2
// Author: Max Korbel <max.korbel@intel.com>,

//         Rahul Gautham Putcha <rahul.gautham.putcha@intel.com>

part of 'signals.dart';

bool _tryResolveReceiver(Logic receiver, Logic source) {
  final receiverResolver = receiver._receiverResolver;
  if (receiverResolver == null) {
    return false;
  }

  if (source.width != receiver.width) {
    throw SignalWidthMismatchException(source, receiver.width);
  }

  return receiverResolver(source);
}

bool _tryResolveSubsetReceiver(
  Logic receiver,
  List<Logic> sourceElements,
  int start,
) {
  final receiverResolver = receiver._subsetReceiverResolver;
  if (receiverResolver == null) {
    return false;
  }

  return receiverResolver(sourceElements, start);
}

void _resolveDriver(Logic logic) {
  final driverResolver = logic._driverResolver;
  if (driverResolver == null || logic._driverResolved) {
    return;
  }

  logic._driverResolved = true;
  driverResolver();
}

/// Allows a [Logic] view to resolve a continuous assignment it receives.
extension ReceiverResolution on Logic {
  /// Registers [receiverResolver] to redirect a continuous assignment to this
  /// view's underlying receivers.
  ///
  /// The resolver is used only when this signal receives a connection through
  /// `<=`; direct [Logic.gets] connections and using the signal as a source
  /// are unaffected. Return `false` to retain the normal connection behavior.
  @internal
  void setReceiverResolver(bool Function(Logic source) receiverResolver) {
    if (_receiverResolver != null) {
      throw StateError('A receiver resolver is already registered for $this.');
    }

    _receiverResolver = receiverResolver;
  }

  /// Registers [receiverResolver] to redirect a partial assignment to this
  /// view's underlying receivers.
  @internal
  void setSubsetReceiverResolver(
    bool Function(List<Logic> sourceElements, int start) receiverResolver,
  ) {
    if (_subsetReceiverResolver != null) {
      throw StateError('A subset receiver resolver is already registered for '
          '$this.');
    }

    _subsetReceiverResolver = receiverResolver;
  }

  /// Registers [driverResolver] to prepare this view before it is used as a
  /// connection driver.
  @internal
  void setDriverResolver(void Function() driverResolver) {
    if (_driverResolver != null) {
      throw StateError('A driver resolver is already registered for $this.');
    }

    _driverResolver = driverResolver;
  }
}

/// Represents a logical signal of any width which can change values.
class Logic {
  bool Function(Logic)? _receiverResolver;
  bool Function(List<Logic> sourceElements, int start)? _subsetReceiverResolver;
  void Function()? _driverResolver;
  bool _driverResolved = false;

  // A special quiet flag to prevent `<=` and `<` where inappropriate
  bool _unassignable = false;

  /// The reason why a signal is unassignable, if provided when
  /// [makeUnassignable] is set.
  String? get _unassignableReason =>
      _unassignableReasonBuilder?.call() ?? _unassignableReasonText;
  set _unassignableReason(String? reason) {
    _unassignableReasonText = reason;
    _unassignableReasonBuilder = null;
  }

  /// The reason provided to [makeUnassignable], if any.
  String? _unassignableReasonText;

  /// Builds the reason this signal is unassignable only when it is reported,
  /// since describing signals is costly.
  String Function()? _unassignableReasonBuilder;

  /// Makes it so that this signal cannot be assigned by any full (`<=`) or
  /// conditional (`<`) assignment.
  ///
  /// Optionally, a [reason] may be provided for why it cannot be assigned. If a
  /// prior reason had been provided, this will overwrite it.
  void makeUnassignable({String? reason}) {
    _unassignable = true;
    _unassignableReason = reason;
  }

  /// The name of this signal.
  final String name;

  /// The [_Wire] which holds the current value and listeners for this [Logic].
  ///
  /// May be a shared object between multiple [Logic]s.
  _Wire _wire;

  /// The number of bits in this signal.
  int get width => _wire.width;

  /// Whether this signal has no bits.
  bool get isEmpty => width == 0;

  /// The current active value of this signal.
  LogicValue get value {
    _resolveDriver(this);
    return _wire.value;
  }

  /// The [Logic] signal that is driving `this`, if any.
  ///
  /// If there are multiple drivers (e.g. this is an instance of a special
  /// type/subclass of [Logic]), this will be `null` and [srcConnections] can be
  /// referenced to find all drivers. A simple [Logic] will always have either
  /// one or no driver.
  Logic? get srcConnection => _srcConnection;
  Logic? _srcConnection;

  /// An [Iterable] of all [Logic]s that are being directly driven by `this`.
  late final Iterable<Logic> dstConnections = UnmodifiableSetView(
    _dstConnections,
  );
  late final Set<Logic> _dstConnections = {};

  /// Notifies `this` that [dstConnection] is now directly connected to the
  /// output of `this`.
  void _registerConnection(Logic dstConnection) =>
      _dstConnections.add(dstConnection);

  /// A stream of [LogicValueChanged] events for every time the signal
  /// transitions at any time during a [Simulator] tick.
  ///
  /// This event can occur more than once per edge, or even if there is no edge.
  SynchronousEmitter<LogicValueChanged> get glitch {
    _resolveDriver(this);
    return _wire.glitch;
  }

  /// A [Stream] of [LogicValueChanged] events which triggers at most once
  /// per [Simulator] tick, iff the value of the [Logic] has changed.
  Stream<LogicValueChanged> get changed {
    _resolveDriver(this);
    return _wire.changed;
  }

  /// Calls [callback] at the end of each [Simulator] tick in which the value
  /// of this [Logic] has changed, when [changed] would emit, but without
  /// creating an event.
  @internal
  void addChangedCallback(void Function() callback) {
    _resolveDriver(this);
    _wire._addChangedCallback(callback);
  }

  /// A [Stream] of [LogicValueChanged] events which triggers at most once
  /// per [Simulator] tick, iff the value of the [Logic] has changed
  /// from `1` to `0`.
  ///
  /// Throws an exception if [width] is not `1`.
  Stream<LogicValueChanged> get negedge {
    _resolveDriver(this);
    return _wire.negedge;
  }

  /// A [Stream] of [LogicValueChanged] events which triggers at most once
  /// per [Simulator] tick, iff the value of the [Logic] has changed
  /// from `0` to `1`.
  ///
  /// Throws an exception if [width] is not `1`.
  Stream<LogicValueChanged> get posedge {
    _resolveDriver(this);
    return _wire.posedge;
  }

  /// Triggers at most once, the next time that this [Logic] changes
  /// value at the end of a [Simulator] tick.
  Future<LogicValueChanged> get nextChanged {
    _resolveDriver(this);
    return _wire.nextChanged;
  }

  /// Triggers at most once, the next time that this [Logic] changes
  /// value at the end of a [Simulator] tick from `0` to `1`.
  ///
  /// Throws an exception if [width] is not `1`.
  Future<LogicValueChanged> get nextPosedge {
    _resolveDriver(this);
    return _wire.nextPosedge;
  }

  /// Triggers at most once, the next time that this [Logic] changes
  /// value at the end of a [Simulator] tick from `1` to `0`.
  ///
  /// Throws an exception if [width] is not `1`.
  Future<LogicValueChanged> get nextNegedge {
    _resolveDriver(this);
    return _wire.nextNegedge;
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
    _resolveDriver(this);
    return _wire.previousValue;
  }

  /// The [Module] that this [Logic] exists within.
  ///
  /// For internal signals, this only gets populated after its parent [Module],
  /// if it exists, has been built.  Ports (both input and output) have this
  /// populated at the time of creation.
  Module? get parentModule => _parentModule;
  Module? _parentModule;

  /// If this is a part of a [LogicStructure], the structure which this is
  /// a part of.  Otherwise, `null`.
  LogicStructure? get parentStructure => _parentStructure;
  LogicStructure? _parentStructure;

  /// Whether the immediate [parentStructure] is a [BaseLogicArray].
  ///
  /// This tests direct membership, not recursive array containment. For
  /// example, a structure configured as an element of a [TypedLogicArray] has
  /// `isArrayMember == true`, while a field inside that structure has
  /// `isArrayMember == false` even though the field has an array ancestor.
  bool get isArrayMember => parentStructure is BaseLogicArray;

  /// Returns the name relative to the [parentStructure]-defined hierarchy, if
  /// one exists.  Otherwise, this is the same as [name].
  ///
  /// This is useful for finding the name of a signal as an element of a root
  /// [LogicArray] or [LogicStructure].
  String get structureName {
    if (parentStructure != null) {
      if (parentStructure case BaseLogicArray(dimensions: [])) {
        return parentStructure!.structureName;
      }
      if (parentStructure is BaseLogicArray) {
        return '${parentStructure!.structureName}[${arrayIndex!}]';
      } else {
        return '${parentStructure!.structureName}.$name';
      }
    } else {
      return name;
    }
  }

  /// The index within the immediate parent array, if there is one.
  ///
  /// This is non-`null` exactly when [isArrayMember] is true, including for
  /// elements of a [TypedLogicArray]. A field whose immediate parent is a
  /// non-array [LogicStructure] has no [arrayIndex], even when that structure
  /// has an array ancestor.
  int? get arrayIndex => _arrayIndex;
  int? _arrayIndex;

  /// Sets the value of [parentModule] to [newParentModule].
  ///
  /// This should *only* be called by [Module.build].  It is used to
  /// optimize search.
  @internal
  set parentModule(Module? newParentModule) {
    assert(
      _parentModule == null || _parentModule == newParentModule,
      'Should only set parent module once.',
    );

    _parentModule = newParentModule;
  }

  /// Returns true iff this signal is an input of its parent [Module].
  late final bool isInput =
      // this can be cached because parentModule is set at port creation
      parentModule?.isInput(this) ?? false;

  /// Returns true iff this signal is an output of its parent [Module].
  late final bool isOutput =
      // this can be cached because parentModule is set at port creation
      parentModule?.isOutput(this) ?? false;

  /// Returns true iff this signal is an inOut of its parent [Module].
  late final bool isInOut =
      // this can be cached because parentModule is set at port creation
      parentModule?.isInOut(this) ?? false;

  /// Indicates whether this signal behaves like a [LogicNet], allowing multiple
  /// drivers.
  bool get isNet => false;

  /// The wire which currently holds the value of this signal, for simulating
  /// without going through this signal each time, or `null` if it has no
  /// single wire which is certain to stay behind it.
  ///
  /// Connecting signals changes which wire is behind them, so this should only
  /// be held for signals of a [Module] which has been built, after which no
  /// such connection is allowed.
  @internal
  SimulationWire? get simulationWire {
    _resolveDriver(this);
    return SimulationWire._(_wire);
  }

  /// All [Logic]s driving `this`, if any.
  ///
  /// For a simple [Logic], this will simply be an [Iterable] containing either
  /// nothing (if no driver), or one element equal to [srcConnection]. If there
  /// are multiple drivers (e.g. this is an instance of a special type/subclass
  /// of [Logic]), then there may be multiple drivers.
  late final Iterable<Logic> srcConnections = UnmodifiableListView(
    _srcConnections,
  );
  // [if (srcConnection != null) srcConnection!];
  late final List<Logic> _srcConnections = [];

  /// Returns true iff this signal is an input, output, or inOut of its parent
  /// [Module].
  late final bool isPort = isInput || isOutput || isInOut;

  /// Controls the naming (and renaming) preferences of this signal in generated
  /// outputs.
  final Naming naming;

  /// Constructs a new [Logic] named [name] with [width] bits.
  ///
  /// The default value for [width] is 1.  The [name] should be sanitary
  /// (variable rules for languages such as SystemVerilog).
  ///
  /// The [naming] and [name], if unspecified, are chosen based on the rules in
  /// [Naming.chooseNaming] and [Naming.chooseName], respectively.
  Logic({String? name, int width = 1, Naming? naming})
      : this._(name: name, width: width, naming: naming);

  /// Creates an ordinary [Logic] alias driven by [source].
  ///
  /// The alias has a plain [Logic] representation even when [source] is a
  /// [Const], [LogicNet], or structured signal. Use this at the source
  /// boundary of an operation that materializes a driveable result, such as
  /// `flop(clk, Logic.from(Const(1)))`.
  ///
  /// The width is copied from [source]. If [name] is omitted, the source's
  /// name is reused. The [naming] is chosen by [Naming.chooseCloneNaming].
  ///
  /// The alias remains connected to [source], so it cannot accept another
  /// hardware driver. A [Const] source remains immutable.
  factory Logic.from(Logic source, {String? name, Naming? naming}) => Logic(
        name: name ?? source.name,
        width: source.width,
        naming: Naming.chooseCloneNaming(
          originalName: source.name,
          newName: name,
          originalNaming: source.naming,
          newNaming: naming,
        ),
      )..gets(source);

  /// A cloning utility for [clone] and [named].
  Logic _clone({String? name, Naming? naming}) =>
      (isNet ? LogicNet.new : Logic.new)(
        name: name ?? this.name,
        naming: Naming.chooseCloneNaming(
          originalName: this.name,
          newName: name,
          originalNaming: this.naming,
          newNaming: naming,
        ),
        width: width,
      );

  /// Makes a copy of `this`, optionally with the specified [name], but the same
  /// [width].
  ///
  /// It is expected that any implementation will override this in a way that
  /// returns the same type as itself.
  @mustBeOverridden
  Logic clone({String? name}) => _clone(name: name);

  /// Makes a new [Logic] with the provided [name] and optionally [naming], then
  /// assigns it to be driven by `this`.
  ///
  /// This is a useful utility for naming the result of some hardware
  /// construction without separately declaring a new named signal and then
  /// assigning.  For example:
  ///
  /// ```dart
  /// // named "myImportantNode" instead of a generated name like "a_xor_b"
  /// final myImportantNode = (a ^ b).named('myImportantNode');
  /// ```
  Logic named(String name, {Naming? naming}) =>
      _clone(name: name, naming: naming)..gets(this);

  /// Validates that [width] is legal before constructing backing storage.
  static int _validateWidth(int width) {
    if (width < 0) {
      throw LogicConstructionException(
          'Logic width must be greater than or equal to 0.');
    }
    return width;
  }

  /// An internal constructor for [Logic] which additional provides access to
  /// setting the [wire].
  Logic._({String? name, int width = 1, Naming? naming, _Wire? wire})
      : naming = Naming.chooseNaming(name, naming),
        name = Naming.chooseName(name, naming),
        _wire = wire ?? _Wire(width: _validateWidth(width)) {
    if (width < 0) {
      throw LogicConstructionException(
        'Logic width must be greater than or equal to 0.',
      );
    }
    SourceTracer.recordSignal(this);
  }

  /// Constructs a [Logic] with some additional validation for ports of
  /// [Module]s.
  ///
  /// Useful for [Interface] definitions.
  factory Logic.port(String name, [int width = 1]) {
    if (!Sanitizer.isSanitary(name)) {
      throw InvalidPortNameException(name);
    }

    return Logic(
      name: name,
      width: width,

      // make port names mergeable so we don't duplicate the ports
      // when calling connectIO
      naming: Naming.mergeable,
    );
  }

  @override
  String toString() => [
        'Logic($width): $name',
        'value: $value',
        if (parentModule?.hasBuilt ?? false)
          'hierarchy: ${parentModule!.hierarchicalName}.$structureName',
        if (isArrayMember) 'index $arrayIndex of ($parentStructure)',
      ].join(', ');

  /// Throws an exception if this [Logic] cannot be connected to another signal.
  void _assertConnectable(Logic other) {
    if (_srcConnection != null) {
      throw Exception(
        'This signal "$this" is already connected to "$srcConnection",'
        ' so it cannot be connected to "$other".',
      );
    }

    if (_unassignable) {
      throw UnassignableException(this, reason: _unassignableReason);
    }

    if (other.width != width) {
      throw SignalWidthMismatchException(other, width);
    }

    if (_wire == other._wire && !isNet) {
      throw SelfConnectingLogicException(this, other);
    }
  }

  /// Injects a value onto this signal in the current [Simulator] tick.
  ///
  /// This function calls [put] in [Simulator.injectAction].
  void inject(dynamic val, {bool fill = false}) {
    _resolveDriver(this);
    _wire.inject(val, signalName: name, fill: fill);
  }

  /// Puts a value [val] onto this signal, which may or may not be picked up
  /// for [changed] in this [Simulator] tick.
  ///
  /// The type of [val] should be an `int`, [BigInt], `bool`, or [LogicValue].
  ///
  /// This function is used for propagating glitches through connected signals.
  /// Use this function for custom definitions of [Module] behavior.
  ///
  /// If [fill] is set, all bits of the signal gets set to [val], similar
  /// to `'` in SystemVerilog.
  void put(dynamic val, {bool fill = false}) {
    _resolveDriver(this);
    _wire.put(val, signalName: name, fill: fill);
  }

  /// Connects this [Logic] directly to be driven by [other].
  ///
  /// Every time [other] transitions ([glitch]es), this signal will transition
  /// the same way.
  void gets(Logic other) {
    // If we are connecting a `LogicStructure` to this simple `Logic`,
    // then pack it first.
    if (other is LogicStructure) {
      other = other.packed;
    }

    _resolveDriver(this);
    _resolveDriver(other);

    _assertConnectable(other);
    _assertNotBuilt(() => 'connecting $this to be driven by $other');

    _connect(other);

    other._registerConnection(this);
  }

  /// Throws if this signal belongs to a [Module] which has been built, since
  /// [describe]d would change its design.
  ///
  /// Nets are exempt, since reading part of one changes what is behind it.
  void _assertNotBuilt(String Function() describe) {
    final module = _parentModule;
    if (module != null && module.isDesignLocked && this is! LogicNet) {
      throw ModuleAlreadyBuiltException(module, describe());
    }
  }

  /// Handles the actual connection of this [Logic] to be driven by [other].
  void _connect(Logic other) {
    if (other is! LogicNet) {
      other._wire._assertCanAdopt(_wire, signalName: name);
    }
    _unassignable = true;
    _unassignableReasonBuilder = () => '$this is connected to $other.';

    if (other is LogicNet || other._isSharedSlice || _drivesBuiltModule) {
      put(other.value);
      other.glitch
          .subscribe(_valueConnections[this] = _ValueConnection(other, this));
    } else {
      _updateWire(other._wire);
    }
    _srcConnection = other;
    _srcConnections.add(other);
  }

  /// Whether this, which is outside of any [Module] which has been built,
  /// drives a signal of one through connections which share its wire, as what
  /// is passed to the constructor of a [Module] for one of its inputs does.
  ///
  /// Simulation of a built module holds on to the wires behind its signals, so
  /// this must keep its wire, and what drives this must do so by value.
  bool get _drivesBuiltModule =>
      Module.isAnyDesignLocked && this is! LogicNet && _drivesBuiltOn(_wire);

  /// Whether a signal driven by this which shares [wire] belongs to a [Module]
  /// which has been built.
  bool _drivesBuiltOn(_Wire wire) {
    for (final driven in _dstConnections) {
      if (driven is LogicNet || !identical(driven._wire, wire)) {
        continue;
      }
      if ((driven._parentModule?.isDesignLocked ?? false) ||
          driven._drivesBuiltOn(wire)) {
        return true;
      }
    }
    return false;
  }

  /// The connection which drives a signal with the value of another, for
  /// those which have one, so that it can be found when the design is built.
  static final Expando<_ValueConnection> _valueConnections = Expando();

  /// Updates the current active [_Wire] for this [Logic] and also
  /// notifies all downstream [Logic]s of the new source [_Wire].
  void _updateWire(_Wire newWire) {
    assert(
      (_wire is _WireNet) == (newWire is _WireNet),
      'Should not merge nets of different types.',
    );

    if (newWire == _wire) {
      // no need to do any work if we're already on the same wire!
      return;
    }

    // simulation of a built module holds on to the wires behind its signals
    _assertNotBuilt(() => 'connecting a new driver upstream of $this');

    // first, propagate the new value (if it's different) downstream
    final oldWire = _wire..put(newWire.value, signalName: name);

    // then, replace the wire
    _wire = newWire._adopt(oldWire);

    // apply constraints if there are any
    final constrainedValue = _wire._applyValueConstraints(_wire.value);
    if (constrainedValue != _wire.value) {
      _wire.put(constrainedValue, signalName: name);
    }

    // tell all downstream signals to update to the new wire as well
    final Iterable<Logic> toUpdateWire;
    if (this is LogicNet) {
      toUpdateWire = [...dstConnections, ...srcConnections].where(
        (connection) => connection._wire != _wire && connection is LogicNet,
      );
    } else {
      // not one driven by value, which keeps its own wire
      toUpdateWire = dstConnections.where((element) =>
          element is! LogicNet && identical(element._wire, oldWire));
    }

    for (final dstConnection in toUpdateWire) {
      dstConnection._updateWire(_wire);
    }
  }

  /// Connects this [Logic] directly to another [Logic].
  ///
  /// This is shorthand for [gets].
  void operator <=(Logic other) {
    if (other is LogicStructure) {
      other = other.packed;
    }

    if (_tryResolveReceiver(this, other)) {
      return;
    }

    gets(other);
  }

  /// Logical bitwise NOT.
  Logic operator ~() => NotGate(this).out;

  /// Logical bitwise AND.
  Logic operator &(Logic other) {
    if (other is Const) {
      return other & this;
    }

    return And2Gate(this, other).out;
  }

  /// Logical bitwise OR.
  Logic operator |(Logic other) {
    if (other is Const) {
      return other | this;
    }

    return Or2Gate(this, other).out;
  }

  /// Logical bitwise XOR.
  Logic operator ^(Logic other) => Xor2Gate(this, other).out;

  /// Power operation
  Logic pow(dynamic exponent) => Power(this, exponent).out;

  /// Addition.
  Logic operator +(dynamic other) => Add(this, other).sum;

  /// Subtraction.
  Logic operator -(dynamic other) => Subtract(this, other).out;

  /// Multiplication.
  Logic operator *(dynamic other) => Multiply(this, other).out;

  /// Division.
  Logic operator /(dynamic other) => Divide(this, other).out;

  /// Modulo operation.
  Logic operator %(dynamic other) => Modulo(this, other).out;

  /// Arithmetic right-shift.
  ///
  /// The upper-most bits of the result will be equal to the upper-most bit of
  /// the original signal.
  ///
  /// If [isNet] and [other] is constant, then the result will also be a net.
  Logic operator >>(dynamic other) {
    if (_isZeroShiftAmount(other)) {
      return this;
    }

    if (isNet) {
      // many SV simulators don't support shifting of nets, so default this
      final shamt = _constShiftAmount(other);
      if (shamt != null) {
        return [this[-1].replicate(shamt), getRange(shamt)].concat();
      }
    }

    return ARShift(this, other).out;
  }

  /// Logical left-shift.
  ///
  /// The lower bits are 0-filled.
  ///
  /// If [isNet] and [other] is constant, then the result will also be a net.
  Logic operator <<(dynamic other) {
    if (_isZeroShiftAmount(other)) {
      return this;
    }

    if (isNet) {
      // many SV simulators don't support shifting of nets, so default this
      final shamt = _constShiftAmount(other);
      if (shamt != null) {
        return [getRange(0, -shamt), Const(0, width: shamt)].concat();
      }
    }

    return LShift(this, other).out;
  }

  /// Logical right-shift.
  ///
  /// The upper bits are 0-filled.
  ///
  /// If [isNet] and [other] is constant, then the result will also be a net.
  Logic operator >>>(dynamic other) {
    if (_isZeroShiftAmount(other)) {
      return this;
    }

    if (isNet) {
      // many SV simulators don't support shifting of nets, so default this
      final shamt = _constShiftAmount(other);
      if (shamt != null) {
        return [Const(0, width: shamt), getRange(shamt)].concat();
      }
    }

    return RShift(this, other).out;
  }

  /// Helper function to extract a constant integer shift amount from [other].
  static int? _constShiftAmount(dynamic other) {
    if (other is Const) {
      return other.value.toInt();
    } else if (other is Logic) {
      return null;
    } else {
      return LogicValue.ofInferWidth(other).toInt();
    }
  }

  /// Indicates whether [other] represents a known constant shift of zero.
  static bool _isZeroShiftAmount(dynamic other) {
    if (other is Const) {
      return other.value.isValid && other.value.isZero;
    } else if (other is Logic) {
      return false;
    } else {
      return LogicValue.ofInferWidth(other).isZero;
    }
  }

  /// Unary AND.
  Logic and() => AndUnary(this).out;

  /// Unary OR.
  Logic or() => OrUnary(this).out;

  /// Unary XOR.
  Logic xor() => XorUnary(this).out;

  /// Logical equality.
  Logic eq(dynamic other) => Equals(this, other).out;

  /// Logical inequality.
  Logic neq(dynamic other) => NotEquals(this, other).out;

  /// Less-than.
  Logic lt(dynamic other) => LessThan(this, other).out;

  /// Less-than-or-equal-to.
  Logic lte(dynamic other) => LessThanOrEqual(this, other).out;

  /// Greater-than.
  Logic gt(dynamic other) => GreaterThan(this, other).out;

  /// Greater-than-or-equal-to.
  Logic gte(dynamic other) => GreaterThanOrEqual(this, other).out;

  /// Greater-than.
  Logic operator >(dynamic other) => GreaterThan(this, other).out;

  /// Greater-than-or-equal-to.
  Logic operator >=(dynamic other) => GreaterThanOrEqual(this, other).out;

  /// Shorthand for a [Conditional] which increments this by [val].
  ///
  /// By default for a [Logic] variable, if no [val] is provided then the
  /// result is ++variable else result is variable+=[val].
  ///
  /// If using [Combinational], you will need to provide [s] as a remapping
  /// function since otherwise this will cause a "write after read" violation.
  ///
  /// ```dart
  ///
  /// Sequential(clk, [
  ///   pOut.incr(val: b),
  /// ]);
  ///
  /// Combinational.ssa((s) => [
  ///       s(pOut) < a,
  ///       pOut.incr(val: b, s: s),
  ///     ]);
  ///
  /// ```
  Conditional incr({Logic Function(Logic)? s, dynamic val = 1}) =>
      s == null ? (this < this + val) : (s(this) < s(this) + val);

  /// Shorthand for a [Conditional] which decrements this by [val].
  ///
  /// By default for a [Logic] variable, if no [val] is provided then the
  /// result is --variable else result is var-=[val].
  ///
  /// If using [Combinational], you will need to provide [s] as a remapping
  /// function since otherwise this will cause a "write after read" violation.
  ///
  /// ```dart
  ///
  /// Sequential(clk, [
  ///   pOut.decr(val: b),
  /// ]);
  ///
  /// Combinational.ssa((s) => [
  ///       s(pOut) < a,
  ///       pOut.decr(val: b, s: s),
  ///     ]);
  ///
  /// ```
  Conditional decr({Logic Function(Logic)? s, dynamic val = 1}) =>
      s == null ? (this < this - val) : (s(this) < s(this) - val);

  /// Shorthand for a [Conditional] which increments this by [val].
  ///
  /// For a [Logic] variable, this is variable *= [val].
  ///
  /// If using [Combinational], you will need to provide [s] as a remapping
  /// function since otherwise this will cause a "write after read" violation.
  ///
  /// ```dart
  ///
  /// Sequential(clk, [
  ///   pOut.mulAssign(val: b),
  /// ]);
  ///
  /// Combinational.ssa((s) => [
  ///       s(pOut) < a,
  ///       pOut.mulAssign(val: b, s: s),
  ///     ]);
  ///
  /// ```
  Conditional mulAssign(dynamic val, {Logic Function(Logic)? s}) =>
      s == null ? (this < this * val) : (s(this) < s(this) * val);

  /// Shorthand for a [Conditional] which increments this by [val].
  ///
  /// For a [Logic] variable, this is variable /= [val].
  ///
  /// If using [Combinational], you will need to provide [s] as a remapping
  /// function since otherwise this will cause a "write after read" violation.
  ///
  /// ```dart
  ///
  /// Sequential(clk, [
  ///   pOut.divAssign(val: b),
  /// ]);
  ///
  /// Combinational.ssa((s) => [
  ///       s(pOut) < a,
  ///       pOut.divAssign(val: b, s: s),
  ///     ]);
  ///
  /// ```
  Conditional divAssign(dynamic val, {Logic Function(Logic)? s}) =>
      s == null ? (this < this / val) : (s(this) < s(this) / val);

  /// Conditional assignment operator.
  ///
  /// Represents conditionally asigning the value of another signal to this.
  /// Returns an instance of [ConditionalAssign] to be be passed to a
  /// [Conditional].
  Conditional operator <(dynamic other) {
    if (_unassignable) {
      throw UnassignableException(this, reason: _unassignableReason);
    }

    if (other is Enum) {
      throw ArgumentError.value(
        other,
        'other',
        'Enum values require a LogicEnum receiver with an explicit mapping.',
      );
    }

    if (other is Logic) {
      return ConditionalAssign(this, other);
    } else {
      return ConditionalAssign(this, Const(other, width: width));
    }
  }

  /// Accesses the [index]th bit of this signal.
  ///
  /// Accepts both [int] and [Logic] as [index].
  ///
  /// Throws [Exception] when index is not an [int] or [Logic].
  ///
  /// Negative/Positive index values are allowed (only when index is an int).
  /// When, index is a Logic, the index value is treated as an unsigned value.
  /// The negative indexing starts from the end=[width]-1
  ///
  /// -([width]) <= [index] < [width]
  ///
  /// ```dart
  /// Logic nextVal = addOutput('nextVal', width: width);
  /// // Example: val = 0xce, val.width = 8, bin(0xce) = "0b11001110"
  /// // Positive Indexing
  /// nextVal <= val[3]; // output: 1
  ///
  /// // Negative Indexing
  /// nextVal <= val[-5]; // output: 1, also val[3] == val[-5]
  ///
  /// // Error cases
  /// nextVal <= val[-9]; // Error!: allowed values [-8, 7]
  /// nextVal <= val[8]; // Error!: allowed values [-8, 7]
  /// ```
  /// Note: When, indexed by a Logic value, out-of-bounds will always return an
  /// invalid (LogicValue.x) value. This behavior is differs in simulation as
  /// compared to the generated SystemVerilog. In the generated SystemVerilog,
  /// [index] will be ignored, and the logic is returned as-is.
  ///
  /// If [isNet], then the result will also be a net.
  Logic operator [](dynamic index) {
    if (index is Logic) {
      return IndexGate(this, index).selection;
    } else if (index is int) {
      return slice(index, index);
    }
    throw Exception('Expected `int` or `Logic`');
  }

  /// Provides a list of logical elements within this signal.
  ///
  /// For a normal [Logic], this will always be a list of 1-bit signals.
  /// However, for derivatives of [Logic] like [LogicStructure] or [LogicArray],
  /// each element may be any positive number of bits.
  late final List<Logic> elements = UnmodifiableListView(
    List.generate(width, (index) => this[index], growable: false),
  );

  /// Returns a simple flattened [Logic].
  ///
  /// For a basic [Logic], this just returns itself.
  // ignore: avoid_returning_this
  Logic get packed => this;

  /// An object shared by every [Logic] that always has the same value as this
  /// one, such as signals joined by a connection.
  @internal
  Object get valueIdentity => _wire;

  /// Accesses a subset of this signal from [startIndex] to [endIndex],
  /// both inclusive.
  ///
  /// If [endIndex] comes before the [startIndex] on position, the returned
  /// value will be reversed relative to the original signal.
  /// Negative/Positive index values are allowed. (The negative indexing starts from where the array ends)
  ///
  ///
  /// ```dart
  /// Logic nextVal = addOutput('nextVal', width: width);
  /// // Example: val = 0xce, val.width = 8, bin(0xce) = "0b11001110"
  /// // Negative Slicing
  /// nextVal <= val.slice(val.width - 1, -3); // = val.slice(7,5) & output: 0b110, where the output.width=3
  ///
  /// // Positive Slicing
  /// nextVal <= val.slice(5, 0); // = val.slice(-3, -8) & output: 0b001110, where the output.width=6
  /// ```
  ///
  /// If [isNet], then the result will also be a net.
  ///
  /// Repeated requests for the same range return the same signal, except on
  /// nets and output or inOut ports, or once that signal has become an element
  /// of a [LogicStructure]; then each request creates a new one.
  Logic slice(int endIndex, int startIndex) {
    // Given start and end index, if either of them are seen to be -ve index
    // value(s) then convert them to a +ve index value(s)
    final modifiedStartIndex = IndexUtilities.wrapIndex(startIndex, width);
    final modifiedEndIndex = IndexUtilities.wrapIndex(endIndex, width);

    if (modifiedStartIndex == 0 && modifiedEndIndex == width - 1) {
      return this;
    }

    final constantFillValue = _constantFillValueOf(this);
    if (constantFillValue != null) {
      return Const(
        LogicValue.filled(
          (modifiedEndIndex - modifiedStartIndex).abs() + 1,
          constantFillValue,
        ),
      );
    }

    // Output and inOut ports are the same object inside and outside their
    // module, so a reused slice could cross the module boundary.
    if (isNet || isOutput || isInOut) {
      return BusSubset(this, modifiedStartIndex, modifiedEndIndex).subset;
    }

    final key = (modifiedStartIndex, modifiedEndIndex);
    final cached = _slices[key];
    // A structure member cannot join another structure, so only reuse a slice
    // that has not been adopted into one.
    if (cached != null && cached.parentStructure == null) {
      return cached;
    }
    return _slices[key] = BusSubset(this, modifiedStartIndex, modifiedEndIndex)
        .subset
      .._isSharedSlice = true;
  }

  /// Slices of this signal by `(startIndex, endIndex)`, reused so that
  /// repeated requests for the same range share one [BusSubset].
  late final Map<(int, int), Logic> _slices = {};

  /// Whether this is a slice shared by every request for its range.
  ///
  /// Connecting merges the driver's wire with the receiver's, including
  /// constraints such as those of a [LogicEnum], so a shared slice instead
  /// drives its receivers by value to keep them from affecting its other users.
  bool _isSharedSlice = false;

  static LogicValue? _constantFillValueOf(Logic logic) {
    if (logic is! Const || logic.width == 0) {
      return null;
    }

    final fillValue = logic.value[0];
    return logic.value == LogicValue.filled(logic.width, fillValue)
        ? fillValue
        : null;
  }

  /// Returns a version of this [Logic] with the bit order reversed.
  late final Logic reversed = (isNet ? LogicNet.new : Logic.new)(
    name: 'reversed_$name',
    naming: Naming.unnamed,
    width: width,
  )..gets(slice(0, width - 1));

  /// Returns a subset [Logic].  It is inclusive of [startIndex], exclusive of
  /// [endIndex].
  ///
  /// The [startIndex] must come before the [endIndex]. If [startIndex] and
  /// [endIndex] are equal, then a zero-width signal is returned.
  /// Negative/Positive index values are allowed. (The negative indexing starts from where the array ends)
  ///
  /// If [endIndex] is not provided, [width] of the [Logic] will
  /// be used as the default values which assign it to the last index.
  ///
  /// ```dart
  /// Logic nextVal = addOutput('nextVal', width: width);
  /// // Example: val = 0xce, val.width = 8, bin(0xce) = "0b11001110"
  /// // Negative getRange
  /// nextVal <= val.getRange(-3, val.width); // = val.getRange(5,8) & output: 0b110, where the output.width=3
  ///
  /// // Positive getRange
  /// nextVal <= val.getRange(0, 6); // = val.slice(0, -2) & output: 0b001110, where the output.width=6
  ///
  /// // Get range from startIndex
  /// nextVal <= val.getRange(-3); // the endIndex will be auto assign to val.width
  /// ```
  ///
  /// If [isNet], then the result will also be a net.
  ///
  /// Repeated requests for the same range return the same signal, as for
  /// [slice].
  Logic getRange(int startIndex, [int? endIndex]) {
    endIndex ??= width;
    if (endIndex == startIndex) {
      return Const(0, width: 0);
    }

    // Given start and end index, if either of them are seen to be -ve index
    // value(s) then conver them to a +ve index value(s)
    final modifiedStartIndex = IndexUtilities.wrapIndex(
      startIndex,
      width,
      allowWidth: true,
    );
    final modifiedEndIndex = IndexUtilities.wrapIndex(
      endIndex,
      width,
      allowWidth: true,
    );

    IndexUtilities.validateRange(modifiedStartIndex, modifiedEndIndex);

    return slice(modifiedEndIndex - 1, modifiedStartIndex);
  }

  /// Splits this signal into LSB-first chunks with the provided [widths].
  ///
  /// The widths must be non-negative and sum exactly to [width]. A zero-width
  /// entry produces an empty [Const] chunk.
  List<Logic> split(List<int> widths) {
    if (widths.any((chunkWidth) => chunkWidth < 0) ||
        widths.fold(0, (total, chunkWidth) => total + chunkWidth) != width) {
      throw ArgumentError.value(
        widths,
        'widths',
        'must be non-negative and sum to $width.',
      );
    }

    var start = 0;
    final chunks = <Logic>[];
    for (final chunkWidth in widths) {
      chunks.add(getRange(start, start + chunkWidth));
      start += chunkWidth;
    }
    return List<Logic>.unmodifiable(chunks);
  }

  /// Returns a [Logic] with width [newWidth] where new bits added are zeros
  /// as the most significant bits.
  ///
  /// The [newWidth] must be greater than or equal to the current width or an
  /// exception will be thrown. When [newWidth] equals the current width, this
  /// returns the original signal (same object identity).
  ///
  /// If [isNet], then the result will also be a net.
  Logic zeroExtend(int newWidth) {
    if (newWidth < width) {
      throw Exception(
        'New width $newWidth must be greater than or equal to width $width.',
      );
    }
    // Nothing to extend: reuse the original signal instead of building a
    // zero-width Const + Concat (matches signExtend's same-width path).
    if (newWidth == width) {
      return this;
    }
    // Nothing to extend: reuse the original signal instead of building a
    // zero-width Const + Concat (matches signExtend's same-width path).
    if (newWidth == width) {
      return this;
    }
    return [
      Const(0, width: newWidth - width),
      this,
    ].concat();
  }

  /// Returns a [Logic] that is at least [atLeast] bits wide by inserting the
  /// minimum number of bits, each equal to [fill], at the least significant
  /// end ([lsbs] true) or the most significant end ([lsbs] false).
  ///
  /// The original bits keep their positions relative to the end that is not
  /// padded. If this signal is already at least [atLeast] bits wide, it is
  /// returned unchanged (same object identity).
  Logic pad({required int atLeast, bool lsbs = true, bool fill = false}) {
    final added = atLeast > width ? atLeast - width : 0;
    if (added == 0) {
      return this;
    }
    final padding = Const(
        LogicValue.filled(added, fill ? LogicValue.one : LogicValue.zero));
    return (lsbs ? [this, padding] : [padding, this]).concat();
  }

  /// Calculates the absolute value of a signal, assuming that the
  /// number is a two's complement.
  Logic abs() {
    if (width == 0) {
      return this;
    }
    final twosComplement = (~this + 1).named('${name}_twosComplement');
    return mux(this[-1], twosComplement, this).named('${name}_absolute');
  }

  /// Returns a new [Logic] width width [newWidth] where new bits added are sign
  /// bits as the most significant bits.  The sign is determined using two's
  /// complement, so it takes the most significant bit of the original signal
  /// and extends with that.
  ///
  /// The [newWidth] must be greater than or equal to the current width or
  /// an exception will be thrown.
  ///
  /// If [isNet], then the result will also be a net.
  Logic signExtend(int newWidth) {
    if (width == 1) {
      return replicate(newWidth);
    } else if (newWidth > width) {
      return [this[-1].replicate(newWidth - width), this].concat();
    } else if (newWidth == width) {
      return this;
    }

    throw Exception(
      'New width $newWidth must be greater than or equal to width $width.',
    );
  }

  /// Returns a copy of this [Logic] with the bits starting from [startIndex]
  /// up until [startIndex] + [update]`.width` set to [update] instead
  /// of their original value.
  ///
  /// The return signal will be the same [width].  An exception will be thrown
  /// if the position of the [update] would cause an overrun past the [width].
  Logic withSet(int startIndex, Logic update) {
    if (startIndex + update.width > width) {
      throw RangeError(
        'Width of update $update at startIndex $startIndex would'
        ' overrun the width of the original ($width).',
      );
    }

    if (startIndex < 0) {
      throw RangeError(
        'Start index must be greater than zero but was $startIndex',
      );
    }

    if (startIndex == 0 && update.width == width) {
      // special case, setting whole thing, just return the same thing
      return update;
    }

    return [
      getRange(startIndex + update.width, width),
      update,
      getRange(0, startIndex),
    ].concat();
  }

  /// Returns a replicated signal using [ReplicationOp] with new width =
  /// this.width * [multiplier]
  ///
  /// The input [multiplier] cannot be negative or 0; an exception will be
  /// thrown, otherwise.
  ///
  /// If [multiplier] is 1, then this signal is returned directly, since
  /// replicating once is a no-op and would otherwise generate a redundant
  /// `1{...}` in the output SystemVerilog.
  ///
  /// If [isNet], then the result will also be a net.
  Logic replicate(int multiplier) {
    if (multiplier == 1) {
      return this;
    }

    if (isNet) {
      // many SV simulators don't support replication of nets
      return List.generate(multiplier, (i) => this).concat();
    }

    return ReplicationOp(this, multiplier).replicated;
  }

  /// Returns `1` (of [width]=1) if the [Logic] calling this function is in
  /// [list]. Else `0` (of [width]=1) if not present.
  ///
  /// The [list] can be [Logic] or [int] or [bool] or [BigInt] or
  /// [list] of [dynamic] i.e combinition of aforementioned types.
  Logic isIn(List<dynamic> list) {
    // By default isLogicIn is not present return `0`:
    // Empty list corner-case state
    Logic isLogicIn = Const(0, width: 1);
    for (final dynamic y in list) {
      // Iterating through the list to check if the logic is present
      isLogicIn |= eq(y);
    }
    return isLogicIn;
  }

  /// Performs a [Logic] `index` based selection on [busList].
  ///
  /// Using the [Logic] `index` on which [selectFrom] is performed on and
  /// a [List] of [Logic] named [busList] for `index` based selection, we can
  /// select any valid element of type [LogicType] within the `logicList`
  /// using the `index` of [Logic] type.
  ///
  /// Alternatively we can approach this with `busList.selectIndex(index)`
  ///
  /// Example:
  /// ```dart
  /// // ordering matches closer to array indexing with `0` index-based.
  /// selected <= index.selectFrom(busList);
  /// ```
  LogicType selectFrom<LogicType extends Logic>(
    List<LogicType> busList, {
    dynamic defaultValue,
    LogicType Function({String? name})? outputGenerator,
    String name = 'selectFrom',
  }) {
    if (busList.isEmpty) {
      throw LogicConstructionException(
        'selectFrom requires at least one value.',
      );
    }
    return cases<LogicType>(
      this,
      {
        for (var index = 0; index < busList.length; index++)
          index: busList[index],
      },
      conditionalType: ConditionalType.unique,
      defaultValue: defaultValue ?? 0,
      outputGenerator: outputGenerator,
      name: name,
    );
  }

  /// If [assignSubset] has been used on this signal, a reference to the
  /// [LogicArray] that is usd to drive `this`.
  LogicArray? _subsetDriver;

  /// Performs an assignment operation on a portion this signal to be driven by
  /// [updatedSubset].  Each index of [updatedSubset] will be assigned to drive
  /// the corresponding index, plus [start], of this signal.
  ///
  /// Each of the elements of [updatedSubset] must have the same [width] as the
  /// corresponding member of [elements] of this signal.
  ///
  /// Example:
  /// ```dart
  /// // assign elements 2 and 3 of receiverLogic to sig1 and sig2, respectively
  /// receiverLogic.assignSubset([sig1, sig2], start: 2);
  /// ```
  void assignSubset(List<Logic> updatedSubset, {int start = 0}) {
    if (updatedSubset.length > width - start) {
      throw SignalWidthMismatchException.forWidthOverflow(
        updatedSubset.length,
        width - start,
      );
    }

    if (_tryResolveSubsetReceiver(this, updatedSubset, start)) {
      return;
    }

    if (_subsetDriver == null) {
      _subsetDriver = (isNet ? LogicArray.net : LogicArray.new)(
        [width],
        1,
        name: '${name}_subset',
        naming: Naming.unnamed,
      );
      this <= _subsetDriver!;
    }

    _subsetDriver!.assignSubset(updatedSubset, start: start);
  }
}
