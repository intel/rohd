// Copyright (C) 2023-2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// logic_structure.dart
// Definition of a structure containing multiple `Logic`s.
//
// 2023 May 1
// Author: Max Korbel <max.korbel@intel.com>

part of 'signals.dart';

LogicType _checkedTypedClone<LogicType extends Logic>(
  LogicType source, {
  String? name,
}) {
  final cloned = source.clone(name: name);
  if (cloned is! LogicType) {
    throw LogicConstructionException(
      'Clone did not preserve the requested $LogicType type.',
    );
  }
  if (!sameTypedCloneShape(source, cloned)) {
    throw LogicConstructionException(
      'Clone did not preserve the width, declared signal type, and format.',
    );
  }
  return cloned;
}

void _validateTypedNamedClone(Logic source, String name) {
  if (source is! LogicStructure) {
    return;
  }

  final clone = source.clone(name: name);
  if (clone is Const || clone.hasConsts) {
    throw LogicConstructionException(
      'A named typed alias requires driveable cloned fields.',
    );
  }
}

/// Type-preserving conveniences for concrete [Logic] values.
///
/// The static receiver type determines the static result type. If a value has
/// already been widened to [Logic], this extension cannot recover its original
/// subtype.
extension TypedLogicUtilities<LogicType extends Logic> on LogicType {
  /// Equivalent to [Logic.clone], preserving the receiver's static type and
  /// any declared payload type and semantic shape.
  ///
  /// Literal cloning is legal: a concrete [Const] receiver returns another
  /// [Const] rather than a driveable alias.
  LogicType cloneTyped({String? name}) => _checkedTypedClone(this, name: name);

  /// Clones an interface schema, normalizing a scalar [Const] widened to
  /// [Logic] to a driveable signal. Structured payloads retain their types
  /// and constant fields according to their normal typed clone contracts.
  LogicType cloneInterfacePort({String? name}) {
    final source = this;
    if (LogicType == Logic && source is Const) {
      return Logic(name: name ?? source.name, width: source.width) as LogicType;
    }
    return cloneTyped(name: name);
  }

  /// Creates a named driveable alias while preserving the static result type.
  ///
  /// A concrete [Const] receiver cannot satisfy this contract because
  /// [Const.clone] is immutable while [Const.named] creates an ordinary
  /// [Logic] alias. Use [Logic.named] when an ordinary [Logic] alias is
  /// intended.
  LogicType namedTyped(String name, {Naming? naming}) {
    if (this is Const && LogicType == Const) {
      throw LogicConstructionException(
        'Const.namedTyped cannot preserve Const because a named alias must be '
        'driveable. Use named() to create a Logic alias.',
      );
    }

    _validateTypedNamedClone(this, name);
    final named = this.named(name, naming: naming);
    if (named is! LogicType) {
      throw LogicConstructionException(
        'Named alias did not preserve the requested $LogicType type.',
      );
    }
    return named;
  }
}

/// Collects a group of [Logic] signals into one entity which can be manipulated
/// in a similar way as an individual [Logic].
class LogicStructure implements Logic {
  @override
  late bool Function(Logic)? _receiverResolver;

  @override
  late bool Function(List<Logic> sourceElements, int start)?
      _subsetReceiverResolver;

  @override
  late void Function()? _driverResolver;

  @override
  bool _driverResolved = false;

  /// All elements of this structure.
  @override
  late final List<Logic> elements = UnmodifiableListView(_elements);
  final List<Logic> _elements = [];

  /// Packs all [elements] into one flattened [Logic] bus.
  @override
  // If this is an output port, we have to regenerate each time to avoid
  // illegal reuse inside and outside the module. This is unique for outputs.
  Logic get packed => isOutput ? _genPacked() : _packed;

  /// A cached version of [packed] scenarios when it is legal.
  late final Logic _packed = _genPacked();

  /// Generates the packed version of this [LogicStructure].
  Logic _genPacked() => elements
      .map((e) {
        if (e is LogicStructure) {
          return e.packed;
        } else {
          return e;
        }
      })
      .toList(growable: false)
      .rconcat()
      .named(name, naming: Naming.mergeable);

  @override
  final String name;

  @override
  Naming get naming => Naming.unnamed;

  /// Creates a new [LogicStructure] with [elements] as elements.
  ///
  /// None of the [elements] can already be members of another [LogicStructure].
  LogicStructure(Iterable<Logic> elements, {String? name})
      : name = Naming.chooseName(name, null, nullStarter: 'st') {
    _receiverResolver = null;
    _subsetReceiverResolver = null;
    _driverResolver = null;
    _elements
      ..addAll(elements)
      ..forEach((element) {
        if (element.parentStructure != null) {
          throw LogicConstructionException(
            '$element already is a member of a structure'
            ' ${element.parentStructure}.',
          );
        }

        element._parentStructure = this;
      });
    SourceTracer.recordSignal(this);
  }

  @override
  LogicStructure _clone({String? name, Naming? naming}) =>
      // naming is not used for LogicStructure
      LogicStructure(
        elements.map((e) => e.clone(name: e.name)),
        name: name ?? this.name,
      );

  /// Creates a new [LogicStructure] with the same structure as `this` and
  /// [clone]d [elements], optionally with the provided [name].
  ///
  /// It is expected that any implementation will override this in a way that
  /// returns the same type as itself.
  @override
  @mustBeOverridden
  LogicStructure clone({String? name}) => _clone(name: name);

  /// Makes a [clone], optionally with the specified [name], then assigns it to
  /// be driven by `this`.
  ///
  /// The [naming] argument will not have any effect on a generic
  /// [LogicStructure], but behavior may be overridden by implementers.
  ///
  /// This is a useful utility for naming the result of some hardware
  /// construction without separately declaring a new named signal and then
  /// assigning.
  @override
  LogicStructure named(String name, {Naming? naming}) =>
      clone(name: name)..gets(this);

  @override
  String get structureName {
    if (parentStructure != null) {
      if (parentStructure case BaseLogicArray(dimensions: [])) {
        return parentStructure!.structureName;
      }
      if (isArrayMember) {
        return '${parentStructure!.structureName}[${arrayIndex!}]';
      } else {
        return '${parentStructure!.structureName}.$name';
      }
    } else {
      return name;
    }
  }

  @override
  int? get arrayIndex => _arrayIndex;

  @override
  int? _arrayIndex;

  @override
  bool get isArrayMember => parentStructure is BaseLogicArray;

  @override
  void put(dynamic val, {bool fill = false}) {
    final logicVal = LogicValue.of(val, fill: fill, width: width);

    var index = 0;
    for (final element in leafElements) {
      if (element.width == 0) {
        // an empty field has no bits to receive, and may be tied to a constant
        continue;
      }
      element.put(logicVal.getRange(index, index + element.width));
      index += element.width;
    }
  }

  @override
  void inject(dynamic val, {bool fill = false}) {
    Simulator.injectAction(() => put(val, fill: fill));
  }

  @override
  void gets(Logic other) {
    if (other.width != width) {
      throw SignalWidthMismatchException(other, width);
    }

    var index = 0;
    for (final element in leafElements) {
      element <= other.getRange(index, index + element.width);

      index += element.width;
    }
  }

  @override
  Conditional operator <(dynamic other) {
    final otherLogic = other is Logic ? other : Const(other, width: width);

    if (otherLogic.width != width) {
      throw SignalWidthMismatchException(otherLogic, width);
    }

    final conditionalAssigns = <Conditional>[];

    var index = 0;
    for (final element in leafElements) {
      conditionalAssigns.add(
        element < otherLogic.getRange(index, index + element.width),
      );
      index += element.width;
    }

    return this is BaseLogicArray
        ? ConditionalGroup(conditionalAssigns)
        : StructureConditionalGroup(this, otherLogic, conditionalAssigns);
  }

  /// A list of all leaf-level elements at the deepest hierarchy of this
  /// structure provided in index order.
  late final List<Logic> leafElements = UnmodifiableListView(
    _calculateLeafElements(),
  );

  /// Compute the list of all leaf elements, to be cached in [leafElements].
  List<Logic> _calculateLeafElements() {
    final leaves = <Logic>[];
    for (final element in elements) {
      if (element is LogicStructure) {
        leaves.addAll(element.leafElements);
      } else {
        leaves.add(element);
      }
    }
    return leaves;
  }

  @override
  void operator <=(Logic other) {
    if (_tryResolveReceiver(this, other)) {
      return;
    }

    gets(other);
  }

  @override
  Logic operator [](dynamic index) => packed[index];

  @override
  Logic getRange(int startIndex, [int? endIndex]) {
    endIndex ??= width;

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

    // grab all elements that fall in this range, keeping track of the offset
    final matchingElements = <Logic>[];

    final requestedWidth = modifiedEndIndex - modifiedStartIndex;

    var index = 0;
    for (final element in leafElements) {
      // if the *start* or *end* of `element` is within [startIndex, endIndex],
      // then we have to include it in `matchingElements`
      final elementStart = index;
      final elementEnd = index + element.width;

      // if the element is even partially within the range, then include it
      // OR, if it is wholly contained within the range, include it
      final elementInRange =
          // end is within the element
          (modifiedEndIndex > elementStart && modifiedEndIndex < elementEnd) ||
              // start is within the element
              (modifiedStartIndex >= elementStart &&
                  modifiedStartIndex < elementEnd) ||
              // element is fully contained
              (modifiedEndIndex >= elementEnd &&
                  modifiedStartIndex <= elementStart);

      if (elementInRange) {
        // figure out the subset of `element` that needs to be included
        final elementStartGrab = max(elementStart, modifiedStartIndex) - index;
        final elementEndGrab = min(elementEnd, modifiedEndIndex) - index;

        matchingElements.add(
          element.getRange(elementStartGrab, elementEndGrab),
        );
      }

      index += element.width;
    }

    assert(
      !(matchingElements.isEmpty && requestedWidth != 0),
      'If the requested width is not 0, expect to get some matches.',
    );

    return matchingElements.rconcat();
  }

  @override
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

  @override
  Logic slice(int endIndex, int startIndex) {
    final modifiedStartIndex = IndexUtilities.wrapIndex(startIndex, width);
    final modifiedEndIndex = IndexUtilities.wrapIndex(endIndex, width);

    if (modifiedStartIndex <= modifiedEndIndex) {
      return getRange(modifiedStartIndex, modifiedEndIndex + 1);
    } else {
      return getRange(modifiedEndIndex, modifiedStartIndex + 1).reversed;
    }
  }

  /// Increments each element of [elements] using [Logic.incr].
  @override
  Conditional incr({Logic Function(Logic p1)? s, dynamic val = 1}) =>
      s == null ? (this < this + val) : (s(this) < s(this) + val);

  /// Decrements each element of [elements] using [Logic.decr].
  @override
  Conditional decr({Logic Function(Logic p1)? s, dynamic val = 1}) =>
      s == null ? (this < this - val) : (s(this) < s(this) - val);

  /// Divide-assigns each element of [elements] using [Logic.divAssign].
  @override
  Conditional divAssign(dynamic val, {Logic Function(Logic p1)? s}) =>
      s == null ? (this < this / val) : (s(this) < s(this) / val);

  /// Multiply-assigns each element of [elements] using [Logic.mulAssign].
  @override
  Conditional mulAssign(dynamic val, {Logic Function(Logic p1)? s}) =>
      s == null ? (this < this * val) : (s(this) < s(this) * val);

  @override
  Iterable<Logic> get dstConnections => {
        for (final element in elements) ...element.dstConnections
      }.toList(growable: false);

  @override
  Module? get parentModule => _parentModule;
  @override
  Module? _parentModule;

  @internal
  @override
  set parentModule(Module? newParentModule) {
    assert(
      _parentModule == null || _parentModule == newParentModule,
      'Should only set parent module once.',
    );

    _parentModule = newParentModule;
  }

  /// Performs a recursive call of setting [parentModule] on all of [elements]
  /// and their [elements] for any sub-[LogicStructure]s.
  ///
  /// This should *only* be called by [Module.build].  It is used to optimize
  /// search.
  @internal
  void setAllParentModule(Module? newParentModule) {
    assert(
      _parentModule == null || _parentModule == newParentModule,
      'Should only set parent module once.',
    );

    parentModule = newParentModule;
    for (final element in elements) {
      if (element is LogicStructure) {
        element.setAllParentModule(newParentModule);
      }
      element.parentModule = newParentModule;
    }
  }

  @override
  LogicStructure? get parentStructure => _parentStructure;

  @override
  LogicStructure? _parentStructure;

  @override
  late final bool isInput = parentModule?.isInput(this) ?? false;

  @override
  late final bool isOutput = parentModule?.isOutput(this) ?? false;

  @override
  late final bool isInOut = parentModule?.isInOut(this) ?? false;

  @override
  late final bool isPort = isInput || isOutput || isInOut;

  @override
  void makeUnassignable({String? reason}) {
    for (final element in elements) {
      element.makeUnassignable(reason: reason);
    }
  }

  /// A [LogicStructure] never has a direct source driving it, only its
  /// [elements] do, so always returns `null`.
  @override
  Logic? get srcConnection => null;

  @override
  LogicValue get value =>
      elements.map((e) => e.value).toList(growable: false).rconcat();

  @override
  LogicValue? get previousValue => elements.any((e) => e.previousValue == null)
      ? null
      : elements.map((e) => e.previousValue!).toList(growable: false).rconcat();

  @override
  late final int width = elements.map((e) => e.width).sum;

  @override
  bool get isEmpty => width == 0;

  @override
  Logic withSet(int startIndex, Logic update) {
    final endIndex = startIndex + update.width;

    if (endIndex > width) {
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

    final newWithSet = clone();

    var index = 0;
    for (var i = 0; i < leafElements.length; i++) {
      final newElement = newWithSet.leafElements[i];
      final element = leafElements[i];

      final elementWidth = element.width;

      // if the *start* or *end* of `element` is within [startIndex, endIndex],
      // then we have to include it in `matchingElements`
      final elementStart = index;
      final elementEnd = index + elementWidth;

      final elementInRange = elementStart < endIndex && elementEnd > startIndex;

      if (elementInRange) {
        newElement <=
            element.withSet(
              max(startIndex - index, 0),
              update.getRange(
                max(index - startIndex, 0),
                min(index - startIndex + elementWidth, update.width),
              ),
            );
      } else {
        newElement <= element;
      }

      index += element.width;
    }

    return newWithSet;
  }

  @override
  void assignSubset(List<Logic> updatedSubset, {int start = 0}) {
    if (updatedSubset.length > elements.length - start) {
      throw SignalWidthMismatchException.forWidthOverflow(
        updatedSubset.length,
        elements.length - start,
      );
    }

    // Assign Logic array from `start` index to `start+updatedSubset.length`
    for (var i = 0; i < updatedSubset.length; i++) {
      elements[start + i] <= updatedSubset[i];
    }
  }

  @override
  Logic operator ~() => ~packed;

  @override
  Logic operator &(Logic other) => packed & other;

  @override
  Logic operator |(Logic other) => packed | other;

  @override
  Logic operator ^(Logic other) => packed ^ other;

  @override
  Logic operator *(dynamic other) => packed * other;

  @override
  Logic operator +(dynamic other) => packed + other;

  @override
  Logic operator -(dynamic other) => packed - other;

  @override
  Logic operator /(dynamic other) => packed / other;

  @override
  Logic operator %(dynamic other) => packed % other;

  @override
  Logic pow(dynamic exponent) => packed.pow(exponent);

  @override
  Logic operator <<(dynamic other) => packed << other;

  @override
  Logic operator >(dynamic other) => packed > other;

  @override
  Logic operator >=(dynamic other) => packed >= other;

  @override
  Logic operator >>(dynamic other) => packed >> other;

  @override
  Logic operator >>>(dynamic other) => packed >>> other;

  @override
  Logic and() => packed.and();

  @override
  Logic or() => packed.or();

  @override
  Logic xor() => packed.xor();

  @override
  late final Stream<LogicValueChanged> changed = _internalPacked.changed;

  @override
  void addChangedCallback(void Function() callback) =>
      _internalPacked.addChangedCallback(callback);

  /// An internal version of [packed] for instrumentation operations on this
  /// [LogicStructure].
  late final Logic _internalPacked = _generateInternalPacked();

  /// Generates and subscribes to be stored lazily into [_internalPacked].
  Logic _generateInternalPacked() {
    final internalPacked = Logic(width: width)..put(value);

    void updateInternalPacked() {
      internalPacked.put(value);
    }

    for (final element in elements) {
      element.glitch.listen((args) {
        updateInternalPacked();
      });
    }

    return internalPacked;
  }

  @override
  Logic eq(dynamic other) => packed.eq(other);

  @override
  Logic neq(dynamic other) => packed.neq(other);

  @override
  late final SynchronousEmitter<LogicValueChanged> glitch =
      _internalPacked.glitch;

  @override
  Logic gt(dynamic other) => packed.gt(other);

  @override
  Logic gte(dynamic other) => packed.gte(other);

  @override
  Logic lt(dynamic other) => packed.lt(other);

  @override
  Logic lte(dynamic other) => packed.lte(other);

  @override
  Logic isIn(List<dynamic> list) => packed.isIn(list);

  @override
  // Can rely on `packed` here because it must be 1 bit.
  Stream<LogicValueChanged> get negedge => packed.negedge;

  @override
  // Can rely on `packed` here because it must be 1 bit.
  Stream<LogicValueChanged> get posedge => packed.posedge;

  @override
  Future<LogicValueChanged> get nextChanged => changed.first;

  @override
  // Can rely on `packed` here because it must be 1 bit.
  Future<LogicValueChanged> get nextNegedge => packed.nextNegedge;

  @override
  // Can rely on `packed` here because it must be 1 bit.
  Future<LogicValueChanged> get nextPosedge => packed.nextPosedge;

  @override
  Logic replicate(int multiplier) => packed.replicate(multiplier);

  @override
  late final Logic reversed = packed.reversed;

  @override
  Logic abs() => packed.abs();

  @override
  Logic signExtend(int newWidth) => packed.signExtend(newWidth);

  @override
  Logic zeroExtend(int newWidth) => packed.zeroExtend(newWidth);

  @override
  Logic pad({required int atLeast, bool lsbs = true, bool fill = false}) =>
      packed.pad(atLeast: atLeast, lsbs: lsbs, fill: fill);

  // LogicStructure delegates source connection state to its element signals.
  // coverage:ignore-start
  @override
  Logic? get _srcConnection => throw UnsupportedError('Delegated to elements');
  // coverage:ignore-end

  // LogicStructure delegates source connection state to its element signals.
  // coverage:ignore-start
  @override
  set _srcConnection(Logic? srcConnection) {
    throw UnsupportedError('Delegated to elements');
  }
  // coverage:ignore-end

  // LogicStructure delegates assignment state to its element signals.
  // coverage:ignore-start
  @override
  bool get _unassignable => throw UnsupportedError('Delegated to elements');
  // coverage:ignore-end

  // LogicStructure delegates assignment state to its element signals.
  // coverage:ignore-start
  @override
  set _unassignable(bool unassignable) {
    throw UnsupportedError('Delegated to elements');
  }
  // coverage:ignore-end

  // LogicStructure delegates wire storage to its element signals.
  // coverage:ignore-start
  @override
  _Wire get _wire => throw UnsupportedError('Delegated to elements');
  // coverage:ignore-end

  // LogicStructure delegates wire storage to its element signals.
  // coverage:ignore-start
  @override
  SimulationWire? get simulationWire => null;

  @override
  set _wire(_Wire wire) {
    throw UnsupportedError('Delegated to elements');
  }
  // coverage:ignore-end

  // LogicStructure validates connections by delegating to its element signals.
  // coverage:ignore-start
  @override
  void _assertConnectable(Logic other) {
    throw UnsupportedError('Delegated to elements');
  }
  // coverage:ignore-end

  // LogicStructure connects by delegating to its element signals.
  // coverage:ignore-start
  @override
  void _connect(Logic other) {
    throw UnsupportedError('Delegated to elements');
  }
  // coverage:ignore-end

  // LogicStructure delegates destination connection state to its elements.
  // coverage:ignore-start
  @override
  Set<Logic> get _dstConnections =>
      throw UnsupportedError('Delegated to elements');
  // coverage:ignore-end

  // LogicStructure registers destination connections on its element signals.
  // coverage:ignore-start
  @override
  void _registerConnection(Logic dstConnection) {
    throw UnsupportedError('Delegated to elements');
  }
  // coverage:ignore-end

  // LogicStructure wire updates are handled by its element signals.
  // coverage:ignore-start
  @override
  void _updateWire(_Wire newWire) {
    throw UnsupportedError('Delegated to elements');
  }
  // coverage:ignore-end

  @override
  void _assertNotBuilt(String Function() describe) {
    throw UnsupportedError('Delegated to elements');
  }

  @override
  bool get _drivesBuiltModule =>
      throw UnsupportedError('Delegated to elements');

  @override
  bool _drivesBuiltOn(_Wire wire) {
    throw UnsupportedError('Delegated to elements');
  }

  @override
  LogicType selectFrom<LogicType extends Logic>(
    List<LogicType> busList, {
    dynamic defaultValue,
    LogicType Function({String? name})? outputGenerator,
    String name = 'selectFrom',
  }) =>
      packed.selectFrom(
        busList,
        defaultValue: defaultValue,
        outputGenerator: outputGenerator,
        name: name,
      );

  @override
  bool get isNet => _isNet;
  late final bool _isNet = elements.every((e) => e.isNet);

  /// Indicates whether this structure or any of its elements [isNet].
  bool get hasNets => _hasNets;
  late final bool _hasNets =
      elements.any((e) => e.isNet || (e is LogicStructure && e.hasNets)) ||
          isNet;

  /// Indicates whether this structure contains a [Const] at any depth.
  bool get hasConsts => _hasConsts;
  late final bool _hasConsts = leafElements.any((element) => element is Const);

  @override
  Iterable<Logic> get srcConnections => {
        for (final element in elements) ...element.srcConnections
      }.toList(growable: false);

  // Struct source lists are exposed through the public srcConnections getter,
  // which flattens the element signals instead of using Logic's private list.
  // coverage:ignore-start
  @override
  List<Logic> get _srcConnections => throw UnsupportedError('Unnecessary');
  // coverage:ignore-end

  // Subset-driver bookkeeping is handled by leaf element signals, not by the
  // aggregate structure wrapper.
  // coverage:ignore-start
  @override
  Map<(int, int), Logic> get _slices => throw UnsupportedError('Unnecessary');

  @override
  Object get valueIdentity => this;

  @override
  bool get _isSharedSlice => false;

  @override
  set _isSharedSlice(bool isSharedSlice) =>
      throw UnsupportedError('Unnecessary');

  @override
  LogicArray? get _subsetDriver => throw UnsupportedError('Unnecessary');
  // coverage:ignore-end

  // Subset-driver bookkeeping is handled by leaf element signals, not by the
  // aggregate structure wrapper.
  // coverage:ignore-start
  @override
  set _subsetDriver(LogicArray? _) => throw UnsupportedError('Unnecessary');
  // coverage:ignore-end

  // Unassignable-reason bookkeeping is handled by leaf element signals.
  // coverage:ignore-start
  @override
  String? get _unassignableReason =>
      throw UnsupportedError('Delegated to elements');
  // coverage:ignore-end

  // Unassignable-reason bookkeeping is handled by leaf element signals.
  // coverage:ignore-start
  @override
  set _unassignableReason(String? _) =>
      throw UnsupportedError('Delegated to elements');
  // coverage:ignore-end

  @override
  String? get _unassignableReasonText =>
      throw UnsupportedError('Delegated to elements');

  @override
  set _unassignableReasonText(String? _) =>
      throw UnsupportedError('Delegated to elements');

  @override
  String Function()? get _unassignableReasonBuilder =>
      throw UnsupportedError('Delegated to elements');

  @override
  set _unassignableReasonBuilder(String Function()? _) =>
      throw UnsupportedError('Delegated to elements');

  @override
  String toString() => 'LogicStructure(${super.toString()}): $name';
}
