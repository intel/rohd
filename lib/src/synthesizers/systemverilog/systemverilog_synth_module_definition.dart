// Copyright (C) 2021-2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// systemverilog_synth_module_definition.dart
// Definition for SystemVerilogSynthModuleDefinition
//
// 2025 June
// Author: Max Korbel <max.korbel@intel.com>

import 'dart:collection';

import 'package:collection/collection.dart';
import 'package:rohd/rohd.dart';
import 'package:rohd/src/signals/signals.dart';
import 'package:rohd/src/synthesizers/systemverilog/systemverilog_synth_sub_module_instantiation.dart';
import 'package:rohd/src/synthesizers/utilities/utilities.dart';

/// A special [SynthModuleDefinition] for SystemVerilog modules.
class SystemVerilogSynthModuleDefinition extends SynthModuleDefinition {
  /// Creates a new [SystemVerilogSynthModuleDefinition] for the given [module].
  SystemVerilogSynthModuleDefinition(super.module, {super.generateEnums})
      : assert(
            !(module is SystemVerilog &&
                module.generatedDefinitionType ==
                    DefinitionGenerationType.none),
            'Do not build a definition for a module'
            ' which generates no definition!');

  /// A shared mapping from [SynthLogic]s which are the result of an inlineable
  /// submodule to the instantiation that produces them.
  ///
  /// Populated by aggregate and chain-collapse passes, remapped during enum
  /// lowering, then shared by submodule instantiations for recursive rendering.
  final Map<SynthLogic, SystemVerilogSynthSubModuleInstantiation>
      _inlineableSubmoduleMap = {};

  @override
  bool get omitsZeroWidthAssignments => true;

  @override
  void process() {
    _expandNestedUnpackedArrayAssignments();
    _inlinePackedRangesIntoSubmoduleInputs();
    _collapseAggregateConnections();
    super.process();
    _collapseWholeNetBuses();
    _forwardPassthroughElementsIntoInlineables();
    _collapseFullPackedArrayConcats();
    _replaceNetConnections();
    _collapseMarkedChainableModules();
    _replaceInOutConnectionInlineableModules();
    _lowerEnumPorts();
    _shareInlineableSubmoduleMap();
  }

  /// Lowers enum ports to packed boundaries backed by internal enum signals.
  ///
  /// Includes raw ports that acquire an enum type through merged aliases.
  void _lowerEnumPorts() {
    if (!generateEnums) {
      return;
    }

    final backingSignals = Map<SynthLogic, SynthLogic>.identity();
    for (final signal in [...inputs, ...outputs]) {
      final port =
          module.tryInput(signal.name) ?? module.tryOutput(signal.name);
      if (!signal.isEnum) {
        continue;
      }

      final initialName = '${signal.name}_enum';
      final backingSignal = SynthLogic(
        signal.characteristicEnum!.clone(name: initialName),
        parentSynthModuleDefinition: this,
        namingOverride: Naming.renameable,
      )
        ..enumDefinition = signal.enumDefinition
        ..pickGeneratedName(
          ('systemVerilogEnumPortBacking', port),
          initialName: initialName,
        );
      internalSignals.add(backingSignal);
      backingSignals[signal.resolved] = backingSignal;
    }

    if (backingSignals.isEmpty) {
      return;
    }

    final rewrittenAssignments = assignments
        .map((assignment) =>
            _replaceAssignmentSignals(assignment, backingSignals))
        .toList(growable: false);
    assignments
      ..clear()
      ..addAll([
        for (final input in inputs)
          if (backingSignals[input.resolved] case final backing?)
            SynthAssignment(input, backing),
        for (final output in outputs)
          if (backingSignals[output.resolved] case final backing?)
            SynthAssignment(backing, output),
        ...rewrittenAssignments,
      ]);

    final rewrittenInlineableSubmodules = {
      for (final entry in _inlineableSubmoduleMap.entries)
        entry.key.replaceReferences(backingSignals): entry.value,
    };
    _inlineableSubmoduleMap
      ..clear()
      ..addAll(rewrittenInlineableSubmodules);

    for (final instantiation in subModuleInstantiations) {
      (instantiation as SystemVerilogSynthSubModuleInstantiation)
          .replaceMappedSignals(backingSignals);
    }
  }

  /// Rewrites assignment references while preserving range and slice bounds.
  ///
  /// Returns the original assignment when neither endpoint changes.
  SynthAssignment _replaceAssignmentSignals(
    SynthAssignment assignment,
    Map<SynthLogic, SynthLogic> replacements,
  ) {
    final source = assignment.src.replaceReferences(replacements);
    final destination = assignment.dst.replaceReferences(replacements);
    if (identical(source, assignment.src) &&
        identical(destination, assignment.dst)) {
      return assignment;
    }

    if (assignment is RangeSynthAssignment) {
      return RangeSynthAssignment(
        source,
        destination,
        srcUpperIndex: assignment.srcUpperIndex,
        srcLowerIndex: assignment.srcLowerIndex,
        dstUpperIndex: assignment.dstUpperIndex,
        dstLowerIndex: assignment.dstLowerIndex,
      );
    }
    if (assignment is PartialSynthAssignment) {
      return PartialSynthAssignment(
        source,
        destination,
        dstUpperIndex: assignment.dstUpperIndex,
        dstLowerIndex: assignment.dstLowerIndex,
      );
    }
    return SynthAssignment(source, destination);
  }

  /// Expands whole assignments involving nested payloads across unpacked
  /// dimensions into assignments of their packed children.
  ///
  /// Some simulators do not support whole unpacked-array assignments. Existing
  /// ordinary array output is left unchanged; this lowering only applies when
  /// the configured array element itself contains another array.
  void _expandNestedUnpackedArrayAssignments() {
    final expanded = <SynthAssignment>[];

    void addAssignment(
      SynthLogic source,
      SynthLogic destination, {
      bool expandArray = false,
    }) {
      final sourceArray = source.logics.firstOrNull;
      final destinationArray = destination.logics.firstOrNull;
      final startsNestedUnpackedExpansion = sourceArray is BaseLogicArray &&
          destinationArray is BaseLogicArray &&
          (sourceArray.numUnpackedDimensions > 0 ||
              destinationArray.numUnpackedDimensions > 0) &&
          (_hasNestedArrayPayload(sourceArray) ||
              _hasNestedArrayPayload(destinationArray));
      if (sourceArray is BaseLogicArray &&
          destinationArray is BaseLogicArray &&
          (expandArray || startsNestedUnpackedExpansion) &&
          sourceArray.elements.length == destinationArray.elements.length) {
        for (var index = 0; index < sourceArray.elements.length; index++) {
          addAssignment(
            getSynthLogic(sourceArray.elements[index])!.resolved,
            getSynthLogic(destinationArray.elements[index])!.resolved,
            expandArray: true,
          );
        }
      } else {
        expanded.add(SynthAssignment(source, destination));
      }
    }

    for (final assignment in assignments) {
      if (assignment is PartialSynthAssignment) {
        expanded.add(assignment);
      } else {
        addAssignment(assignment.src, assignment.dst);
      }
    }

    assignments
      ..clear()
      ..addAll(expanded);
  }

  static bool _hasNestedArrayPayload(BaseLogicArray array) =>
      array.arrayElements.any(_containsArray);

  static bool _containsArray(Logic logic) =>
      logic is BaseLogicArray ||
      (logic is LogicStructure && logic.elements.any(_containsArray));

  /// Inlines a fully covered packed bus into its sole submodule input.
  ///
  /// Each driver must cover the next contiguous destination range and supply
  /// either its entire source or a safe packed selection. Constant-backed
  /// intermediates are resolved to their literal before the sources are joined
  /// into an inline concatenation.
  ///
  /// This remains SystemVerilog-specific because the replacement is an inline
  /// [Concat] expression. Backend-neutral range discovery and composition are
  /// handled by the base [SynthModuleDefinition] before [process] is called.
  void _inlinePackedRangesIntoSubmoduleInputs() {
    final inputUses = <SynthLogic,
        List<
            ({
              SystemVerilogSynthSubModuleInstantiation instantiation,
              String portName,
            })>>{};
    final allMappedSignals = <SynthLogic>{};
    final outputOrInOutMappedSignals = <SynthLogic>{};
    for (final instantiation in subModuleInstantiations) {
      instantiation as SystemVerilogSynthSubModuleInstantiation;
      for (final entry in instantiation.inputMapping.entries) {
        if (instantiation.module is! InlineSystemVerilog) {
          allMappedSignals.add(entry.value.resolved);
        }
        inputUses.putIfAbsent(entry.value.resolved, () => []).add((
          instantiation: instantiation,
          portName: entry.key,
        ));
      }
      for (final signal in [
        ...instantiation.outputMapping.values,
        ...instantiation.inOutMapping.values,
      ]) {
        if (instantiation.module is! InlineSystemVerilog) {
          allMappedSignals.add(signal.resolved);
          outputOrInOutMappedSignals.add(signal.resolved);
        }
      }
    }

    final assignmentsByDestination = <SynthLogic, List<SynthAssignment>>{};
    final assignmentsBySource = <SynthLogic, List<SynthAssignment>>{};
    for (final assignment in assignments) {
      assignmentsByDestination
          .putIfAbsent(assignment.dst.resolved, () => [])
          .add(assignment);
      assignmentsBySource
          .putIfAbsent(assignment.src.resolved, () => [])
          .add(assignment);
    }

    final removedAssignments = <SynthAssignment>{};
    final removedSignals = <SynthLogic>{};
    for (final entry in inputUses.entries) {
      final bus = entry.key;
      final use = entry.value.singleOrNull;
      if (use == null ||
          bus.isArray ||
          bus.isNet ||
          bus.isConstant ||
          bus.logics.any(
            (logic) => logic is LogicStructure || logic.parentStructure != null,
          ) ||
          bus.isPort(module) ||
          outputOrInOutMappedSignals.contains(bus) ||
          !bus.isClearable ||
          !internalSignals.contains(bus) ||
          use.instantiation.module is InlineSystemVerilog ||
          (use.instantiation.module is SystemVerilog &&
              (use.instantiation.module as SystemVerilog)
                  .expressionlessInputs
                  .contains(use.portName))) {
        continue;
      }

      final drivers = List<SynthAssignment>.of(
        assignmentsByDestination[bus] ?? const [],
      )..sort((a, b) =>
          _packedDestinationLower(a).compareTo(_packedDestinationLower(b)));
      if (drivers.isEmpty || (assignmentsBySource[bus]?.isNotEmpty ?? false)) {
        continue;
      }

      var nextDestinationBit = 0;
      var canInline = true;
      final sources = <SynthLogic>[];
      final constantDrivers = <SynthAssignment>{};
      final constantIntermediates = <SynthLogic>{};
      for (final driver in drivers) {
        final lower = _packedDestinationLower(driver);
        final upper = _packedDestinationUpper(driver);
        if (driver is! PartialSynthAssignment ||
            lower != nextDestinationBit ||
            upper >= bus.width) {
          canInline = false;
          break;
        }

        var source = driver.src.resolved;
        if (driver is RangeSynthAssignment &&
            (driver.srcLowerIndex != 0 ||
                driver.srcUpperIndex != source.width - 1)) {
          if (source.isArray || source.isNet || source.isConstant) {
            canInline = false;
            break;
          }
          source = driver.width == 1
              ? SynthLogicPackedBitReference(
                  source,
                  driver.srcLowerIndex,
                  parentSynthModuleDefinition: this,
                )
              : SynthLogicPackedRangeReference(
                  source,
                  driver.srcLowerIndex,
                  driver.srcUpperIndex,
                  parentSynthModuleDefinition: this,
                );
        }
        if (source.isArray || source.width != upper - lower + 1) {
          canInline = false;
          break;
        }

        final sourceDrivers =
            assignmentsByDestination[source] ?? const <SynthAssignment>[];
        final sourceConsumers =
            assignmentsBySource[source] ?? const <SynthAssignment>[];
        // Constant-intermediate removal is a private swizzle optimization;
        // public tests verify the emitted concatenation and declarations.
        // coverage:ignore-start
        final removableConstantIntermediate = sourceDrivers.length == 1 &&
            sourceConsumers.length == 1 &&
            sourceConsumers.single == driver &&
            sourceDrivers.single is! PartialSynthAssignment &&
            sourceDrivers.single.src.resolved.isConstant &&
            !source.hasPreservedName &&
            !allMappedSignals.contains(source) &&
            internalSignals.contains(source);
        if (removableConstantIntermediate) {
          constantDrivers.add(sourceDrivers.single);
          constantIntermediates.add(source);
          source = sourceDrivers.single.src.resolved;
        }
        // coverage:ignore-end

        sources.add(source);
        nextDestinationBit = upper + 1;
      }

      if (!canInline || nextDestinationBit != bus.width) {
        continue;
      }

      _addConcatConnect(bus, sources);
      removedAssignments
        ..addAll(drivers)
        ..addAll(constantDrivers);
      removedSignals
        ..add(bus)
        ..addAll(constantIntermediates);
    }

    if (removedAssignments.isNotEmpty) {
      final retainedAssignments = [
        for (final assignment in assignments)
          if (!removedAssignments.contains(assignment)) assignment,
      ];
      assignments
        ..clear()
        ..addAll(retainedAssignments);
      for (final signal in removedSignals) {
        signal.clearDeclaration();
        internalSignals.remove(signal);
      }
    }
  }

  /// Returns the lower destination bit selected by [assignment].
  int _packedDestinationLower(SynthAssignment assignment) =>
      assignment is PartialSynthAssignment ? assignment.dstLowerIndex : 0;

  /// Returns the upper destination bit selected by [assignment].
  // Private optimizer helper; public tests validate emitted ranges rather than
  // the helper's branch for full-width assignments.
  // coverage:ignore-start
  int _packedDestinationUpper(SynthAssignment assignment) =>
      assignment is PartialSynthAssignment
          ? assignment.dstUpperIndex
          : assignment.dst.width - 1;
  // coverage:ignore-end

  @override
  // SystemVerilog specializes the base submodule-instantiation factory;
  // generated synth tests cover the resulting subclass behavior.
  // coverage:ignore-start
  SynthSubModuleInstantiation createSubModuleInstantiation(Module m) =>
      SystemVerilogSynthSubModuleInstantiation(m);
  // coverage:ignore-end

  /// Creates a new [_NetConnect] module to synthesize assignment between two
  /// [LogicNet]s.
  SystemVerilogSynthSubModuleInstantiation _addNetConnect(
    SynthLogic dst,
    SynthLogic src,
  ) {
    // make an (unconnected) module representing the assignment
    final netConnect = _NetConnect(
      LogicNet(width: dst.width),
      LogicNet(width: src.width),
    );

    // instantiate the module within the definition
    final netConnectSynthSubModInst =
        (getSynthSubModuleInstantiation(netConnect)
            as SystemVerilogSynthSubModuleInstantiation)
          // map inouts to the appropriate `_SynthLogic`s
          ..setInOutMapping(_NetConnect.n0Name, dst)
          ..setInOutMapping(_NetConnect.n1Name, src);

    // notify the `SynthBuilder` that it needs declaration
    supportingModules.add(netConnect);

    netConnectSynthSubModInst.pickName(module);

    return netConnectSynthSubModInst;
  }

  /// Builds [_NetConnect] instances for [LogicNet] assignments.
  void _replaceNetConnections() {
    final reducedAssignments = <SynthAssignment>[];

    for (final assignment in assignments) {
      if (assignment.src.isNet && assignment.dst.isNet) {
        assert(
          assignment is! PartialSynthAssignment,
          'Net connections should not be partial assignments.',
        );

        _addNetConnect(assignment.dst, assignment.src);
      } else {
        reducedAssignments.add(assignment);
      }
    }

    // only swap them if we actually did anything
    if (assignments.length != reducedAssignments.length) {
      assignments
        ..clear()
        ..addAll(reducedAssignments);
    }
  }

  /// Collapses an internal aggregate signal (e.g. a [LogicArray]) whose
  /// individual elements are each connected one-to-one to some other signal,
  /// and which is itself used as a whole in exactly one place, by replacing
  /// that single aggregate use with an inlined concatenation ([Concat]) of the
  /// per-element sources.
  ///
  /// For example, a parent with individual nets `sig0..sigN` each connected to
  /// an element of an internal array `arr` that feeds a single child array port
  /// would otherwise emit one `net_connect` (or `assign`) per element plus a
  /// declaration of `arr`.  This collapses all of that into a single
  /// `.port({sigN, ..., sig0})` connection and drops `arr`.
  ///
  /// This works for both nets (bidirectional `inout` connections, where the
  /// concatenation is a legal net lvalue) and non-nets (a driven
  /// concatenation).
  void _collapseAggregateConnections() {
    // Loop until no further collapses occur: collapsing one aggregate can make
    // another eligible (e.g. chains of aggregates).  Each collapse strictly
    // removes work (clears an aggregate and its element assignments) and an
    // already-collapsed aggregate is no longer a candidate, so this terminates.
    var changed = true;
    while (changed) {
      changed = false;

      // Resolved view of every net [BusSubset], used to discover element
      // sources that are tied through a pass-through net bus rather than via a
      // direct assignment (see [_traceNetSubsetSource]).
      final netSubsets = _netSubsetLookups();
      final logicSubsets = logicSubsetLookups();

      // Count how many times each array [SynthLogic] is used "as a whole",
      // along with where (a submodule port mapping is the only use we can
      // currently inline into).
      final aggregateUseCount = <SynthLogic, int>{};
      final aggregatePortUse = <SynthLogic,
          ({
        SystemVerilogSynthSubModuleInstantiation instantiation,
        String portName,
      })>{};

      void noteWholeUse(SynthLogic? synthLogic) {
        if (synthLogic != null && synthLogic.isArray) {
          aggregateUseCount.update(synthLogic.resolved, (v) => v + 1,
              ifAbsent: () => 1);
        }
      }

      for (final instantiation in subModuleInstantiations) {
        instantiation as SystemVerilogSynthSubModuleInstantiation;
        for (final entry in instantiation.inputMapping.entries) {
          noteWholeUse(entry.value);
          if (entry.value.isArray) {
            aggregatePortUse[entry.value.resolved] =
                (instantiation: instantiation, portName: entry.key);
          }
        }
        for (final entry in instantiation.inOutMapping.entries) {
          noteWholeUse(entry.value);
          if (entry.value.isArray) {
            aggregatePortUse[entry.value.resolved] =
                (instantiation: instantiation, portName: entry.key);
          }
        }
        // outputs of submodules can't be replaced by an inline concatenation
        instantiation.outputMapping.values.forEach(noteWholeUse);
      }

      // Assignments and this-module ports also count as whole-aggregate uses
      // (and we cannot inline into those today, so they just disqualify).
      [...inputs, ...outputs, ...inOuts].forEach(noteWholeUse);
      for (final assignment in assignments) {
        noteWholeUse(assignment.src);
        noteWholeUse(assignment.dst);
      }

      // Map from each array element to the assignment(s) connecting it, and a
      // count of every place each array element is used (submodule port
      // mappings and assignments).  An element is only safe to inline if its
      // sole appearance is its single connecting assignment; if it is read
      // anywhere else (e.g. by a reduction), the aggregate must stay intact.
      final elementAssignments = <SynthLogic, List<SynthAssignment>>{};
      final assignmentsBySignal = _assignmentsBySignal();
      final elementUseCount = <SynthLogic, int>{};
      void noteElementUse(SynthLogic? synthLogic) {
        if (synthLogic is SynthLogicArrayElement) {
          elementUseCount.update(synthLogic.resolved, (v) => v + 1,
              ifAbsent: () => 1);
        }
      }

      for (final instantiation in subModuleInstantiations) {
        instantiation as SystemVerilogSynthSubModuleInstantiation;
        instantiation.inputMapping.values.forEach(noteElementUse);
        instantiation.outputMapping.values.forEach(noteElementUse);
        instantiation.inOutMapping.values.forEach(noteElementUse);
      }
      for (final assignment in assignments) {
        noteElementUse(assignment.src);
        noteElementUse(assignment.dst);
        for (final end in [assignment.src, assignment.dst]) {
          if (end is SynthLogicArrayElement) {
            elementAssignments
                .putIfAbsent(end.resolved, () => [])
                .add(assignment);
          }
        }
      }

      final removedAssignments = <SynthAssignment>{};

      // Assignments by each resolved signal they read or write, and the
      // submodule instantiations whose port mappings use each resolved signal,
      // so an aggregate is not dropped while its elements are used elsewhere.
      final assignmentsByResolved = <SynthLogic, Set<SynthAssignment>>{};
      for (final assignment in assignments) {
        for (final end in [assignment.src, assignment.dst]) {
          assignmentsByResolved
              .putIfAbsent(end.resolved, () => {})
              .add(assignment);
        }
      }
      final mappingUsers = <SynthLogic, Set<SynthSubModuleInstantiation>>{};
      for (final instantiation in subModuleInstantiations) {
        for (final mapped in [
          ...instantiation.inputMapping.values,
          ...instantiation.outputMapping.values,
          ...instantiation.inOutMapping.values,
        ]) {
          mappingUsers
              .putIfAbsent(mapped.resolved, () => {})
              .add(instantiation);
        }
      }

      // The single whole-signal assignment driving [element], if that is the
      // only assignment referencing it.
      SynthAssignment? soleCopyInto(SynthLogic element) {
        final referencing = assignmentsByResolved[element];
        if (referencing == null || referencing.length != 1) {
          return null;
        }
        final assignment = referencing.single;
        return assignment is! PartialSynthAssignment &&
                assignment is! RangeSynthAssignment &&
                assignment.dst.resolved == element
            ? assignment
            : null;
      }

      // The non-net [BusSubset] output that [element] is, or that it copies
      // through its sole connecting assignment.
      SynthLogic? subsetOutputOf(SynthLogic? element) {
        if (element == null) {
          return null;
        }
        if (logicSubsets.containsKey(element)) {
          return element;
        }
        final source = soleCopyInto(element)?.src.resolved;
        return source != null && logicSubsets.containsKey(source)
            ? source
            : null;
      }

      for (final aggEntry in aggregatePortUse.entries) {
        final agg = aggEntry.key;
        final use = aggEntry.value;

        // Restriction: exactly one whole-aggregate use, which is the port use
        // we found.  This single-use restriction mirrors the other collapsing
        // mechanisms; it could be relaxed later (e.g. duplicating the
        // concatenation into multiple consumers).
        if ((aggregateUseCount[agg] ?? 0) != 1) {
          continue;
        }

        // The aggregate must be a clearable internal signal: mergeable (so its
        // name carries no meaning to preserve) and not a port.  This mirrors
        // the conservatism of the other collapsing mechanisms: renameable or
        // reserved aggregates are left intact so their declared names survive.
        if (agg.declarationCleared ||
            !agg.isClearable ||
            agg.isPort(module) ||
            !internalSignals.contains(agg)) {
          continue;
        }

        // The consuming port must accept expressions.
        final consumer = use.instantiation.module;
        if (consumer is SystemVerilog &&
            consumer.expressionlessInputs.contains(use.portName)) {
          continue;
        }

        // Gather each element's single source (the other end of its single
        // connecting assignment), in element order (index 0 = LSB).
        final elementLogics = agg.logics
            .whereType<BaseLogicArray>()
            .first
            .elements
            .map(getSynthLogic)
            .map((e) => e?.resolved)
            .toList();

        final aggregateLogic = agg.logics.singleOrNull;
        final isPackedBitArray = aggregateLogic is BaseLogicArray &&
            aggregateLogic.dimensions.length == 1 &&
            aggregateLogic.elementWidth == 1 &&
            aggregateLogic.numUnpackedDimensions == 0;
        final subsetOutputs = isPackedBitArray
            ? elementLogics.map(subsetOutputOf).toList()
            : null;
        final packedSubsetSource = subsetOutputs != null
            ? packedLogicSubsetSource(
                subsetOutputs,
                logicSubsets,
                expectedWidth: agg.width,
              )
            : null;

        // Each element must be used only by its own slice or as the
        // destination of its own copy; the copies are removed with the
        // aggregate.  Slices into a different signal stay for its other users.
        bool usedOnlyByCollapse(SynthLogic? element) {
          if (element == null) {
            return false;
          }
          final copy = soleCopyInto(element);
          final referencing = assignmentsByResolved[element] ?? const {};
          return (referencing.isEmpty || copy != null) &&
              (mappingUsers[element] ?? const {})
                  .every(packedSubsetSource!.subsets.contains);
        }

        if (packedSubsetSource != null &&
            use.instantiation.inputMapping.containsKey(use.portName) &&
            elementLogics.every(usedOnlyByCollapse)) {
          use.instantiation.setInputMapping(
            use.portName,
            packedSubsetSource.source,
            replace: true,
          );
          final aggregateElements = elementLogics.toSet();
          for (final view in [
            for (final output in subsetOutputs!) ...logicSubsets[output]!,
          ]) {
            if (aggregateElements.contains(view.subset)) {
              view.inst.clearInstantiation();
            }
          }
          for (final element in elementLogics.nonNulls) {
            if (soleCopyInto(element) case final copy?) {
              removedAssignments.add(copy);
            }
          }
          agg.clearDeclaration();
          internalSignals.remove(agg);
          changed = true;
          continue;
        }

        final elementSources = <SynthLogic>[];
        var allElementsSingleSourced = true;

        // Net [BusSubset]s consumed while tracing element sources through
        // pass-through buses; their instantiations are cleared and the buses
        // dropped only if the whole collapse succeeds.
        final tracedSubsets = <SystemVerilogSynthSubModuleInstantiation>{};
        final tracedBuses = <SynthLogic>{};

        for (final element in elementLogics) {
          if (element == null) {
            allElementsSingleSourced = false;
            break;
          }

          // Preferred path: the element is connected by exactly one assignment
          // and used nowhere else.
          final connectingAssignments = elementAssignments[element];
          if (connectingAssignments != null &&
              connectingAssignments.length == 1 &&
              (elementUseCount[element] ?? 0) == 1) {
            final assignment = connectingAssignments.single;
            if (assignment is PartialSynthAssignment) {
              allElementsSingleSourced = false;
              break;
            }
            final source = assignment.src.resolved == element
                ? assignment.dst.resolved
                : assignment.src.resolved;
            if (source == element) {
              allElementsSingleSourced = false;
              break;
            }
            elementSources.add(source);
            continue;
          }

          // Fallback (net) path: the element is the [subset] of a [BusSubset]
          // whose [original] is a pass-through bus, and the same bit of that
          // bus is tied to exactly one other net.  Trace through to that net so
          // the bus and its [BusSubset]s can be eliminated.
          final traced = _traceNetSubsetSource(
            element,
            netSubsets,
            assignmentsBySignal,
            elementUseCount,
            elementAssignments,
            tracedSubsets,
            tracedBuses,
          );
          if (traced == null) {
            allElementsSingleSourced = false;
            break;
          }
          elementSources.add(traced);
        }

        if (!allElementsSingleSourced || elementSources.isEmpty) {
          continue;
        }

        // A traced pass-through bus may only be dropped if it is fully consumed
        // by this collapse: every net [BusSubset] referencing it must have been
        // traced, and it must be a clearable internal non-port.
        if (!_tracedBusesFullyConsumed(
            tracedBuses, tracedSubsets, netSubsets)) {
          continue;
        }

        // Net aggregates can only collapse if their sources are also nets (the
        // concatenation is a net lvalue), and non-net likewise.
        if (elementSources.any((e) => e.isNet != agg.isNet)) {
          continue;
        }

        // A whole, same-order view of one parent array can retain that array's
        // direct port connection. A partial or reordered view must instead use
        // an inline concat so the element order is preserved without keeping
        // this intermediate aggregate.
        if (elementSources.every((e) => e is SynthLogicArrayElement)) {
          final parents = elementSources
              .map((e) => (e as SynthLogicArrayElement).parentArray.resolved)
              .toSet();
          if (parents.length == 1) {
            final parent = parents.single;
            final parentElements = parent.logics
                .whereType<BaseLogicArray>()
                .first
                .elements
                .map(getSynthLogic)
                .nonNulls
                .map((element) => element.resolved)
                .toList(growable: false);
            final preservesElementOrder =
                elementSources.length == parentElements.length &&
                    elementSources.indexed.every(
                      (entry) => identical(
                        entry.$2.resolved,
                        parentElements[entry.$1],
                      ),
                    );
            if (preservesElementOrder) {
              continue;
            }
          }
        }

        // Fabricate a concat (post-build instrumentation, not connected to the
        // real hardware) whose concatenation reproduces the aggregate, and
        // register it so the single aggregate use renders as the inline
        // concatenation.
        _addConcatConnect(agg, elementSources);

        // Remove the now-inlined element assignments and clear the aggregate
        // declaration.
        for (final element in elementLogics.nonNulls) {
          removedAssignments.addAll(
            elementAssignments[element] ?? const <SynthAssignment>[],
          );
        }
        agg.clearDeclaration();
        internalSignals.remove(agg);

        // Drop any pass-through buses and clear the [BusSubset]s traced through
        // them.
        for (final subsetInst in tracedSubsets) {
          subsetInst.clearInstantiation();
        }
        for (final bus in tracedBuses) {
          bus.clearDeclaration();
          internalSignals.remove(bus);
        }

        changed = true;
      }
      assignments.removeWhere(removedAssignments.contains);
    }
  }

  /// Builds resolved lookups over every net [BusSubset] instantiation: a list
  /// of all views, plus maps keyed by the resolved `original` bus and the
  /// resolved `subset`.  Reversed slices (`start > end`) are skipped because
  /// they cannot be safely re-expressed as a simple concatenation here.
  ({
    Map<SynthLogic, List<_NetSubsetView>> byOriginal,
    Map<SynthLogic, List<_NetSubsetView>> bySubset,
  }) _netSubsetLookups() {
    final byOriginal = <SynthLogic, List<_NetSubsetView>>{};
    final bySubset = <SynthLogic, List<_NetSubsetView>>{};

    for (final instantiation in subModuleInstantiations) {
      instantiation as SystemVerilogSynthSubModuleInstantiation;
      final m = instantiation.module;
      if (m is! BusSubset || !m.original.isNet) {
        continue;
      }
      if (m.startIndex > m.endIndex) {
        // Reversed slice: skip conservatively.
        continue;
      }
      final original = instantiation.inOutMapping[m.original.name]?.resolved;
      final subset = instantiation.inOutMapping[m.subset.name]?.resolved;
      if (original == null || subset == null) {
        continue;
      }
      final view = (
        inst: instantiation,
        original: original,
        subset: subset,
        start: m.startIndex,
        end: m.endIndex,
      );
      byOriginal.putIfAbsent(original, () => []).add(view);
      bySubset.putIfAbsent(subset, () => []).add(view);
    }

    return (byOriginal: byOriginal, bySubset: bySubset);
  }

  /// Attempts to find the real source for array `element` when it is the
  /// `subset` of a single-bit net [BusSubset] off a pass-through bus.
  ///
  /// The shape handled (the "bit-wise" case) is: the bus bit `i` is sliced once
  /// to feed `element` (`bus[i] -> element`) and once more to tie to some other
  /// net (`bus[i] -> net`).  This traces `element` to that net, recording the
  /// consumed [BusSubset]s and bus so they can be dropped once the whole
  /// aggregate collapse is committed.
  ///
  /// Returns the resolved source net, or `null` if `element` does not match
  /// this shape.
  SynthLogic? _traceNetSubsetSource(
    SynthLogic element,
    ({
      Map<SynthLogic, List<_NetSubsetView>> byOriginal,
      Map<SynthLogic, List<_NetSubsetView>> bySubset,
    }) netSubsets,
    Map<SynthLogic, List<SynthAssignment>> assignmentsBySignal,
    Map<SynthLogic, int> elementUseCount,
    Map<SynthLogic, List<SynthAssignment>> elementAssignments,
    Set<SystemVerilogSynthSubModuleInstantiation> tracedSubsets,
    Set<SynthLogic> tracedBuses,
  ) {
    // [element] must only be used as the subset side of a single BusSubset.
    final asSubset = netSubsets.bySubset[element];
    if (asSubset == null || asSubset.length != 1) {
      return null;
    }
    final elementView = asSubset.single;

    // Only single-bit slices are handled (one element per bus bit).
    if (elementView.start != elementView.end) {
      return null;
    }
    final bit = elementView.start;
    final bus = elementView.original;

    // The bus must be a clearable internal non-port pass-through.
    if (bus.declarationCleared ||
        !bus.isClearable ||
        bus.isPort(module) ||
        !internalSignals.contains(bus)) {
      return null;
    }

    // Find the sibling slice of the same bus bit that ties to another net.
    final siblings = (netSubsets.byOriginal[bus] ?? [])
        .where((v) => v.start == bit && v.end == bit && v.subset != element)
        .toList();
    if (siblings.length != 1) {
      return null;
    }
    final siblingView = siblings.single;
    final sourceNet = siblingView.subset;

    if (sourceNet == element ||
        (!_isPort(sourceNet) &&
            _hasSubmoduleUseOutsideThroughAssignment(
              sourceNet,
              {
                elementView.inst,
                siblingView.inst,
              },
              assignmentsBySignal,
            ))) {
      return null;
    }

    tracedSubsets
      ..add(elementView.inst)
      ..add(siblingView.inst);
    tracedBuses.add(bus);

    return sourceNet;
  }

  /// Verifies that every pass-through bus in `tracedBuses` is fully consumed:
  /// every net [BusSubset] referencing it (as its `original`) was traced into
  /// `tracedSubsets`.  This ensures dropping the bus leaves no dangling
  /// references.
  bool _tracedBusesFullyConsumed(
    Set<SynthLogic> tracedBuses,
    Set<SystemVerilogSynthSubModuleInstantiation> tracedSubsets,
    ({
      Map<SynthLogic, List<_NetSubsetView>> byOriginal,
      Map<SynthLogic, List<_NetSubsetView>> bySubset,
    }) netSubsets,
  ) {
    for (final bus in tracedBuses) {
      final allViews = netSubsets.byOriginal[bus] ?? const [];
      for (final view in allViews) {
        if (!tracedSubsets.contains(view.inst)) {
          return false;
        }
      }
      // The bus must not be referenced as a *subset* of some other slice
      // (i.e. it must be a true root pass-through, not itself sliced into).
      if ((netSubsets.bySubset[bus] ?? const []).isNotEmpty) {
        return false;
      }
    }
    return true;
  }

  /// Collapses a flat (non-array) internal net bus that is used as a whole in
  /// exactly one submodule port, and whose every bit is tied 1:1 to some other
  /// net via single-bit net [BusSubset]s, into an inline concatenation of those
  /// nets.
  ///
  /// This is the flat analogue of [_collapseAggregateConnections]: where that
  /// method handles arrays whose *elements* are individually connected, this
  /// handles a plain bus whose *bits* are individually tied (e.g. each bit
  /// driven to/from a separate net), and which is then passed whole to a child.
  /// It turns
  /// ```systemverilog
  ///   wire [7:0] bus;
  ///   net_connect (bus[0], a0); ... net_connect (bus[7], a7);
  ///   child c (.data(bus));
  /// ```
  /// into `child c (.data({a7, ..., a0}));`, dropping `bus` and all the
  /// `net_connect`s.
  void _collapseWholeNetBuses() {
    var changed = true;
    while (changed) {
      changed = false;

      final netSubsets = _netSubsetLookups();
      final assignmentsBySignal = _assignmentsBySignal();

      // Count whole uses of each candidate bus and remember the single
      // submodule port use we can inline into.  Uses as the [original] of a
      // [BusSubset] are definers, not whole uses, so they are excluded here.
      final wholeUseCount = <SynthLogic, int>{};
      final portUse = <SynthLogic,
          ({
        SystemVerilogSynthSubModuleInstantiation instantiation,
        String portName,
      })>{};

      final busOriginals = netSubsets.byOriginal.keys.toSet();

      void noteWholeUse(SynthLogic? synthLogic) {
        if (synthLogic == null) {
          return;
        }
        final resolved = synthLogic.resolved;
        if (busOriginals.contains(resolved)) {
          wholeUseCount.update(resolved, (v) => v + 1, ifAbsent: () => 1);
        }
      }

      for (final instantiation in subModuleInstantiations) {
        instantiation as SystemVerilogSynthSubModuleInstantiation;

        // A BusSubset reading this bus as `original` is a definer, not a
        // whole use; skip those mappings entirely.
        final isDefiner = instantiation.module is BusSubset;

        for (final entry in instantiation.inOutMapping.entries) {
          if (isDefiner) {
            continue;
          }
          noteWholeUse(entry.value);
          final resolved = entry.value.resolved;
          if (busOriginals.contains(resolved)) {
            portUse[resolved] =
                (instantiation: instantiation, portName: entry.key);
          }
        }
        // Nets only connect via inouts, but reads on input/output ports (or
        // outputs) would still count as disqualifying whole uses.
        if (!isDefiner) {
          instantiation.inputMapping.values.forEach(noteWholeUse);
          instantiation.outputMapping.values.forEach(noteWholeUse);
        }
      }

      // This-module ports and assignments are whole uses we cannot inline
      // into, so they disqualify the bus.
      [...inputs, ...outputs, ...inOuts].forEach(noteWholeUse);
      for (final assignment in assignments) {
        noteWholeUse(assignment.src);
        noteWholeUse(assignment.dst);
      }

      for (final busEntry in portUse.entries) {
        final bus = busEntry.key;
        final use = busEntry.value;

        // Exactly one whole use: the port use we found.
        if ((wholeUseCount[bus] ?? 0) != 1) {
          continue;
        }

        // The bus must be a clearable internal non-port net.
        if (bus.declarationCleared ||
            !bus.isNet ||
            bus.isArray ||
            !bus.isClearable ||
            bus.isPort(module) ||
            !internalSignals.contains(bus)) {
          continue;
        }

        // The bus must not itself be a subset of another bus.
        if ((netSubsets.bySubset[bus] ?? const []).isNotEmpty) {
          continue;
        }

        // The consuming port must accept expressions.
        final consumer = use.instantiation.module;
        if (consumer is SystemVerilog &&
            consumer.expressionlessInputs.contains(use.portName)) {
          continue;
        }

        // A whole-width use of a [Concat] is its concatenation *result*, which
        // already drives this bus; the per-bit subsets are then reads of the
        // bus (e.g. bit-blasting it onto an array port) rather than its
        // definers, so collapsing here would double-drive the bus and orphan
        // its real consumer.  Skip these.
        if (consumer is Concat) {
          continue;
        }

        // Every bit of the bus must be tiled exactly once by a single-bit
        // [BusSubset] definer covering [0, width).  A slice that also feeds
        // real logic is a consumer too, so it cannot be removed here.
        final definers = netSubsets.byOriginal[bus]!;
        if (definers.any((v) => v.start != v.end)) {
          continue;
        }
        if (definers.length != bus.width) {
          continue;
        }
        final byBit = <int, _NetSubsetView>{};
        var tiledExactly = true;
        for (final view in definers) {
          if (byBit.containsKey(view.start)) {
            tiledExactly = false;
            break;
          }
          byBit[view.start] = view;
        }
        if (!tiledExactly) {
          continue;
        }
        for (var bit = 0; bit < bus.width; bit++) {
          if (!byBit.containsKey(bit)) {
            tiledExactly = false;
            break;
          }
        }
        if (!tiledExactly) {
          continue;
        }
        final definerInstantiations = {for (final view in definers) view.inst};
        if (definers.any((view) =>
            !_isPort(view.subset) &&
            _hasSubmoduleUseOutsideThroughAssignment(
              view.subset,
              definerInstantiations,
              assignmentsBySignal,
            ))) {
          continue;
        }

        // Build the per-bit source nets, LSB-first.
        final elementSources = <SynthLogic>[
          for (var bit = 0; bit < bus.width; bit++) byBit[bit]!.subset,
        ];

        // The sources must all be nets (the concatenation is a net lvalue).
        if (elementSources.any((e) => !e.isNet)) {
          continue;
        }

        // Inline the bus as a concatenation of its per-bit nets and drop the
        // bus plus its definer [BusSubset]s.
        _addConcatConnect(bus, elementSources);

        for (final view in definers) {
          view.inst.clearInstantiation();
        }
        bus.clearDeclaration();
        internalSignals.remove(bus);

        changed = true;
      }
    }
  }

  Map<SynthLogic, List<SynthAssignment>> _assignmentsBySignal() {
    final assignmentsBySignal = <SynthLogic, List<SynthAssignment>>{};
    for (final assignment in assignments) {
      for (final signal in [assignment.src.resolved, assignment.dst.resolved]) {
        assignmentsBySignal.putIfAbsent(signal, () => []).add(assignment);
      }
    }
    return assignmentsBySignal;
  }

  bool _isPort(SynthLogic signal) =>
      signal.resolved.isPort(module) ||
      signal.resolved.isStructPortElement(module);

  bool _hasSubmoduleUseOutside(
    SynthLogic signal,
    Set<SystemVerilogSynthSubModuleInstantiation> ignoredInstantiations,
  ) {
    for (final instantiation in subModuleInstantiations) {
      instantiation as SystemVerilogSynthSubModuleInstantiation;
      if (ignoredInstantiations.contains(instantiation)) {
        continue;
      }
      if (instantiation.module is BusSubset) {
        continue;
      }
      final mappedSignals = [
        ...instantiation.inputMapping.values,
        ...instantiation.outputMapping.values,
        ...instantiation.inOutMapping.values,
      ];
      if (mappedSignals.any(
        (mappedSignal) => _signalsShareReferenceBase(
          mappedSignal.resolved,
          signal.resolved,
        ),
      )) {
        return true;
      }
    }
    return false;
  }

  bool _hasSubmoduleUseOutsideThroughAssignment(
    SynthLogic signal,
    Set<SystemVerilogSynthSubModuleInstantiation> ignoredInstantiations,
    Map<SynthLogic, List<SynthAssignment>> assignmentsBySignal,
  ) {
    if (_hasSubmoduleUseOutside(signal, ignoredInstantiations)) {
      return true;
    }

    for (final assignment
        in assignmentsBySignal[signal.resolved] ?? const <SynthAssignment>[]) {
      // This scans indirect submodule uses through assignments during cleanup;
      // public tests cover the preserved emitted wiring.
      // coverage:ignore-start
      final other = assignment.src.resolved == signal.resolved
          ? assignment.dst.resolved
          : assignment.src.resolved;
      if (!_isPort(other) &&
          _hasSubmoduleUseOutside(other, ignoredInstantiations)) {
        return true;
      }
      // coverage:ignore-end
    }
    return false;
  }

  bool _signalsShareReferenceBase(SynthLogic a, SynthLogic b) =>
      a == b || _referenceBase(a) == b || _referenceBase(b) == a;

  /// Returns the packed object referenced by [signal] for usage comparisons.
  SynthLogic _referenceBase(SynthLogic signal) => switch (signal) {
        SynthLogicArrayElement() => signal.parentArray.resolved,
        SynthLogicPackedBitReference() => signal.packedBase.resolved,
        SynthLogicPackedRangeReference() => signal.packedBase.resolved,
        _ => signal.resolved,
      };

  /// Forwards the per-element sources of a pass-through [LogicArray] directly
  /// into the single inlineable submodule (e.g. a [Concat]) that consumes
  /// those elements, then drops the now-dead array.
  ///
  /// `assignSubset` (e.g. via `connectPorts`/`Logic.assignSubset`) introduces
  /// an intermediate net [LogicArray] (`*_subset`) whose elements are each tied
  /// by a single assignment to one external signal and then read
  /// element-by-element by an inlineable submodule.  Array elements never merge
  /// away (they carry positional `x`/`z` semantics), so without this pass each
  /// such element would materialize as its own `net_connect`.  When *every*
  /// element of the array is a pure pass-through, we rewire the consuming
  /// submodule's ports straight to the per-element sources and drop the
  /// intermediate array entirely, leaving a single inline concatenation.
  void _forwardPassthroughElementsIntoInlineables() {
    // Loop until no further forwarding occurs: forwarding one array can make
    // another eligible.  Each forward strictly removes work (an array and its
    // element assignments), so this terminates.
    var changed = true;
    while (changed) {
      changed = false;

      // Only instantiations that will actually render count as real uses: a
      // module that still needs instantiation, or a fabricated inlineable (e.g.
      // a [_ConcatConnect] from an earlier collapse) registered in
      // [_inlineableSubmoduleMap].  Dead/consumed definers (e.g. a [BusSubset]
      // already cleared by [_collapseWholeNetBuses]) carry stale port mappings
      // that must NOT be mistaken for live uses.
      final activeInlineables = _inlineableSubmoduleMap.values.toSet();
      bool isActive(SystemVerilogSynthSubModuleInstantiation inst) =>
          inst.needsInstantiation || activeInlineables.contains(inst);

      final activeInstantiations = [
        for (final inst in subModuleInstantiations)
          if (isActive(inst as SystemVerilogSynthSubModuleInstantiation)) inst
      ];

      // Arrays used "as a whole" anywhere must keep their elements intact, so
      // their elements are not eligible for forwarding.
      final aggregateUsedArrays = <SynthLogic>{};
      void markIfAggregateArray(SynthLogic? synthLogic) {
        if (synthLogic != null && synthLogic.isArray) {
          aggregateUsedArrays.add(synthLogic.resolved);
        }
      }

      [...inputs, ...outputs, ...inOuts].forEach(markIfAggregateArray);
      for (final inst in activeInstantiations) {
        inst.inputMapping.values.forEach(markIfAggregateArray);
        inst.outputMapping.values.forEach(markIfAggregateArray);
        inst.inOutMapping.values.forEach(markIfAggregateArray);
      }
      for (final assignment in assignments) {
        markIfAggregateArray(assignment.src);
        markIfAggregateArray(assignment.dst);
      }

      // For each array element: the inlineable-submodule input/inout ports that
      // read it, the assignments connecting it, and whether it has any other
      // (disqualifying) use.
      final inlineablePortReads = <SynthLogic,
          List<
              ({
                SystemVerilogSynthSubModuleInstantiation instantiation,
                String portName,
                bool isInOut,
              })>>{};
      final elementAssignments = <SynthLogic, List<SynthAssignment>>{};
      final disqualified = <SynthLogic>{};

      void noteOtherUse(SynthLogic? s) {
        if (s is SynthLogicArrayElement) {
          disqualified.add(s.resolved);
        }
      }

      for (final inst in activeInstantiations) {
        final isInlineable = inst.module is InlineSystemVerilog;
        final resultLogic =
            isInlineable ? inst.inlineResultLogic?.resolved : null;

        void handleRead(String name, SynthLogic value,
            {required bool isInOut}) {
          if (value is! SynthLogicArrayElement) {
            return;
          }
          final resolved = value.resolved;
          // A read by an inlineable submodule input/inout port (but not its own
          // result) is the only "use" we can forward into; anything else
          // disqualifies the element.
          if (isInlineable && resolved != resultLogic) {
            inlineablePortReads
                .putIfAbsent(resolved, () => [])
                .add((instantiation: inst, portName: name, isInOut: isInOut));
          } else {
            noteOtherUse(value);
          }
        }

        inst.inputMapping.forEach((n, v) => handleRead(n, v, isInOut: false));
        inst.inOutMapping.forEach((n, v) => handleRead(n, v, isInOut: true));
        inst.outputMapping.values.forEach(noteOtherUse);
      }

      for (final assignment in assignments) {
        for (final end in [assignment.src, assignment.dst]) {
          if (end is SynthLogicArrayElement) {
            elementAssignments
                .putIfAbsent(end.resolved, () => [])
                .add(assignment);
          }
        }
      }

      // An element is a pure pass-through if it is read by exactly one
      // inlineable submodule port, connected by exactly one assignment to some
      // other signal, used nowhere else, and lives in a clearable internal
      // array that is not used as a whole.
      bool isPassThrough(SynthLogic element) {
        if (disqualified.contains(element)) {
          return false;
        }
        final reads = inlineablePortReads[element];
        final assigns = elementAssignments[element];
        if (reads == null || reads.length != 1) {
          return false;
        }
        if (assigns == null || assigns.length != 1) {
          return false;
        }
        final assignment = assigns.single;
        final partner = assignment.src.resolved == element
            ? assignment.dst
            : assignment.src;
        if (partner.resolved == element) {
          return false;
        }
        if (!element.isClearable) {
          return false;
        }
        final parentArray =
            (element as SynthLogicArrayElement).parentArray.resolved;
        if (aggregateUsedArrays.contains(parentArray)) {
          return false;
        }
        return true;
      }

      // Group candidate pass-through elements by parent array.
      final candidatesByArray = <SynthLogic, Set<SynthLogic>>{};
      for (final element in inlineablePortReads.keys) {
        if (isPassThrough(element)) {
          candidatesByArray
              .putIfAbsent(
                  (element as SynthLogicArrayElement).parentArray.resolved,
                  () => {})
              .add(element);
        }
      }

      // Only forward when EVERY element of an array is a pass-through, so the
      // whole array can be dropped.  Partial forwarding is unsafe: the array
      // would stay declared and its remaining (e.g. differently-driven or
      // undriven `x`/`z`) elements could change behavior.
      final droppedArrays = <SynthLogic>[];
      final removedAssignments = <SynthAssignment>{};
      candidatesByArray.forEach((parentArray, arrayCandidates) {
        if (parentArray.declarationCleared ||
            !parentArray.isClearable ||
            parentArray.isPort(module) ||
            !internalSignals.contains(parentArray)) {
          return;
        }

        final allElements = parentArray.logics
            .whereType<BaseLogicArray>()
            .expand((logicArray) => logicArray.elements)
            .map(getSynthLogic)
            .nonNulls
            .map((e) => e.resolved)
            .toSet();

        if (allElements.isEmpty ||
            !allElements.every(arrayCandidates.contains)) {
          return;
        }

        // Rewire each element's consuming port straight to the element's
        // source, and remove the now-redundant element assignment.
        for (final element in arrayCandidates) {
          final read = inlineablePortReads[element]!.single;
          final assignment = elementAssignments[element]!.single;
          final partner = assignment.src.resolved == element
              ? assignment.dst
              : assignment.src;

          if (read.isInOut) {
            read.instantiation
                .setInOutMapping(read.portName, partner, replace: true);
          } else {
            // Input remapping for inlineable array elements is private
            // optimizer bookkeeping; public tests cover emitted port maps.
            // coverage:ignore-start
            read.instantiation
                .setInputMapping(read.portName, partner, replace: true);
            // coverage:ignore-end
          }

          removedAssignments.add(assignment);
          (element as SynthLogicArrayElement).clearDeclaration();
        }

        droppedArrays.add(parentArray);
        changed = true;
      });

      assignments.removeWhere(removedAssignments.contains);
      _dropEmptiedArrays(droppedArrays);
    }
  }

  /// Parses the numeric index from a [Concat] input name.
  static int? _concatPortIndex(String portName) {
    final match = RegExp(r'in(\d+)$').firstMatch(portName);
    return match == null ? null : int.parse(match.group(1)!);
  }

  /// Replaces a fully packed-array-derived [Concat] with a scalar assignment.
  ///
  /// A [LogicArray] is decomposed into [BusSubset]s before synthesis. When
  /// every packed bit is subsequently reassembled in its original order, the
  /// generated nested concats are equivalent to a direct scalar connection.
  /// This recognizes only complete, naturally ordered, non-net scalar sources;
  /// partial, reordered, unpacked, child-port, and shared representations
  /// remain explicit.
  void _collapseFullPackedArrayConcats() {
    final concats = subModuleInstantiations
        .whereType<SystemVerilogSynthSubModuleInstantiation>()
        .where((instantiation) {
      final concat = instantiation.module;
      return instantiation.needsInstantiation &&
          concat is Concat &&
          !concat.isNet;
    }).toList();
    if (concats.isEmpty) {
      return;
    }

    final assignedSignals = {
      for (final assignment in assignments) assignment.dst.resolved,
    };
    final submoduleDrivers = <SynthLogic, Set<SynthSubModuleInstantiation>>{};
    final inlineables =
        Map<SynthLogic, SystemVerilogSynthSubModuleInstantiation>.of(
      _inlineableSubmoduleMap,
    );
    for (final instantiation in chainableModulesToCollapse
        .whereType<SystemVerilogSynthSubModuleInstantiation>()) {
      final result = instantiation.inlineResultLogic?.resolved;
      if (instantiation.needsInstantiation && result != null) {
        inlineables.putIfAbsent(result, () => instantiation);
      }
    }
    for (final instantiation in subModuleInstantiations) {
      // Multiple ports on one instance still count as a single driver.
      for (final signal in instantiation.outputMapping.values
          .followedBy(instantiation.inOutMapping.values)) {
        submoduleDrivers
            .putIfAbsent(
                signal.resolved, Set<SynthSubModuleInstantiation>.identity)
            .add(instantiation);
      }

      if (instantiation is! SystemVerilogSynthSubModuleInstantiation ||
          (instantiation.module is! BusSubset &&
              instantiation.module is! Concat)) {
        continue;
      }
      final result = instantiation.inlineResultLogic?.resolved;
      if (result != null) {
        inlineables.putIfAbsent(result, () => instantiation);
      }
    }

    final resolving = <SynthLogic>{};

    bool hasUnpackedArrayAncestor(SynthLogicArrayElement signal) {
      var current = signal.logic;
      while (current.parentStructure != null) {
        final parent = current.parentStructure!;
        if (parent is BaseLogicArray && parent.numUnpackedDimensions > 0) {
          return true;
        }
        current = parent;
      }
      return false;
    }

    List<({SynthLogic source, int lower, int upper, bool fromPackedArray})>?
        sourceSegments(
      SynthLogic signal, {
      bool fromPackedArray = false,
    }) {
      signal = signal.resolved;
      final isArrayElement = signal is SynthLogicArrayElement;
      if (isArrayElement && hasUnpackedArrayAncestor(signal)) {
        return null;
      }
      final traversedPackedArray = fromPackedArray || isArrayElement;
      if (!resolving.add(signal)) {
        return null;
      }

      try {
        final inlineable = inlineables[signal];
        if (inlineable != null) {
          final inlineModule = inlineable.module;
          if (inlineModule is BusSubset &&
              !inlineModule.original.isNet &&
              inlineModule.startIndex <= inlineModule.endIndex) {
            final original =
                inlineable.inputMapping[inlineModule.original.name];
            if (original == null) {
              return null;
            }
            final originalSegments = sourceSegments(
              original,
              fromPackedArray: traversedPackedArray,
            );
            if (originalSegments == null || originalSegments.length != 1) {
              return null;
            }

            final originalSegment = originalSegments.single;
            if (originalSegment.upper - originalSegment.lower + 1 !=
                original.width) {
              return null;
            }
            final lower = originalSegment.lower + inlineModule.startIndex;
            final upper = originalSegment.lower + inlineModule.endIndex;
            if (upper >= originalSegment.source.width) {
              return null;
            }
            return [
              (
                source: originalSegment.source,
                lower: lower,
                upper: upper,
                fromPackedArray:
                    originalSegment.fromPackedArray || traversedPackedArray,
              ),
            ];
          }

          if (inlineModule is Concat && !inlineModule.isNet) {
            final inputs = <({int index, SynthLogic signal})>[];
            for (final entry in inlineable.inputMapping.entries) {
              final index = _concatPortIndex(entry.key);
              if (index == null) {
                return null;
              }
              inputs.add((index: index, signal: entry.value));
            }
            inputs.sort((a, b) => a.index.compareTo(b.index));
            if (inputs.length != inlineModule.inputs.length ||
                inputs.indexed.any((entry) => entry.$1 != entry.$2.index)) {
              return null;
            }

            final segments = <({
              SynthLogic source,
              int lower,
              int upper,
              bool fromPackedArray
            })>[];
            for (final input in inputs) {
              final inputSegments = sourceSegments(
                input.signal,
                fromPackedArray: traversedPackedArray,
              );
              if (inputSegments == null) {
                return null;
              }
              segments.addAll(inputSegments);
            }
            return segments;
          }
        }

        if (signal is SynthLogicPackedBitReference) {
          final source = signal.packedBase.resolved;
          if (source.runtimeType != SynthLogic ||
              source.isArray ||
              source.isNet) {
            return null;
          }
          return [
            (
              source: source,
              lower: signal.bitIndex,
              upper: signal.bitIndex,
              fromPackedArray: traversedPackedArray,
            ),
          ];
        }

        if (signal is SynthLogicPackedRangeReference) {
          final source = signal.packedBase.resolved;
          if (source.runtimeType != SynthLogic ||
              source.isArray ||
              source.isNet) {
            return null;
          }
          return [
            (
              source: source,
              lower: signal.lowerIndex,
              upper: signal.upperIndex,
              fromPackedArray: traversedPackedArray,
            ),
          ];
        }

        if (signal.runtimeType != SynthLogic ||
            signal.isArray ||
            signal.isNet) {
          return null;
        }
        return [
          (
            source: signal,
            lower: 0,
            upper: signal.width - 1,
            fromPackedArray: traversedPackedArray,
          ),
        ];
      } finally {
        resolving.remove(signal);
      }
    }

    for (final instantiation in concats) {
      final result = instantiation.inlineResultLogic?.resolved;
      if (result == null ||
          result.runtimeType != SynthLogic ||
          result.isArray ||
          result.isNet ||
          result.isEnum) {
        continue;
      }
      final hasCompetingDriver = assignedSignals.contains(result) ||
          submoduleDrivers[result]!.length > 1;
      if (hasCompetingDriver) {
        continue;
      }

      final segments = sourceSegments(result);
      if (segments == null ||
          segments.isEmpty ||
          !segments.any((segment) => segment.fromPackedArray)) {
        continue;
      }

      final source = segments.first.source.resolved;
      if (source.runtimeType != SynthLogic ||
          source.isArray ||
          source.isNet ||
          source.isEnum ||
          (source.isPort() && !source.isPort(module)) ||
          (!inputs.contains(source) &&
              !internalSignals.contains(source) &&
              !source.isConstant) ||
          source.width != result.width) {
        continue;
      }

      var nextBit = 0;
      var isFullNaturalOrder = true;
      for (final segment in segments) {
        if (segment.source.resolved != source ||
            segment.lower != nextBit ||
            segment.upper < segment.lower ||
            segment.upper >= source.width) {
          isFullNaturalOrder = false;
          break;
        }
        nextBit = segment.upper + 1;
      }
      if (!isFullNaturalOrder || nextBit != source.width) {
        continue;
      }

      if (source != result) {
        assignments.add(SynthAssignment(source, result));
        assignedSignals.add(result);
      }
      instantiation.clearInstantiation();
      chainableModulesToCollapse.remove(instantiation);
      if (identical(_inlineableSubmoduleMap[result], instantiation)) {
        _inlineableSubmoduleMap.remove(result);
      }
    }
  }

  /// Fabricates a [_ConcatConnect] that represents [agg] as the inline
  /// concatenation of [elementSources] (ordered with index 0 as the LSB), and
  /// registers it in [_inlineableSubmoduleMap].
  void _addConcatConnect(SynthLogic agg, List<SynthLogic> elementSources) {
    final isNet = agg.isNet;

    // The [Concat] concatenates its `signals` with `signals[0]` as the MSB,
    // i.e. `out = {signals[0], signals[1], ..., signals[last]}`.  Our
    // [elementSources] are LSB-first (index 0 is the LSB), so we reverse them
    // to build the concat's MSB-first signal list.  Only the widths and order
    // of these dummy signals matter; they are throwaway placeholders since the
    // real sources are mapped onto the ports below.
    final dummySignals = <Logic>[
      for (final source in elementSources.reversed)
        if (isNet)
          LogicNet(width: source.width)
        else
          Logic(width: source.width),
    ];

    final concat = _ConcatConnect(dummySignals,
        unpacked: agg.logics
            .whereType<BaseLogicArray>()
            .any((array) => array.numUnpackedDimensions > 0));
    if (isNet) {
      // Net concats register their synthetic inout ports lazily when driven.
      // This synthesis-only instance has no real driver, so realize them
      // before constructing its port mapping.
      concat.out.value;
    }

    final concatInst = getSynthSubModuleInstantiation(concat)
        as SystemVerilogSynthSubModuleInstantiation;

    // [orderedInputPortNames] are in creation order (`in0`, `in1`, ...), which
    // the [Concat] assigns to `signals.reversed`; i.e. `in0` is the LSB.  So
    // port `in${i}` corresponds to element `i` (LSB-first).
    for (var i = 0; i < elementSources.length; i++) {
      final portName = concat.orderedInputPortNames[i];
      final source = elementSources[i];
      if (isNet) {
        concatInst.setInOutMapping(portName, source);
      } else {
        concatInst.setInputMapping(portName, source);
      }
    }

    if (isNet) {
      concatInst.setInOutMapping(concat.resultSignalName, agg);
    } else {
      concatInst.setOutputMapping(concat.resultSignalName, agg);
    }

    concatInst.clearInstantiation();

    supportingModules.add(concat);

    _inlineableSubmoduleMap[agg] = concatInst;
  }

  /// Collapses chainable, inlineable modules after naming.
  void _collapseMarkedChainableModules() {
    // collapse multiple lines of in-line assignments into one where they are
    // unnamed one-liners
    //  for example, be capable of creating lines like:
    //      assign x = a & b & c & _d_and_e
    //      assign _d_and_e = d & e
    //      assign y = _d_and_e

    final inlinedParentArrays = <SynthLogic>{};
    for (final subModuleInstantiation in chainableModulesToCollapse
        .cast<SystemVerilogSynthSubModuleInstantiation>()) {
      // inlineable modules have only 1 result signal
      final resultSynthLogic = subModuleInstantiation.inlineResultLogic!;

      // clear declaration of intermediate signal replaced by inline
      internalSignals.remove(resultSynthLogic);

      // when inlining an array element, its declaration comes from the parent
      // array, so clear it explicitly and remember the parent array so we can
      // (potentially) drop the whole array if all its elements are inlined
      if (resultSynthLogic is SynthLogicArrayElement) {
        resultSynthLogic.clearDeclaration();
        inlinedParentArrays.add(resultSynthLogic.parentArray.resolved);
      }

      // clear declaration of instantiation for inline module
      subModuleInstantiation.clearInstantiation();

      _inlineableSubmoduleMap[resultSynthLogic] = subModuleInstantiation;
    }

    // Drop any parent array whose elements have all been inlined away, so the
    // now-unused array declaration is not emitted.
    _dropEmptiedArrays(inlinedParentArrays);
  }

  /// Shares inline lookups after all signal remapping has completed.
  void _shareInlineableSubmoduleMap() {
    final sharedMap = UnmodifiableMapView(_inlineableSubmoduleMap);
    for (final subModuleInstantiation in subModuleInstantiations) {
      subModuleInstantiation as SystemVerilogSynthSubModuleInstantiation;

      final localMap =
          subModuleInstantiation.synthLogicToInlineableSynthSubmoduleMap;
      subModuleInstantiation.synthLogicToInlineableSynthSubmoduleMap =
          localMap == null || localMap.isEmpty
              ? sharedMap
              : CombinedMapView([sharedMap, localMap]);
    }
  }

  /// Drops the declarations of any [LogicArray] (seeded from [emptiedArrays])
  /// whose elements have all been inlined or forwarded away.
  ///
  /// This considers the whole array hierarchy (collecting ancestors) so that,
  /// for multi-dimensional arrays, a parent array whose sub-arrays were all
  /// dropped is itself dropped.  A fixed-point loop is used since dropping one
  /// sub-array can make its parent droppable regardless of visitation order.
  void _dropEmptiedArrays(Iterable<SynthLogic> emptiedArrays) {
    final candidateParentArrays = <SynthLogic>{};
    final ancestorsToCollect = [...emptiedArrays];
    while (ancestorsToCollect.isNotEmpty) {
      final parentArray = ancestorsToCollect.removeLast().resolved;
      if (candidateParentArrays.add(parentArray) &&
          parentArray is SynthLogicArrayElement) {
        ancestorsToCollect.add(parentArray.parentArray);
      }
    }

    bool elementsAllAbsent(SynthLogic parentArray) =>
        parentArray.logics.every((logic) =>
            !(logic as BaseLogicArray).elements.any(logicHasPresentSynthLogic));

    var droppedAny = true;
    while (droppedAny) {
      droppedAny = false;
      for (final parentArray in candidateParentArrays) {
        if (parentArray.declarationCleared ||
            !parentArray.isClearable ||
            parentArray.isPort(module) ||
            parentArray.isStructPortElement(module)) {
          continue;
        }

        if (elementsAllAbsent(parentArray)) {
          parentArray.clearDeclaration();
          internalSignals.remove(parentArray);
          droppedAny = true;
        }
      }
    }
  }

  /// Finds all [InlineSystemVerilog] modules where all ports are [LogicNet]s
  /// and which have not had their declarations cleared and replaces them with a
  /// [_NetConnect] assignment instead of a normal assignment.
  void _replaceInOutConnectionInlineableModules() {
    for (final subModuleInstantiation in subModuleInstantiations.toList().where(
          (e) =>
              e.module is InlineSystemVerilog &&
              e.needsInstantiation &&
              e.outputMapping.isEmpty &&
              e.inOutMapping.isNotEmpty,
        )) {
      // algorithm:
      // - mark module as not needing declaration
      // - add a net_connect
      // - update the net_connect's inlineablesynthsubmodulemap

      subModuleInstantiation as SystemVerilogSynthSubModuleInstantiation;

      subModuleInstantiation.clearInstantiation();

      final resultName = (subModuleInstantiation.module as InlineSystemVerilog)
          .resultSignalName;

      final subModResult = subModuleInstantiation.inOutMapping[resultName]!;

      // use a dummy as a placeholder, it will not really be used since we are
      // updating the inlineable map
      final dummy = SynthLogic(
        LogicNet(name: 'DUMMY', width: subModResult.width),
        parentSynthModuleDefinition: this,
      );

      final netConnectSynthSubmod = _addNetConnect(
        subModResult,
        dummy,
      )..synthLogicToInlineableSynthSubmoduleMap ??= {};

      netConnectSynthSubmod.synthLogicToInlineableSynthSubmoduleMap![dummy] =
          subModuleInstantiation;
    }
  }
}

/// A resolved view of a net [BusSubset] instantiation: the resolved `original`
/// and `subset` signals and the (non-reversed) `[start, end]` inclusive bit
/// range of the slice on the original bus.
typedef _NetSubsetView = ({
  SystemVerilogSynthSubModuleInstantiation inst,
  SynthLogic original,
  SynthLogic subset,
  int start,
  int end,
});

/// A special [Module] for connecting or assigning two SystemVerilog nets
/// together bidirectionally.
///
/// The `alias` keyword in SystemVerilog could alternatively work, but many
/// tools do not support it, so this `module` definition is a convenient trick
/// to accomplish the same thing in a tool-compatible way.
class _NetConnect extends Module with SystemVerilog {
  static const String _definitionName = 'net_connect';

  /// The width of the nets on this instance.
  final int width;

  @override
  bool get hasBuilt =>
      // we force it to say it has built since it is being generated post-build
      true;

  /// The name of net 0.
  static final String n0Name = Naming.unpreferredName('n0');

  /// The name of net 1.
  static final String n1Name = Naming.unpreferredName('n1');

  _NetConnect(LogicNet n0, LogicNet n1)
      : assert(n0.width == n1.width, 'Widths must be equal.'),
        width = n0.width,
        super(definitionName: _definitionName, name: _definitionName) {
    n0 = addInOut(n0Name, n0, width: width);
    n1 = addInOut(n1Name, n1, width: width);
  }

  @override
  String instantiationVerilog(
    String instanceType,
    String instanceName,
    Map<String, String> ports,
  ) {
    assert(
      instanceType == _definitionName,
      'Instance type selected should match the definition name.',
    );
    return '$instanceType'
        ' #(.WIDTH($width))'
        ' $instanceName'
        ' (${ports[n0Name]}, ${ports[n1Name]});';
  }

  @override
  String? definitionVerilog(String definitionType) => '''
// A special module for connecting two nets bidirectionally
module $definitionType #(parameter int WIDTH=1) (w, w);
inout wire[WIDTH-1:0] w;
endmodule''';
}

/// A [Concat] fabricated post-build purely as instrumentation for
/// SystemVerilog generation; it is never connected to the real hardware
/// hierarchy or used in simulation.
///
/// Used by [SystemVerilogSynthModuleDefinition._collapseAggregateConnections]
/// to render an aggregate's single use as an inline concatenation of its
/// per-element sources.
class _ConcatConnect extends Concat {
  /// Whether the connection represents an unpacked array and must preserve
  /// concatenation braces and element boundaries, even for a single element.
  final bool _unpacked;

  /// The names of the input ports, in the same order as the `signals` passed to
  /// the constructor.
  late final List<String> orderedInputPortNames;

  // This synthetic module is created after build only for inline swizzle
  // rendering, so the normal build-state transition is intentionally skipped.
  // coverage:ignore-start
  @override
  // forced since it is generated post-build
  bool get hasBuilt => true;
  // coverage:ignore-end

  /// Creates a synthesis-only connection from [signals], ordered from most
  /// significant to least significant.
  ///
  /// When [unpacked] is true, renders an unpacked-array concatenation instead
  /// of applying packed-concat simplifications.
  _ConcatConnect(super.signals, {required bool unpacked})
      : _unpacked = unpacked {
    orderedInputPortNames = (isNet ? inOuts.keys : inputs.keys)
        .where((name) => name != resultSignalName)
        .toList();
  }

  @override
  String inlineVerilog(Map<String, String> inputs) {
    if (!_unpacked) {
      return super.inlineVerilog(inputs);
    }
    final elements =
        orderedInputPortNames.reversed.map((name) => inputs[name]!).join(', ');
    return '{$elements}';
  }
}
