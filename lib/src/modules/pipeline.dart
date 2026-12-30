// Copyright (C) 2021-2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// pipeline.dart
// Pipeline generators
//
// 2021 October 11
// Author: Max Korbel <max.korbel@intel.com>

import 'package:rohd/rohd.dart';

/// Information and accessors associated with a [Pipeline] stage.
class PipelineStageInfo {
  /// The index of the current stage in the associated [Pipeline].
  final int stage;

  /// The [Pipeline] associated with this object.
  final Pipeline _pipeline;

  /// The remapping function from [Combinational.ssa] for this stage.
  final Logic Function(Logic) _ssa;

  /// Constructs a new instance of information for this stage.
  PipelineStageInfo._(this._pipeline, this.stage, this._ssa);

  /// Returns a staged version of [identifier] at the current stage, adjusted by
  /// the amount of [stageAdjustment].
  ///
  /// Typically, your pipeline will consist of a lot of `p.get(x)` type calls,
  /// but if you want to combinationally access a value of a signal from another
  /// stage, you can access it relatively using [stageAdjustment].  For example,
  /// `p.get(x, -1)` will access the value of `x` at the output of one stage
  /// prior.
  T get<T extends Logic>(T identifier, [int stageAdjustment = 0]) =>
      getAbs(identifier, stage + stageAdjustment);

  /// Returns the output of [identifier] at the specified absolute [stageIndex]
  /// stage, if other than the current [stage].  Otherwise, returns the same
  /// thing as [get], for the current [stage].
  T getAbs<T extends Logic>(T identifier, int stageIndex) {
    final l = _pipeline.get(identifier, stageIndex);
    if (stageIndex != stage) {
      return l;
    }

    final remapped = _ssa(l);
    if (remapped is! T) {
      throw LogicConstructionException(
        'SSA remapping did not preserve the requested $T type.',
      );
    }
    return remapped;
  }
}

/// A container for signals and combinational content generation for a stage.
class _PipeStage {
  /// A map from original signal name to the inputs of this stage.
  final Map<Logic, Logic> input = {};

  /// A map from original signal name to the in-stage signals for this stage.
  final Map<Logic, Logic> main = {};

  /// A map from original signal name to the outputs of this stage.
  final Map<Logic, Logic> output = {};

  /// If provided, a signal that indicates this stage should be stalling.
  Logic? stall;

  /// The function which generates the combinational contents for this stage.
  final List<Conditional> Function(PipelineStageInfo p) operation;

  /// Constructs a new stage with the specified [operation].
  _PipeStage(this.operation);

  /// Registers [newLogic] with this stage and creates appropriate inputs,
  /// outputs, and internal signals for the stage.
  void _addLogic(Logic newLogic, int index) {
    input[newLogic] = _clonePipelineLogic(
      newLogic,
      name: '${newLogic.name}_stage${index}_i',
    );
    output[newLogic] = _clonePipelineLogic(
      newLogic,
      name: '${newLogic.name}_stage${index}_o',
    );
    main[newLogic] = _clonePipelineLogic(
      newLogic,
      name: '${newLogic.name}_stage$index',
    );
  }
}

Logic _clonePipelineLogic(Logic source, {required String name}) {
  if (_containsNonDriveablePipelineSignal(source)) {
    throw LogicConstructionException(
      'Pipeline signals must contain only driveable, non-net Logic values. '
      'Create an ordinary Logic alias before adding $source to a Pipeline.',
    );
  }

  final clone = source.clone(name: name);
  if (clone.runtimeType != source.runtimeType) {
    throw LogicConstructionException(
      'Pipeline reconstruction did not preserve ${source.runtimeType}.',
    );
  }
  return clone;
}

bool _containsNonDriveablePipelineSignal(Logic logic) {
  if (logic is Const || logic is LogicNet) {
    return true;
  }
  return logic is LogicStructure &&
      logic.leafElements.any(_containsNonDriveablePipelineSignal);
}

Conditional _pipelineAssignment(Logic receiver, Logic driver) {
  if (receiver is! LogicStructure || driver is! LogicStructure) {
    return receiver < driver;
  }

  final receiverLeaves = receiver.leafElements;
  final driverLeaves = driver.leafElements;
  if (receiverLeaves.length != driverLeaves.length) {
    throw LogicConstructionException(
      'Pipeline reconstruction did not preserve the structure of '
      '${receiver.name}.',
    );
  }

  return ConditionalGroup([
    for (var index = 0; index < receiverLeaves.length; index++)
      receiverLeaves[index] < driverLeaves[index],
  ]);
}

void _connectPipelineLogic(Logic receiver, Logic driver) {
  if (receiver is! LogicStructure || driver is! LogicStructure) {
    receiver <= driver;
    return;
  }

  final receiverLeaves = receiver.leafElements;
  final driverLeaves = driver.leafElements;
  if (receiverLeaves.length != driverLeaves.length) {
    throw LogicConstructionException(
      'Pipeline reconstruction did not preserve the structure of '
      '${receiver.name}.',
    );
  }

  for (var index = 0; index < receiverLeaves.length; index++) {
    receiverLeaves[index] <= driverLeaves[index];
  }
}

/// A simple pipeline, separating arbitrary combinational logic by flop stages.
class Pipeline {
  /// The clocks whose positive edges trigger the flops in this pipeline.
  final List<Logic> _clks;

  /// An optional reset signal for all pipelined signals.
  final Logic? reset;

  /// If `true`, then [reset] is asynchronous, if provided.
  final bool asyncReset;

  /// All the [_PipeStage]s for this [Pipeline]
  late final List<_PipeStage> _stages;

  /// Returns the number of stages in this pipeline.
  ///
  /// Note that this will be one greater than the number of elements in `stages`
  /// during construction, as well as one greater than the number of flop
  /// stages. This represents the count of chunks of combinational logic
  /// separated by flops.
  int get stageCount => _stages.length;

  /// A map of reset values for every signal.
  final Map<Logic, dynamic>? _resetValues;

  /// Tracks whether this [Pipeline] is done being constructed to conditionally
  /// run safety checks on API calls.
  bool _constructionComplete = false;

  /// Constructs a simple pipeline, separating arbitrary combinational logic by
  /// flop stages.
  ///
  /// Each stage in the list [stages] is a function whose sole parameter is a
  /// [PipelineStageInfo] object and which returns a [List] of [Conditional]
  /// objects.  Each stage can be thought of as being the contents of a
  /// [Combinational] block. Use the [PipelineStageInfo] object to grab signals
  /// for a given pipe stage. Flops are positive edge triggered based on [clk].
  ///
  /// Then `i`th element of [stages] defines the combinational logic driving a
  /// flop of index `i`. That is, the first entry in [stages] drives the first
  /// set of flops, so logic defined in the first stage combinationally consumes
  /// inputs to the [Pipeline]. The output of the [Pipeline] is driven by flops
  /// driven by the last entry of [stages].
  ///
  /// Signals to be pipelined can optionally be specified in the [signals] list.
  /// Any signal referenced in a stage via the [PipelineStageInfo] will
  /// automatically be included in the entire pipeline.
  ///
  /// If a [reset] signal is provided, then it will be consumed as an
  /// active-high reset for every signal through the pipeline. The default reset
  /// value is 0 for all signals, but that can be overridden by setting
  /// [resetValues] to the desired value. Every stage's flops for the keys of
  /// [resetValues] will be set to the same corresponding value. The values
  /// specified in [resetValues] should be a type acceptable to [Logic]'s `put`
  /// function.
  ///
  /// Each stage can be stalled independently using [stalls], where every index
  /// of [stalls] corresponds to the index of the stage to be stalled.  When a
  /// stage's stall is asserted, the output of that stage will not change.
  Pipeline(
    Logic clk, {
    List<List<Conditional> Function(PipelineStageInfo p)> stages = const [],
    List<Logic?>? stalls,
    List<Logic> signals = const [],
    Map<Logic, dynamic> resetValues = const {},
    Logic? reset,
    bool asyncReset = false,
  }) : this.multi(
          [clk],
          stages: stages,
          stalls: stalls,
          signals: signals,
          resetValues: resetValues,
          reset: reset,
          asyncReset: asyncReset,
        );

  /// Constructs a [Pipeline] with multiple triggers on any of [_clks].
  Pipeline.multi(
    this._clks, {
    List<List<Conditional> Function(PipelineStageInfo p)> stages = const [],
    List<Logic?>? stalls,
    List<Logic> signals = const [],
    Map<Logic, dynamic>? resetValues,
    this.reset,
    this.asyncReset = false,
  }) : _resetValues = resetValues == null ? null : Map.from(resetValues) {
    _stages = stages.map(_PipeStage.new).toList();
    _stages.add(_PipeStage((p) => [])); // output stage

    _setStalls(stalls);

    signals.forEach(_add);

    for (var stageIndex = 0; stageIndex < stageCount; stageIndex++) {
      Combinational.ssaWithTypes((ssa) {
        // keep track of the previously registered logics:
        final prevRegisteredLogics = _registeredLogics.toSet();

        // build the conditionals first so that we populate _registeredLogics
        final stageConditionals = _stages[stageIndex].operation(
          PipelineStageInfo._(this, stageIndex, ssa),
        );

        // if any new logics were registered, add some extra assignments
        // to make up the gap since it didn't get included in prior generations
        for (final l in _registeredLogics) {
          if (!prevRegisteredLogics.contains(l)) {
            for (var i = 0; i < stageIndex; i++) {
              // make sure to hook up in-to-out through main for .get's
              _connectPipelineLogic(get(l, i), _i(l, i));
              _connectPipelineLogic(_o(l, i), get(l, i));
            }
          }
        }

        return [
          for (final l in _registeredLogics)
            _pipelineAssignment(ssa(get(l, stageIndex)), _i(l, stageIndex)),
          ...stageConditionals,
        ];
      }, name: 'comb_stage$stageIndex');

      // do output connections as assignments so they can be collapsed
      for (final l in _registeredLogics) {
        _connectPipelineLogic(_o(l, stageIndex), get(l, stageIndex));
      }
    }

    _constructionComplete = true;
  }

  /// Sets up the stall signals across [_stages].
  void _setStalls(List<Logic?>? stalls) {
    if (stalls != null) {
      if (stalls.length != stageCount - 1) {
        throw Exception(
          'Stall list length (${stalls.length}) must match '
          'number of stages (${stageCount - 1}).',
        );
      }
      for (var i = 0; i < stageCount - 1; i++) {
        final stall = stalls[i];
        if (stall == null) {
          continue;
        }
        if (stall.width != 1) {
          throw Exception('Stall signal must be 1 bit, but found $stall.');
        }
        _stages[i].stall = stall;
      }
    }
  }

  /// Adds a new signal to be pipelined across all stages.
  void _add(Logic newLogic) {
    for (var i = 0; i < _stages.length; i++) {
      _stages[i]._addLogic(newLogic, i);
    }

    _connectPipelineLogic(_stages[0].input[newLogic]!, newLogic);
    final ffAssigns = <Conditional>[];
    for (var i = 1; i < _stages.length; i++) {
      final assignment =
          _pipelineAssignment(_i(newLogic, i), _o(newLogic, i - 1));
      final stall = _stages[i - 1].stall;
      ffAssigns.add(
        stall == null ? assignment : If(~stall, then: [assignment]),
      );
    }

    final resetValuesForNewLogic = <Logic, dynamic>{};
    if (_resetValues?.containsKey(newLogic) ?? false) {
      final stageResetVal = _resetValues![newLogic];
      for (var i = 1; i < _stages.length; i++) {
        resetValuesForNewLogic[_i(newLogic, i)] = stageResetVal;
      }
    }

    if (ffAssigns.isNotEmpty) {
      Sequential.multi(
        _clks,
        ffAssigns,
        reset: reset,
        resetValues: resetValuesForNewLogic,
        asyncReset: asyncReset,
        name: 'ff_${newLogic.name}',
      );
    }
  }

  /// The stage input for a signal associated with [logic] to [stageIndex].
  ///
  /// This is the output of the previous flop.
  Logic _i(Logic logic, [int? stageIndex]) {
    // Internal callers always pass stageIndex; this fallback protects future
    // private callers and mirrors the public default-stage behavior.
    stageIndex ??= _stages.length - 1; // coverage:ignore-line
    final stageLogic = _stages[stageIndex].input[logic]!;
    return stageLogic;
  }

  /// The stage output for a signal associated with [logic] to [stageIndex].
  ///
  /// This is the input to the next flop.
  Logic _o(Logic logic, [int? stageIndex]) {
    // Internal callers always pass stageIndex; this fallback protects future
    // private callers and mirrors the public default-stage behavior.
    stageIndex ??= _stages.length - 1; // coverage:ignore-line
    final stageLogic = _stages[stageIndex].output[logic]!;
    return stageLogic;
  }

  /// Returns true if [logic] is already a part of this [Pipeline].
  bool _isRegistered(Logic logic) => _stages[0].main.containsKey(logic);

  /// Returns a list of all [Logic]s which are part of this [Pipeline].
  Iterable<Logic> get _registeredLogics => _stages[0].main.keys;

  /// Gets the pipelined version of [logic].  By default [stageIndex] is the
  /// last stage (the output of the pipeline).
  ///
  /// During construction, if the signal is not already a part of this
  /// [Pipeline], the signal will be added to the [Pipeline]. After
  /// construction, only signals registered during construction can be accessed.
  ///
  /// Use [stageIndex] to select the value of [logic] at a specific stage of the
  /// pipeline. The [stageIndex] must be less than [stageCount].
  T get<T extends Logic>(T logic, [int? stageIndex]) {
    if (!_isRegistered(logic)) {
      if (_constructionComplete) {
        throw PortDoesNotExistException(
          'Signal $logic was not piped through this Pipeline.',
        );
      } else {
        _add(logic);
      }
    }

    stageIndex ??= _stages.length - 1;

    final stageLogic = _stages[stageIndex].main[logic]!;
    if (stageLogic is! T) {
      throw LogicConstructionException(
        'Pipeline reconstruction did not preserve the requested $T type.',
      );
    }
    return stageLogic;
  }
}

/// A multi-signal ready/valid [Pipeline].
class ReadyValidPipeline extends Pipeline {
  /// Indicates that valid contents are ready to be received
  /// at the output of the pipeline.
  late final Logic validPipeOut;

  /// Indicates that the pipeline is ready to accept new content.
  late final Logic readyPipeIn;

  /// Indicates that the input to the pipeline is valid.
  final Logic validPipeIn;

  /// Indicates that the receiver of the output of the pipeline
  /// is ready to pull out of the pipeline.
  final Logic readyPipeOut;

  /// Constructs a multi-signal ready/valid pipeline.
  ///
  /// The [validPipeIn] signal indicates that the input to the pipeline is
  /// valid.  The [readyPipeOut] signal indicates that the receiver of the
  /// output of the pipeline is ready to pull out of the pipeline.
  ///
  /// The [validPipeOut] signal indicates that valid contents are ready to be
  /// received at the output of the pipeline.  The [readyPipeIn] signal
  /// indicates that the pipeline is ready to accept new content.
  ///
  /// The pipeline will only progress through any stage, including the output,
  /// if both valid and ready are asserted at the same time.  This pipeline is
  /// capable of having bubbles, but they will collapse if downstream stages are
  /// backpressured.
  ///
  /// If contents are pushed in when the pipeline is not ready, they will be
  /// dropped.
  ///
  /// Note that the [resetValues] will take effect the same way as a normal
  /// [Pipeline], but the valid indication on the output will remain at 0 until
  /// a valid input has made its way from the input to the output.
  ReadyValidPipeline(
    Logic clk,
    Logic validPipeIn,
    Logic readyPipeOut, {
    List<List<Conditional> Function(PipelineStageInfo p)> stages = const [],
    Map<Logic, dynamic>? resetValues,
    List<Logic> signals = const [],
    Logic? reset,
    bool asyncReset = false,
  }) : this.multi(
          [clk],
          validPipeIn,
          readyPipeOut,
          stages: stages,
          resetValues: resetValues,
          signals: signals,
          reset: reset,
          asyncReset: asyncReset,
        );

  /// Creates a [ReadyValidPipeline] with multiple triggers.
  ReadyValidPipeline.multi(
    super._clks,
    this.validPipeIn,
    this.readyPipeOut, {
    List<List<Conditional> Function(PipelineStageInfo p)> stages = const [],
    super.resetValues,
    List<Logic> signals = const [],
    super.reset,
    super.asyncReset,
  }) : super.multi(
          stages: stages,
          signals: [validPipeIn, ...signals],
          stalls: List.generate(
            stages.length,
            (index) => Logic(name: 'stall_$index', naming: Naming.mergeable),
          ),
        ) {
    final valid = validPipeIn;

    final stalls = _stages.map((stage) => stage.stall).toList()
      ..removeLast(); // garbage value at the end

    final readys = List.generate(
      stages.length,
      (index) => Logic(name: 'ready_$index', naming: Naming.mergeable),
    )..add(readyPipeOut);

    for (var i = 0; i < stalls.length; i++) {
      readys[i] <= ~get(valid, i + 1) | readys[i + 1];
      stalls[i]! <= get(valid, i + 1) & ~readys[i + 1];
    }

    validPipeOut = get(valid);
    readyPipeIn = readys[0];
  }
}
