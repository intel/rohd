// Copyright (C) 2021-2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// synth_logic.dart
// Definitions for signal representations during generation
//
// 2025 June
// Author: Max Korbel <max.korbel@intel.com>

import 'package:collection/collection.dart';
import 'package:meta/meta.dart';
import 'package:rohd/rohd.dart';
import 'package:rohd/src/signals/signals.dart';
import 'package:rohd/src/synthesizers/utilities/synth_enum_definition.dart';
import 'package:rohd/src/synthesizers/utilities/utilities.dart';
import 'package:rohd/src/utilities/namer.dart';
import 'package:rohd/src/utilities/sanitizer.dart';

/// Represents a logic signal in the generated code within a module.
@internal
class SynthLogic {
  /// An immutable snapshot of all represented [Logic]s, in naming-priority
  /// order.
  ///
  /// Reused between merges; previously returned snapshots remain unchanged.
  List<Logic> get logics => _logics ??= UnmodifiableListView([
        ..._reservedLogics,
        if (_constLogic != null) _constLogic!,
        ..._renameableLogics,
        ..._mergeableLogics,
        ..._unnamedLogics,
      ]);

  List<Logic>? _logics;

  /// The first represented [Logic], without materializing [logics].
  Logic get firstLogic =>
      _reservedLogics.firstOrNull ??
      _constLogic ??
      _renameableLogics.firstOrNull ??
      _mergeableLogics.firstOrNull ??
      _unnamedLogics.first;

  /// Whether [logic] is represented, without materializing [logics].
  bool _containsAlias(Logic logic) =>
      _constLogic == logic ||
      _reservedLogics.contains(logic) ||
      _renameableLogics.contains(logic) ||
      _mergeableLogics.contains(logic) ||
      _unnamedLogics.contains(logic);

  /// If this was merged and is now replaced by another, then this is non-null
  /// and points to it.
  SynthLogic? get replacement => _replacement?.replacement ?? _replacement;
  set replacement(SynthLogic? newReplacement) {
    _replacement?.replacement = newReplacement;
    _replacement = newReplacement;
  }

  /// This [SynthLogic] resolved through any [replacement] that may have
  /// occurred during merging, so that identity comparisons are consistent.
  ///
  /// Returns `this` if there is no [replacement].
  SynthLogic get resolved => replacement ?? this;

  /// Rewrites use-local references, including nested packed connection views.
  ///
  /// Unchanged references retain their identity. Neither the original views
  /// nor their signals' [replacement] links are modified.
  SynthLogic replaceReferences(Map<SynthLogic, SynthLogic> replacements) {
    final signal = resolved;
    final replacement = replacements[signal];
    if (replacement != null) {
      return replacement;
    }

    if (signal is SynthLogicConcat) {
      final parts = signal.parts
          .map((part) => part.replaceReferences(replacements))
          .toList(growable: false);
      if (!const ListEquality<SynthLogic>().equals(parts, signal.parts)) {
        return SynthLogicConcat(parts,
            parentSynthModuleDefinition: signal.parentSynthModuleDefinition);
      }
    } else if (signal is SynthLogicPackedBitReference) {
      final base = signal.packedBase.replaceReferences(replacements);
      if (!identical(base, signal.packedBase)) {
        return SynthLogicPackedBitReference(base, signal.bitIndex,
            parentSynthModuleDefinition: signal.parentSynthModuleDefinition);
      }
    } else if (signal is SynthLogicPackedRangeReference) {
      final base = signal.packedBase.replaceReferences(replacements);
      if (!identical(base, signal.packedBase)) {
        return SynthLogicPackedRangeReference(
            base, signal.lowerIndex, signal.upperIndex,
            parentSynthModuleDefinition: signal.parentSynthModuleDefinition);
      }
    }

    return this;
  }

  /// The parent [SynthModuleDefinition] that this [SynthLogic] belongs to.
  final SynthModuleDefinition parentSynthModuleDefinition;

  /// Indicates if this signal is an element of a [LogicStructure] that is a
  /// port.
  ///
  /// Note that this is distinct from a port that is an element of a
  /// [LogicStructure] that is not a port.
  ///
  /// If a [module] is provided, then it only returns true if the parent
  /// structure is a port of that [module].
  bool isStructPortElement([Module? module]) =>
      (this is! SynthLogicArrayElement) &&
      logics.any(
        (e) =>
            e.isPort &&
            e.parentStructure != null &&
            e.parentStructure!.isPort &&
            (module == null || e.parentStructure!.parentModule == module),
      );

  /// Indicates if this signal is a port, optionally for a specific [module].
  bool isPort([Module? module]) => _reservedLogics.any((logic) =>
      logic.isPort && (module == null || logic.parentModule == module));

  /// The direct replacement of this [SynthLogic].
  SynthLogic? _replacement;

  /// The width of any/all of the [logics].
  int get width => firstLogic.width;

  /// Indicates that this has a reserved name.
  bool get isReserved => _reservedLogics.isNotEmpty;

  /// Whether this contains a renameable or reserved name that must remain in
  /// generated output.
  bool get hasPreservedName =>
      _reservedLogics.isNotEmpty || _renameableLogics.isNotEmpty;

  /// All represented [Logic]s whose names are reserved in this module.
  final Set<Logic> _reservedLogics = {};

  /// All represented [Logic]s whose names are renameable in this module.
  final Set<Logic> _renameableLogics = {};

  /// A [LogicEnum] that is characteristic of any merged [LogicEnum]s into this.
  LogicEnum? get characteristicEnum => _characteristicEnum;

  /// The first [LogicEnum] merged into this [SynthLogic], if there is one.
  LogicEnum? _characteristicEnum;

  SynthEnumDefinition? get enumDefinition => _enumDefinition;
  set enumDefinition(SynthEnumDefinition? definition) {
    assert(definition != null, 'Cannot set enum definition to null.');
    assert(
        _enumDefinition == null, 'Cannot set enum definition more than once.');
    _enumDefinition = definition;
  }

  SynthEnumDefinition? _enumDefinition;

  /// [Logic]s that are marked mergeable.
  final Set<Logic> _mergeableLogics = {};

  /// [Logic]s that are unnamed.
  final Set<Logic> _unnamedLogics = {};

  /// The [Logic] whose value represents a constant, if there is one.
  Const? _constLogic;

  /// Whether this represents an entirely floating [Const].
  ///
  /// Floating assignments can be omitted for nets, but logic variables may
  /// require an explicit assignment to preserve `z` instead of undriven `x`.
  bool get isFloatingConstant => _constLogic?.value.isFloating ?? false;

  /// Whether this represents a constant.
  bool get isConstant => _constLogic != null;

  /// Creates a use-local constant representation with [enumType]'s metadata.
  ///
  /// The shared source and its other consumers retain their original type.
  SynthLogic constantWithEnumType(LogicEnum enumType) {
    final constant = _constLogic;
    if (constant == null || !enumType.mapping.containsValue(constant.value)) {
      throw StateError('Constant is not representable by ${enumType.mapping}.');
    }
    return SynthLogic(constant.clone(),
        parentSynthModuleDefinition: parentSynthModuleDefinition)
      .._characteristicEnum = enumType;
  }

  /// Whether this represents a net.
  bool get isNet {
    final logic = firstLogic;
    return logic.isNet || (isArray && (logic as BaseLogicArray).isNet);
  }

  /// Whether this represents an enum.
  bool get isEnum => characteristicEnum != null;

  /// If set, then this should never pick the constant as the name.
  bool get constNameDisallowed => _constNameDisallowed;
  bool _constNameDisallowed;

  /// Whether this signal should be declared.
  bool get needsDeclaration =>
      !(isConstant && !_constNameDisallowed) && !declarationCleared;

  /// Whether this signal's declaration has been cleared (via
  /// [clearDeclaration]).
  bool get declarationCleared => _declarationCleared;
  bool _declarationCleared = false;

  /// Clears the declaration requirement for this [SynthLogic].
  ///
  /// Note that this can also apply to array elements.
  void clearDeclaration() {
    _declarationCleared = true;
  }

  /// Indicates if this signal definition can be cleared via [clearDeclaration].
  ///
  /// If it is `false`, then this signal cannot be cleared.  If `true`, there
  /// may be additional conditions that prevent clearing.
  bool get isClearable => mergeable;

  /// The source connections to any [Logic] in this [SynthLogic] which are not
  /// also contained within this [SynthLogic].
  Iterable<Logic> get srcConnections {
    final containedLogics = logics.toSet();
    return logics
        .map((e) => e.srcConnections)
        .flattened
        .where((e) => !containedLogics.contains(e));
  }

  /// The destination connections to any [Logic] in this [SynthLogic] which are
  /// not also contained within this [SynthLogic].
  Iterable<Logic> get dstConnections {
    final containedLogics = logics.toSet();
    return logics
        .map((e) => e.dstConnections)
        .flattened
        .where((e) => !containedLogics.contains(e));
  }

  /// Indicates if there are any [dstConnections] present in
  /// [parentSynthModuleDefinition].
  bool hasDstConnectionsPresent() =>
      logics.any(
        (logic) =>
            logic is Const || // in case of net, could be const dest
            (logic.isInput || logic.isInOut) &&
                parentSynthModuleDefinition.isSubmoduleAndPresent(
                  logic.parentModule,
                ),
      ) ||
      dstConnections.any(
        parentSynthModuleDefinition.logicHasPresentSynthLogic,
      ) ||
      // Net reverse traversal is a defensive fallback for bidirectional
      // connection reduction; public tests cover net synthesis outcomes.
      // coverage:ignore-start
      (isNet &&
          srcConnections.any(
            parentSynthModuleDefinition.logicHasPresentSynthLogic,
          ));
  // coverage:ignore-end

  /// Indicates if there are any [srcConnections] present in
  /// [parentSynthModuleDefinition].
  bool hasSrcConnectionsPresent() =>
      logics.any(
        (logic) =>
            logic is Const ||
            (logic.isOutput || logic.isInOut) &&
                parentSynthModuleDefinition.isSubmoduleAndPresent(
                  logic.parentModule,
                ),
      ) ||
      srcConnections.any(
        parentSynthModuleDefinition.logicHasPresentSynthLogic,
      ) ||
      // Net reverse traversal is a defensive fallback for bidirectional
      // connection reduction; public tests cover net synthesis outcomes.
      // coverage:ignore-start
      (isNet &&
          dstConnections.any(
            parentSynthModuleDefinition.logicHasPresentSynthLogic,
          ));
  // coverage:ignore-end

  /// Whether this can be merged without preserving its name or value literal.
  ///
  /// A non-mergeable signal can adopt a mergeable one. Two non-mergeable
  /// signals can merge only under the pair-specific exceptions in [tryMerge],
  /// without making the resulting signal clearable.
  bool get mergeable => !hasPreservedName && _constLogic == null;

  /// True only if this represents a [BaseLogicArray].
  final bool isArray;

  /// The chosen name of this.
  ///
  /// Must call [pickName] before this is accessible.
  String get name {
    assert(_name != null, 'Name has not been picked for $this.');
    assert(
      _replacement == null,
      'If this has been replaced, then we should not be getting its name.',
    );
    // Names are sanitized when picked; this assertion catches future direct
    // mutation of private name state.
    // coverage:ignore-start
    assert(
      isConstant || Sanitizer.isSanitary(_name!),
      'Signal names should be sanitary, but found $_name.',
    );
    // coverage:ignore-end

    return _name!;
  }

  /// Returns a reference to the inclusive packed range within this signal.
  ///
  /// Subclasses that already represent a selected portion of another signal
  /// override this to compose the ranges rather than emit chained part
  /// selects. A range covering the entire signal is rendered as [name].
  String rangeName(int lowerIndex, int upperIndex) {
    assert(lowerIndex >= 0, 'Range lower index must not be negative.');
    assert(upperIndex >= lowerIndex, 'Range must not be reversed.');
    assert(upperIndex < width, 'Range must fit within the signal.');
    if (lowerIndex == 0 && upperIndex == width - 1) {
      return name;
    }
    return '$name${_packedRangeSuffix(lowerIndex, upperIndex)}';
  }

  /// The chosen name of this, or `null` if a name has not been picked or this
  /// has been replaced.
  String? get nameOrNull {
    if (_name == null || _replacement != null) {
      return null;
    }

    assert(
      isConstant || Sanitizer.isSanitary(_name!),
      'Signal names should be sanitary, but found $_name.',
    );

    return _name;
  }

  /// The name of this, if it has been picked.
  String? _name;

  /// Stable identity for naming a signal fabricated during synthesis.
  final Object? _generatedNameKey;

  /// Picks a [name] using the module's signal namer.
  ///
  /// Must be called exactly once.
  void pickName() {
    assert(_name == null, 'Should only pick a name once.');

    _name = _findName();
  }

  /// Picks a stable name for a signal fabricated during synthesis.
  void pickGeneratedName(Object key, {required String initialName}) {
    assert(_name == null, 'Should only pick a name once.');

    _name = parentSynthModuleDefinition.module.namer.identifierNameOf(
      key,
      initialName: initialName,
    );
  }

  /// Finds the best name from the collection of [Logic]s.
  ///
  /// Delegates to signal namer which handles constant value naming, priority
  /// selection, and uniquification via the module's shared namespace.
  String _findName() {
    if (isConstant &&
        !_constNameDisallowed &&
        isEnum &&
        parentSynthModuleDefinition.generateEnums) {
      return enumDefinition!.enumToNameMapping[characteristicEnum!
          .mapping.entries
          .firstWhere((entry) => entry.value == _constLogic!.value)
          .key]!;
    }

    final generatedNameKey = _generatedNameKey;
    if (generatedNameKey != null) {
      return parentSynthModuleDefinition.module.namer.identifierNameOf(
          generatedNameKey,
          initialName: Namer.baseName(firstLogic));
    }

    return parentSynthModuleDefinition.module.namer.signalNameOfBest(
      logics,
      constValue: _constLogic,
      constNameDisallowed: _constNameDisallowed,
    );
  }

  /// Creates an instance to represent [initialLogic] and any that merge
  /// into it.
  ///
  /// [generatedNameKey] provides stable naming for synthesized use-local
  /// signals.
  SynthLogic(
    Logic initialLogic, {
    required this.parentSynthModuleDefinition,
    Naming? namingOverride,
    bool constNameDisallowed = false,
    Object? generatedNameKey,
  })  : isArray = initialLogic is BaseLogicArray,
        _generatedNameKey = generatedNameKey,
        _constNameDisallowed = constNameDisallowed {
    _addLogic(initialLogic, namingOverride: namingOverride);
  }

  /// Returns `null` if the merge did not occur, and a pair of the `removed` and
  /// `kept` [SynthLogic]s otherwise.
  ///
  /// The caller must establish whole-signal equivalence through connectivity.
  /// Preserved signals may share a declaration when all their preserved base
  /// names match before uniquification. This does not permit merging distinct
  /// module ports, array elements, or other non-owning signal references.
  static ({SynthLogic removed, SynthLogic kept})? tryMerge(
    SynthLogic a,
    SynthLogic b,
  ) {
    assert(a != b, 'Cannot merge a SynthLogic with itself.');

    if (a.isArray != b.isArray) {
      return null;
    }
    if (a.isArray && !_arrayRepresentationsCompatible(a, b)) {
      return null;
    }
    if (a.isEnum && b.isEnum && !_enumTypesCompatible(a, b)) {
      return null;
    }

    if (_constantsMergeable(a, b)) {
      // case to avoid things like a constant assigned to another constant
      a.adopt(b);
      return (removed: b, kept: a);
    }

    if (a.isNet != b.isNet) {
      // do not merge nets with non-nets
      return null;
    }

    if ((a.isEnum && b.isConstant) || (b.isEnum && a.isConstant)) {
      if (!_enumAndConstMergeable(a, b)) {
        return null;
      }
      a.adopt(b);
      return (removed: b, kept: a);
    }

    if (!a.mergeable && !b.mergeable) {
      if (!_preservedNamesMergeable(a, b)) {
        return null;
      }

      a.adopt(b);
      return (removed: b, kept: a);
    }

    if (b.mergeable) {
      a.adopt(b);
      return (removed: b, kept: a);
    } else {
      b.adopt(a);
      return (removed: a, kept: b);
    }
  }

  /// Indicates whether two constants can be merged.
  static bool _constantsMergeable(SynthLogic a, SynthLogic b) =>
      a.isConstant &&
      b.isConstant &&
      a.isEnum == b.isEnum &&
      (!a.isEnum || _enumTypesCompatible(a, b)) &&
      a._constLogic!.value == b._constLogic!.value &&
      !a._constNameDisallowed &&
      !b._constNameDisallowed;

  /// Indicates whether two enum representations have compatible types.
  static bool _enumTypesCompatible(SynthLogic a, SynthLogic b) {
    assert(a.isEnum && b.isEnum, 'Both signals must represent enums.');
    final aEnum = a.characteristicEnum!;
    final bEnum = b.characteristicEnum!;
    return aEnum.isEquivalentTypeTo(bEnum) &&
        !(aEnum.reserveDefinitionName &&
            bEnum.reserveDefinitionName &&
            aEnum.definitionName != bEnum.definitionName);
  }

  /// Indicates whether [a] and [b] are an enum and a legal enum constant.
  static bool _enumAndConstMergeable(SynthLogic a, SynthLogic b) {
    final constantLogic = a.isConstant ? a : b;
    return a.isEnum &&
        b.isEnum &&
        _enumTypesCompatible(a, b) &&
        constantLogic.isConstant &&
        !a.constNameDisallowed &&
        !b.constNameDisallowed &&
        !a.isPort(a.parentSynthModuleDefinition.module) &&
        !b.isPort(b.parentSynthModuleDefinition.module) &&
        a.characteristicEnum!.mapping.values
            .contains(constantLogic._constLogic!.value);
  }

  /// Whether whole signals can merge without losing any preserved base name.
  ///
  /// Only owning [SynthLogic] instances qualify; subclasses may forbid merging
  /// for structural reasons unrelated to naming. Arrays must have identical
  /// declaration shapes, not merely equal total widths.
  static bool _preservedNamesMergeable(SynthLogic a, SynthLogic b) {
    if (a.runtimeType != SynthLogic ||
        b.runtimeType != SynthLogic ||
        a.parentSynthModuleDefinition != b.parentSynthModuleDefinition ||
        !a.hasPreservedName ||
        !b.hasPreservedName ||
        a.isConstant ||
        b.isConstant ||
        a.isNet != b.isNet ||
        a.width != b.width ||
        a.isArray != b.isArray ||
        (a.isPort(a.parentSynthModuleDefinition.module) &&
            b.isPort(b.parentSynthModuleDefinition.module))) {
      return false;
    }

    if (a.isArray && !_arrayRepresentationsCompatible(a, b)) {
      return false;
    }

    final preservedLogics = [
      ...a._reservedLogics,
      ...a._renameableLogics,
      ...b._reservedLogics,
      ...b._renameableLogics,
    ];
    final name = Namer.baseName(preservedLogics.first);
    return preservedLogics.every((logic) => Namer.baseName(logic) == name);
  }

  /// Whether two array signals have compatible declarations and element trees.
  static bool _arrayRepresentationsCompatible(SynthLogic a, SynthLogic b) =>
      _arrayLayoutsCompatible(
        a.firstLogic as BaseLogicArray,
        b.firstLogic as BaseLogicArray,
      );

  static bool _arrayLayoutsCompatible(
    BaseLogicArray a,
    BaseLogicArray b,
  ) {
    if (a.elementWidth != b.elementWidth ||
        a.numUnpackedDimensions != b.numUnpackedDimensions ||
        !const ListEquality<int>().equals(a.dimensions, b.dimensions) ||
        a.elements.length != b.elements.length) {
      return false;
    }
    if (a.elements.isEmpty) {
      return true;
    }
    return _elementLayoutsCompatible(a.elements.first, b.elements.first);
  }

  static bool _elementLayoutsCompatible(Logic a, Logic b) {
    if (a.width != b.width || a.isNet != b.isNet) {
      return false;
    }
    if (a is BaseLogicArray || b is BaseLogicArray) {
      return a is BaseLogicArray &&
          b is BaseLogicArray &&
          _arrayLayoutsCompatible(a, b);
    }
    if (a is LogicStructure || b is LogicStructure) {
      if (a is! LogicStructure ||
          b is! LogicStructure ||
          a.runtimeType != b.runtimeType ||
          a.elements.length != b.elements.length) {
        return false;
      }
      return a.elements.indexed.every((entry) {
        final other = b.elements[entry.$1];
        return entry.$2.name == other.name &&
            _elementLayoutsCompatible(entry.$2, other);
      });
    }
    return true;
  }

  /// Merges [other] to be represented by `this` instead, and updates the
  /// [other] that it has been replaced.
  ///
  /// If [force] is `true`, then it will adopt even if both are non-mergeable.
  void adopt(SynthLogic other, {bool force = false}) {
    assert(
      force ||
          other.mergeable ||
          _constantsMergeable(this, other) ||
          _enumAndConstMergeable(this, other) ||
          _preservedNamesMergeable(this, other),
      'Cannot merge a non-mergeable into this.',
    );
    assert(other.isArray == isArray, 'Cannot merge arrays and non-arrays');
    // Merge candidates are width-checked before this private helper is called.
    // coverage:ignore-start
    assert(
      other.width == width,
      'Cannot merge logics of different widths: $width vs ${other.width}',
    );
    // coverage:ignore-end
    assert(
      other != this,
      'Suspicious attempt to merge a SynthLogic into itself.',
    );

    _constNameDisallowed |= other._constNameDisallowed;

    // only take one of the other's items if we don't have it already
    _constLogic ??= other._constLogic;
    if (other._characteristicEnum?.reserveDefinitionName ?? false) {
      assert(
        _characteristicEnum == null ||
            !_characteristicEnum!.reserveDefinitionName ||
            _characteristicEnum!.definitionName ==
                other._characteristicEnum!.definitionName,
        'Cannot merge enums with conflicting reserved definition names.',
      );
      _characteristicEnum = other._characteristicEnum;
    } else {
      _characteristicEnum ??= other._characteristicEnum;
    }

    // the rest, take them all
    _reservedLogics.addAll(other._reservedLogics);
    _renameableLogics.addAll(other._renameableLogics);
    _mergeableLogics.addAll(other._mergeableLogics);
    _unnamedLogics.addAll(other._unnamedLogics);
    _logics = null;

    // keep track that it was replaced by this
    other
      .._logics = null
      ..replacement = this;
  }

  /// Adds a new [logic] to be represented by this.
  void _addLogic(Logic logic, {Naming? namingOverride}) {
    _logics = null;
    final naming = namingOverride ?? logic.naming;
    if (logic is Const) {
      _constLogic = logic;
    } else {
      switch (naming) {
        case Naming.reserved:
          _reservedLogics.add(logic);
        case Naming.renameable:
          _renameableLogics.add(logic);
        case Naming.mergeable:
          _mergeableLogics.add(logic);
        case Naming.unnamed:
          _unnamedLogics.add(logic);
      }
    }

    if (logic is LogicEnum) {
      assert(characteristicEnum?.isEquivalentTypeTo(logic) ?? true,
          'Cannot add a LogicEnum that is not equivalent to the existing one.');

      if (logic.reserveDefinitionName) {
        // if the added `logic` reserves its definition name, then we
        // should use it as the characteristic enum
        assert(
          _characteristicEnum == null ||
              !_characteristicEnum!.reserveDefinitionName ||
              logic.definitionName == _characteristicEnum!.definitionName,
          'Cannot add a LogicEnum that reserves its definition name, but has a '
          'different definition name than the existing characteristic enum.',
        );
        _characteristicEnum = logic;
      }

      _characteristicEnum ??= logic;
    }
  }

  @override
  String toString() => '${_name == null ? 'null' : '"$name"'}, '
      'logics contained: ${logics.map(Namer.baseName).toList()}';

  /// Provides a definition for a range in SV from a width.
  static String _widthToRangeDef(int width, {bool forceRange = false}) {
    if (width > 1 || forceRange) {
      return '[${width - 1}:0]';
    } else {
      return '';
    }
  }

  /// Computes the name of the signal at declaration time with appropriate
  /// dimensions included.
  String definitionName({bool useEnumType = true}) {
    if (isEnum && useEnumType) {
      return name;
    }

    String packedDims;
    String unpackedDims;

    // we only use this for dimensions, so first is fine
    final logic = firstLogic;

    if (isArray) {
      final logicArr = logic as BaseLogicArray;
      if (logicArr.elementWidth == 0 ||
          logicArr.dimensions.any((dimension) => dimension == 0)) {
        throw SynthException(
          'SystemVerilog cannot represent zero-width array '
          '${logicArr.name} with dimensions ${logicArr.dimensions} and '
          'element width ${logicArr.elementWidth}.',
        );
      }

      final packedDimsBuf = StringBuffer();
      final unpackedDimsBuf = StringBuffer();

      final dims = logicArr.dimensions;
      for (var i = 0; i < dims.length; i++) {
        final dim = dims[i];
        final dimStr = _widthToRangeDef(dim, forceRange: true);
        if (i < logicArr.numUnpackedDimensions) {
          unpackedDimsBuf.write(dimStr);
        } else {
          packedDimsBuf.write(dimStr);
        }
      }

      packedDimsBuf.write(_widthToRangeDef(logicArr.elementWidth));

      packedDims = packedDimsBuf.toString();
      unpackedDims = unpackedDimsBuf.toString();
    } else {
      packedDims = _widthToRangeDef(logic.width);
      unpackedDims = '';
    }

    return [
      packedDims,
      name,
      unpackedDims,
    ].where((e) => e.isNotEmpty).join(' ');
  }
}

/// A non-owning, most-significant-part-first concatenation of signals.
///
/// Used for port connections spanning several signals or selections. It has
/// no independent declaration or name: backends must interpret [parts] as
/// connections to existing storage, not allocate a new signal for this view.
/// Dependency accounting must likewise follow the parts.
@internal
class SynthLogicConcat extends SynthLogic {
  /// The ordered signals or selections comprising the connection.
  final List<SynthLogic> parts;

  /// Creates a connection view over [parts], from most to least significant.
  SynthLogicConcat(List<SynthLogic> parts,
      {required super.parentSynthModuleDefinition})
      : parts = List.unmodifiable(parts),
        super(Logic(width: parts.fold(0, (width, part) => width + part.width)));

  @override
  bool get needsDeclaration => false;

  @override
  bool get mergeable => false;
}

/// A non-owning reference to one bit of a packed [SynthLogic].
///
/// This exists for port mappings that must render an indexed packed signal,
/// such as `.result(bus[7])`. It has no declaration or independently selected
/// name; [name] is always derived from [packedBase] and [bitIndex].
class SynthLogicPackedBitReference extends SynthLogic {
  /// The packed signal containing the referenced bit.
  final SynthLogic packedBase;

  /// The bit selected from [packedBase].
  final int bitIndex;

  /// Creates a reference to [bitIndex] of [packedBase].
  SynthLogicPackedBitReference(
    this.packedBase,
    this.bitIndex, {
    required super.parentSynthModuleDefinition,
  })  : assert(
          !packedBase.isArray,
          'Packed reference base must not be an array.',
        ),
        assert(
          !packedBase.isConstant,
          'Packed reference base must not be a constant.',
        ),
        assert(bitIndex >= 0, 'Packed reference index must not be negative.'),
        assert(
          bitIndex < packedBase.width,
          'Packed reference index must fit within its base.',
        ),
        super(Logic());

  @override
  bool get isNet => packedBase.resolved.isNet;

  @override
  bool get needsDeclaration => false;

  @override
  bool get mergeable => false;

  @override
  bool isPort([Module? module]) => packedBase.resolved.isPort(module);

  @override
  bool hasSrcConnectionsPresent() =>
      packedBase.resolved.hasSrcConnectionsPresent();

  @override
  bool hasDstConnectionsPresent() =>
      packedBase.resolved.hasDstConnectionsPresent();

  @override
  String get name {
    final resolvedBase = packedBase.resolved;
    assert(
      bitIndex < resolvedBase.width,
      'Packed reference index must fit within its resolved base.',
    );
    final reference = resolvedBase.rangeName(bitIndex, bitIndex);
    // Base names are sanitized when picked; this catches future direct mutation
    // of private synthesis state.
    // coverage:ignore-start
    assert(
      Sanitizer.isSanitary(resolvedBase.name.split('[').first),
      'Packed reference base should be sanitary, but found $reference.',
    );
    // coverage:ignore-end
    return reference;
  }

  @override
  String? get nameOrNull {
    final resolvedBase = packedBase.resolved;
    final baseName = resolvedBase.nameOrNull;
    if (baseName == null) {
      return null;
    }
    return resolvedBase.width == 1 && bitIndex == 0
        ? baseName
        : '$baseName[$bitIndex]';
  }

  @override
  String rangeName(int lowerIndex, int upperIndex) {
    assert(
      lowerIndex == 0 && upperIndex == 0,
      'A packed bit reference only contains bit zero.',
    );
    return name;
  }
}

/// A non-owning reference to a range of a packed [SynthLogic].
///
/// This exists for port mappings that must render a selected packed range,
/// such as `.data(dataOut[41:40])`.
class SynthLogicPackedRangeReference extends SynthLogic {
  /// The packed signal containing the referenced range.
  final SynthLogic packedBase;

  /// The least-significant selected bit in [packedBase].
  final int lowerIndex;

  /// The most-significant selected bit in [packedBase].
  final int upperIndex;

  /// Creates a reference to `[upperIndex:lowerIndex]` of [packedBase].
  SynthLogicPackedRangeReference(
    this.packedBase,
    this.lowerIndex,
    this.upperIndex, {
    required super.parentSynthModuleDefinition,
  })  : assert(
            !packedBase.isArray, 'Packed reference base must not be an array.'),
        assert(
          !packedBase.isConstant,
          'Packed reference base must not be a constant.',
        ),
        assert(lowerIndex >= 0, 'Packed reference index must not be negative.'),
        assert(
          upperIndex >= lowerIndex,
          'Packed reference range must not be reversed.',
        ),
        assert(
          upperIndex < packedBase.width,
          'Packed reference index must fit within its base.',
        ),
        super(Logic(width: upperIndex - lowerIndex + 1));

  @override
  bool get isNet => packedBase.resolved.isNet;

  @override
  bool get needsDeclaration => false;

  @override
  bool get mergeable => false;

  @override
  bool isPort([Module? module]) => packedBase.resolved.isPort(module);

  @override
  bool hasSrcConnectionsPresent() =>
      packedBase.resolved.hasSrcConnectionsPresent();

  @override
  bool hasDstConnectionsPresent() =>
      packedBase.resolved.hasDstConnectionsPresent();

  @override
  String get name {
    final resolvedBase = packedBase.resolved;
    assert(
      upperIndex < resolvedBase.width,
      'Packed reference index must fit within its resolved base.',
    );
    final reference = resolvedBase.rangeName(lowerIndex, upperIndex);
    assert(
      Sanitizer.isSanitary(resolvedBase.name.split('[').first),
      'Packed reference base should be sanitary, but found $reference.',
    );
    return reference;
  }

  @override
  String? get nameOrNull {
    final resolvedBase = packedBase.resolved;
    final baseName = resolvedBase.nameOrNull;
    if (baseName == null) {
      return null;
    }
    return lowerIndex == 0 && upperIndex == resolvedBase.width - 1
        ? baseName
        : '$baseName[$upperIndex:$lowerIndex]';
  }

  @override
  String rangeName(int lowerIndex, int upperIndex) {
    assert(lowerIndex >= 0, 'Range lower index must not be negative.');
    assert(upperIndex >= lowerIndex, 'Range must not be reversed.');
    assert(upperIndex < width, 'Range must fit within the reference.');
    return packedBase.resolved.rangeName(
      this.lowerIndex + lowerIndex,
      this.lowerIndex + upperIndex,
    );
  }
}

/// Represents an element of a [BaseLogicArray].
///
/// Does not fully override or properly implement all characteristics of
/// [SynthLogic], so this should be used cautiously.
class SynthLogicArrayElement extends SynthLogic {
  /// The [SynthLogic] tracking the direct parent array.
  SynthLogic get parentArray =>
      parentSynthModuleDefinition.getSynthLogic(logic.parentStructure)!;

  @override
  bool get needsDeclaration => false;

  @override
  bool get mergeable =>
      // we can't merge elements of arrays safely, we could lose an assignment
      false;

  @override
  bool isPort([Module? module]) =>
      super.isPort(module) ||
      // we cannot just use `super.isPort` since we can't rely on only using
      // `_reservedLogics`
      logics.any(
        (l) => l.isPort && (module == null || l.parentModule == module),
      ) ||
      parentArray.isPort(module);

  @override
  bool get isClearable =>
      !isPort(parentSynthModuleDefinition.module) && parentArray.isClearable;

  @override
  bool hasSrcConnectionsPresent() =>
      super.hasSrcConnectionsPresent() ||
      (parentArray is! SynthLogicArrayElement && // in case merge with non array
          parentArray.hasSrcConnectionsPresent());

  @override
  bool hasDstConnectionsPresent() =>
      super.hasDstConnectionsPresent() ||
      (parentArray is! SynthLogicArrayElement && // in case merge with non array
          parentArray.hasDstConnectionsPresent());

  @override
  void adopt(SynthLogic other, {bool force = false}) {
    super.adopt(other, force: force);

    // in case we're merging array elements with a force or something, and maybe
    // there was a renameable in there instead of mergeable or something, then
    // we need to make sure it still gets in there.
    if (force) {
      for (final otherLogic in other.logics) {
        if (!_containsAlias(otherLogic)) {
          _mergeableLogics.add(otherLogic);
          _logics = null;
        }
      }
      other._logics = null;
    }
  }

  @override
  String get name => logic is BaseLogicArray &&
          logic.parentStructure is! BaseLogicArray &&
          !logic.isNet
      ? super.name
      : _synthArrayReferenceName(logic, parentSynthModuleDefinition);

  @override
  String rangeName(int lowerIndex, int upperIndex) => _synthArrayReferenceName(
        logic,
        parentSynthModuleDefinition,
        lowerIndex: lowerIndex,
        upperIndex: upperIndex,
      );

  @override
  String? get nameOrNull {
    final resolvedParent = parentArray.replacement ?? parentArray;
    final parentArrayName = resolvedParent.nameOrNull;
    return parentArrayName == null
        ? null
        : (logic.parentStructure! as BaseLogicArray).dimensions.isEmpty
            ? parentArrayName
            : '$parentArrayName[${logic.arrayIndex!}]';
  }

  /// The element of the [parentArray].
  final Logic logic;

  /// Creates an instance of an element of a [BaseLogicArray].
  SynthLogicArrayElement(
    this.logic, {
    required super.parentSynthModuleDefinition,
  })  : assert(
          logic.isArrayMember,
          'Should only be used for elements in a BaseLogicArray',
        ),
        super(logic) {
    // make sure we have created the synthLogic for the parent array
    parentArray;
  }

  @override
  String toString() => '${_name == null ? 'null' : '"$name"'},'
      ' parentArray=($parentArray), element ${logic.arrayIndex}, logic: $logic'
      ' logics contained: ${logics.map((e) => e.name).toList()}';
}

/// Represents a scalar field within a structured [BaseLogicArray] element.
///
/// The field has no standalone declaration: it is selected from the packed
/// array element that contains it.
@internal
class SynthLogicArrayStructureElement extends SynthLogic {
  /// The scalar field represented by this synthesized signal.
  final Logic logic;

  /// The synthesized nearest array containing [logic].
  SynthLogic get parentArray {
    var parent = logic.parentStructure;
    while (parent != null && parent is! BaseLogicArray) {
      parent = parent.parentStructure;
    }
    if (parent == null) {
      throw StateError('Structured array field has no array ancestor.');
    }
    return parentSynthModuleDefinition.getSynthLogic(parent)!;
  }

  /// The synthesized outermost array ancestor containing [logic].
  SynthLogic get rootArray {
    BaseLogicArray? rootArray;
    var parent = logic.parentStructure;
    while (parent != null) {
      if (parent is BaseLogicArray) {
        rootArray = parent;
      }
      parent = parent.parentStructure;
    }
    if (rootArray == null) {
      throw StateError('Structured array field has no array ancestor.');
    }
    return parentSynthModuleDefinition.getSynthLogic(rootArray)!;
  }

  @override
  bool get needsDeclaration => false;

  @override
  bool get mergeable => false;

  @override
  bool isPort([Module? module]) => rootArray.isPort(module);

  @override
  bool hasSrcConnectionsPresent() =>
      super.hasSrcConnectionsPresent() || rootArray.hasSrcConnectionsPresent();

  @override
  bool hasDstConnectionsPresent() =>
      super.hasDstConnectionsPresent() || rootArray.hasDstConnectionsPresent();

  @override
  String get name =>
      _synthArrayReferenceName(logic, parentSynthModuleDefinition);

  @override
  String rangeName(int lowerIndex, int upperIndex) => _synthArrayReferenceName(
        logic,
        parentSynthModuleDefinition,
        lowerIndex: lowerIndex,
        upperIndex: upperIndex,
      );

  /// Creates a synthesized reference for a scalar structured-array field.
  SynthLogicArrayStructureElement(
    this.logic, {
    required super.parentSynthModuleDefinition,
  })  : assert(
          _arrayLeafAncestor(logic) != null,
          'Structured array field must have an array ancestor',
        ),
        super(logic);

  /// Returns the configured array leaf that contains [logic], if any.
  static Logic? _arrayLeafAncestor(Logic logic) {
    var current = logic;
    var parent = current.parentStructure;
    while (parent != null) {
      if (parent is BaseLogicArray) {
        return current;
      }
      current = parent;
      parent = current.parentStructure;
    }
    return null;
  }
}

/// Renders an array descendant using the declaration shape of its root array.
///
/// Nested arrays are represented as packed payloads of the root element, so
/// their coordinates become a packed range instead of additional SV indices.
String _synthArrayReferenceName(
  Logic target,
  SynthModuleDefinition parentSynthModuleDefinition, {
  int? lowerIndex,
  int? upperIndex,
}) {
  assert(
    (lowerIndex == null) == (upperIndex == null),
    'Both range bounds must be provided together.',
  );
  assert(
    lowerIndex == null || lowerIndex >= 0,
    'Range lower index must not be negative.',
  );
  assert(
    upperIndex == null ||
        (upperIndex >= lowerIndex! && upperIndex < target.width),
    'Range must be ordered and fit within its target.',
  );

  var current = target;
  BaseLogicArray? rootArray;
  while (current.parentStructure != null) {
    final parent = current.parentStructure!;
    if (parent is BaseLogicArray) {
      rootArray = parent;
    }
    current = parent;
  }
  if (rootArray == null) {
    throw StateError('Array descendant has no array ancestor.');
  }

  final nestedArray =
      rootArray.isNet ? null : _nearestNestedArray(target, rootArray);
  if (nestedArray != null) {
    return _synthRepresentedArrayReference(
      target,
      nestedArray,
      parentSynthModuleDefinition,
      lowerIndex: lowerIndex,
      upperIndex: upperIndex,
    );
  }

  return _synthRepresentedArrayReference(
    target,
    rootArray,
    parentSynthModuleDefinition,
    lowerIndex: lowerIndex,
    upperIndex: upperIndex,
  );
}

/// Renders [target] relative to the declaration represented by [array].
String _synthRepresentedArrayReference(
  Logic target,
  BaseLogicArray array,
  SynthModuleDefinition parentSynthModuleDefinition, {
  int? lowerIndex,
  int? upperIndex,
}) {
  final indices = <int>[];
  var current = target;
  while (!identical(current, array)) {
    if (current.isArrayMember &&
        (current.parentStructure! as BaseLogicArray).dimensions.isNotEmpty) {
      indices.add(current.arrayIndex!);
    }
    current = current.parentStructure!;
  }
  final orderedIndices = indices.reversed.toList(growable: false);
  final arrayRank = array.dimensions.length;
  final arraySynth = parentSynthModuleDefinition.getSynthLogic(array)!;
  final arrayName = arraySynth.replacement?.name ?? arraySynth.name;
  if (orderedIndices.length < arrayRank) {
    if (target is! BaseLogicArray) {
      throw StateError('Array descendant is missing declared array indices.');
    }
    final partialReference =
        '$arrayName${orderedIndices.map((index) => '[$index]').join()}';
    return lowerIndex == null
        ? partialReference
        : '$partialReference${_packedRangeSuffix(lowerIndex, upperIndex!)}';
  }

  final declarationIndices =
      orderedIndices.take(arrayRank).map((index) => '[$index]').join();
  final arrayElement = _arrayElementAt(array, orderedIndices, arrayRank);
  // One-bit elements are declared without an element dimension, so a field or
  // bit of one is the element itself.
  if ((identical(target, arrayElement) && lowerIndex == null) ||
      array.elementWidth == 1) {
    return '$arrayName$declarationIndices';
  }

  final offset = _packedOffset(arrayElement, target);
  final lower = offset + (lowerIndex ?? 0);
  final upper = offset + (upperIndex ?? target.width - 1);
  final range = _packedRangeSuffix(lower, upper);
  final rendered = '$arrayName$declarationIndices$range';
  assert(
    Sanitizer.isSanitary(arrayName),
    'Array name should be sanitary, but found $rendered',
  );
  return rendered;
}

String _packedRangeSuffix(int lowerIndex, int upperIndex) =>
    upperIndex == lowerIndex ? '[$lowerIndex]' : '[$upperIndex:$lowerIndex]';

/// Finds the nearest nested array that is an array-valued structure field.
BaseLogicArray? _nearestNestedArray(
  Logic target,
  BaseLogicArray rootArray,
) {
  var current = target;
  while (true) {
    if (current is BaseLogicArray &&
        !identical(current, rootArray) &&
        current.parentStructure is LogicStructure &&
        current.parentStructure is! BaseLogicArray) {
      return current;
    }
    final parent = current.parentStructure;
    if (parent == null) {
      return null;
    }
    current = parent;
  }
}

/// Finds the root element containing a target from row-major array indices.
Logic _arrayElementAt(
  BaseLogicArray rootArray,
  List<int> indices,
  int rootRank,
) {
  Logic current = rootArray;
  for (final index in indices.take(rootRank)) {
    current = (current as LogicStructure).elements[index];
  }
  return current;
}

/// Returns the packed offset of [target] within [container].
int _packedOffset(Logic container, Logic target) {
  if (identical(container, target)) {
    return 0;
  }
  if (container is! LogicStructure) {
    throw StateError('Target is not contained in ${container.name}.');
  }

  var offset = 0;
  for (final element in container.elements) {
    if (_containsLogic(element, target)) {
      return offset + _packedOffset(element, target);
    }
    offset += element.width;
  }
  throw StateError('Target is not contained in ${container.name}.');
}

bool _containsLogic(Logic container, Logic target) {
  if (identical(container, target)) {
    return true;
  }
  return container is LogicStructure &&
      container.elements.any((element) => _containsLogic(element, target));
}
