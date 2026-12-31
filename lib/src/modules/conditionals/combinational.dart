// Copyright (C) 2021-2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// combinational.dart
// Definition for combinational logic block.
//
// 2024 December
// Author: Max Korbel <max.korbel@intel.com>

import 'dart:collection';

import 'package:meta/meta.dart';
import 'package:rohd/rohd.dart';
import 'package:rohd/src/collections/epoch_set.dart';
import 'package:rohd/src/collections/traverseable_collection.dart';
import 'package:rohd/src/modules/conditionals/always.dart';
import 'package:rohd/src/modules/conditionals/execution_plan.dart';
import 'package:rohd/src/modules/conditionals/ssa.dart';
import 'package:rohd/src/signals/signals.dart'
    show KernelGate, KernelGates, SimulationKernel;
import 'package:rohd/src/utilities/settle_queue.dart';
import 'package:rohd/src/utilities/strongly_connected_components.dart';
import 'package:rohd/src/utilities/synchronous_propagator.dart';

/// Represents a block of combinational logic.
///
/// This is similar to an `always_comb` block in SystemVerilog.
class Combinational extends Always implements Deferrable {
  /// Constructs a new [Combinational] which executes [conditionals] in order
  /// procedurally.
  ///
  /// If any "write after read" occurs, then a [WriteAfterReadException] will
  /// be thrown since it could lead to a mismatch between simulation and
  /// synthesis.  See [Combinational.ssa] for more details.
  ///
  /// Once the containing [Module] has been built, re-evaluation waits until the
  /// current change has finished propagating, so that inputs which change
  /// together are handled by one execution. A block whose signals form a loop
  /// through another [Combinational] instead executes immediately on every
  /// change.
  Combinational(super._conditionals, {super.name = 'combinational'}) {
    // One listener per input both re-executes this when the input changes and
    // guards it against changing after it is read.
    for (final driver in assignedDriverToInputMap.keys) {
      driver.glitch.subscribe(
          _listeners[driver] = _CombinationalInput(this, reexecutes: true));
    }
    _execute(); // for initial values
  }

  /// Executes this, or schedules it to be executed, after an input changes.
  void _inputChanged() {
    if (_isDeferred) {
      _scheduleExecution();
    } else {
      _execute();
    }
  }

  /// Whether executions wait in the [SettleQueue] rather than happening as
  /// soon as an input changes.
  ///
  /// Immediate execution keeps a loop through several blocks on the call
  /// stack, which is how such a loop is detected.
  bool _isDeferred = false;

  /// Whether an execution is waiting in the [SettleQueue].
  bool get _isPending {
    final kernel = _kernel;
    return kernel != null ? kernel.isBlockPending(_record) : _isPendingHere;
  }

  set _isPending(bool isPending) {
    final kernel = _kernel;
    if (kernel != null) {
      kernel.setBlockPending(_record, isPending: isPending);
    } else {
      _isPendingHere = isPending;
    }
  }

  bool _isPendingHere = false;

  /// The kernel which keeps whether this is waiting or executing, in the
  /// record [_record], once it tells the listeners to the inputs of this of
  /// their changes, so that it can tell which changes they need not hear of.
  SimulationKernel? _kernel;
  int _record = -1;

  /// The [SettleQueue.drain] that [_drainExecutions] is counting.
  int _drainCounted = 0;

  /// How many times this has been scheduled during [_drainCounted].
  int _drainExecutions = 0;

  /// The most times one block may execute while a single change settles, before
  /// it is considered to be part of an oscillating loop.
  static const int _maxExecutionsPerDrain = 10000;

  void _scheduleExecution() {
    // Changes during execution are caused by this block's own outputs, and
    // this is imperative style, so don't loop.
    if (_isPending || _isExecuting) {
      return;
    }

    if (_drainCounted != SettleQueue.drain) {
      _drainCounted = SettleQueue.drain;
      _drainExecutions = 0;
    }

    _drainExecutions++;
    _isPending = true;
    SettleQueue.schedule(this);
  }

  @override
  void evaluateDeferred() {
    _isPending = false;

    if (_drainExecutions > _maxExecutionsPerDrain) {
      throw CombinationalLoopException('$this');
    }

    _execute();
  }

  @override
  void cancelDeferred() => _isPending = false;

  /// Defers execution of every [Combinational] within [top] which is not in a
  /// loop of signals that passes through another one.
  ///
  /// A block whose signals only loop through itself is deferred, since it
  /// ignores changes which it causes while executing.
  @internal
  static void deferWithin(Module top) {
    final blocks = <Combinational>[];
    final modules = [top];
    while (modules.isNotEmpty) {
      final module = modules.removeLast();
      if (module is Combinational) {
        blocks.add(module);
      }
      modules.addAll(module.subModules);
    }

    final dependentsWithinBlocks = HashMap<Object, List<Object>>.identity();
    for (final block in blocks) {
      for (final conditional in block.conditionals) {
        block._mapDependents(conditional, dependentsWithinBlocks);
      }
    }

    final looped = HashSet<Combinational>.identity();
    for (final loop in stronglyConnectedComponents<Object>(
        blocks.expand((block) => block.outputs.values),
        (node) => dependentsWithinBlocks[node] ?? _dependents(node))) {
      final blocksInLoop = HashSet<Combinational>.identity();
      for (final node in loop) {
        final module = node is Logic ? node.parentModule : node;
        if (module is Combinational) {
          blocksInLoop.add(module);
        }
      }
      if (blocksInLoop.length > 1) {
        looped.addAll(blocksInLoop);
      }
    }

    for (final block in blocks) {
      block._isDeferred = !looped.contains(block);
    }
  }

  /// Records in [dependents] what may change as an immediate result of a change
  /// to each input of this block that [conditional] reads, and to
  /// [conditional] itself.
  ///
  /// An output depends on the drivers assigned to it and on every condition
  /// which decides whether those assignments happen.
  void _mapDependents(
      Conditional conditional, Map<Object, List<Object>> dependents) {
    final Iterable<Logic> ownDrivers;
    if (conditional is If) {
      ownDrivers = conditional.iffs.map((iff) => iff.condition);
    } else if (conditional is Case) {
      ownDrivers = [
        conditional.expression,
        ...conditional.items.map((item) => item.value),
      ];
    } else if (conditional is ConditionalGroup) {
      ownDrivers = const [];
    } else {
      ownDrivers = conditional.drivers;
    }

    for (final driver in ownDrivers) {
      for (final input in driverInputs(driver)) {
        (dependents[input] ??= []).add(conditional);
      }
    }

    dependents[conditional] = conditional.conditionals.isEmpty
        ? [
            for (final receiver in conditional.receivers)
              assignedReceiverToOutputMap[receiver]!,
          ]
        : conditional.conditionals;

    for (final contained in conditional.conditionals) {
      _mapDependents(contained, dependents);
    }
  }

  /// The signals and modules which may change as an immediate result of a
  /// change to [node], which is either a [Logic] or a [Module].
  ///
  /// The outputs of a module which are not driven by a connection are assumed
  /// to depend on all of its inputs.
  static Iterable<Object> _dependents(Object node) {
    if (node is Module) {
      return [
        for (final output in node.outputs.values)
          if (output is LogicStructure)
            ...output.leafElements
                .where((element) => element.srcConnection == null)
          else if (output.srcConnection == null)
            output,
        ...node.inOuts.values,
      ];
    }

    final signal = node as Logic;
    final module = signal.parentModule;
    return [
      ...signal.dstConnections,
      if (signal.isNet) ...signal.srcConnections,
      // a sequential block only changes its outputs on a clock edge
      if (module != null &&
          module is! Sequential &&
          (signal.isInput || signal.isInOut))
        module,
    ];
  }

  /// An internal counter to keep track of unique contexts
  /// per [Combinational.ssa].
  static int _ssaContextCounter = 0;

  /// Constructs a new [Combinational] where [construct] generates a list of
  /// [Conditional]s which use the provided remapping function to enable
  /// a "static single-asssignment" (SSA) form for procedural execution. The
  /// Wikipedia article has a good explanation:
  /// https://en.wikipedia.org/wiki/Static_single-assignment_form
  ///
  /// In SystemVerilog, an `always_comb` block can easily produce
  /// non-synthesizable or ambiguous design blocks which can lead to subtle
  /// bugs and mismatches between simulation and synthesis.  Since
  /// [Combinational] maps directly to an `always_comb` block, it is also
  /// susceptible to these types of issues in the path to synthesis.
  ///
  /// A large class of  these issues can be prevented by avoiding a "write after
  /// read" scenario, where a signal is assigned a value after that value would
  /// have had an impact on prior procedural assignment in that same
  /// [Combinational] execution.
  ///
  /// [Combinational.ssa] remaps signals such that signals are only "written"
  /// once.
  ///
  /// The below example shows a simple use case:
  /// ```dart
  /// Combinational.ssa((s) => [
  ///   s(y) < 1,
  ///   s(y) < s(y) + 1,
  /// ]);
  /// ```
  ///
  /// Note that every variable in this case must be "initialized" before it
  /// can be used.
  ///
  /// Note that signals returned by the remapping function (`s`) are tied to
  /// this specific instance of [Combinational] and shouldn't be used elsewhere
  /// or you may see unexpected behavior.  Also note that each instance of
  /// signal returned by the remapping function should be used in at most
  /// one [Conditional] and on either the receiving or driving side, but not
  /// both.  These restrictions are generally easy to adhere to unless you do
  /// something strange.
  ///
  /// There is a construction-time performance penalty for usage of this
  /// roughly proportional to the size of the design feeding into this instance.
  /// This is because it must search for any remapped signals along the entire
  /// combinational and sequential path feeding into each [Conditional].  This
  /// penalty is purely at generation time, not in simulation or the actual
  /// generated design.  For very large designs, this penalty can be
  /// mitigated by constructing the [Combinational.ssa] before connecting
  /// inputs to the rest of the design, but usually the impact is so small
  /// that it will not be noticeable.
  ///
  factory Combinational.ssa(
          List<Conditional> Function(Logic Function(Logic signal) s) construct,
          {String name = 'combinational_ssa'}) =>
      Combinational._constructSsa(construct, name: name);

  /// Creates SSA combinational logic with type-preserving proxies.
  ///
  /// This supports internal users, such as [Pipeline], that need an SSA
  /// callback to retain concrete signal types and configuration.
  @internal
  factory Combinational.ssaWithTypes(
    List<Conditional> Function(Logic Function(Logic signal) s) construct, {
    String name = 'combinational_ssa',
  }) =>
      Combinational._constructSsa(construct, name: name, preserveTypes: true);

  factory Combinational._constructSsa(
    List<Conditional> Function(Logic Function(Logic signal) s) construct, {
    required String name,
    bool preserveTypes = false,
  }) {
    final context = _ssaContextCounter++;

    final ssas = <Logic>{};

    Logic getSsa(Logic ref) {
      final newSsa = SsaLogic.create(
        ref,
        context,
        preserveTypes: preserveTypes,
      );
      ssas.addAll(SsaLogic.proxyLeaves(newSsa, context: context));
      return newSsa;
    }

    final conditionals = construct(getSsa);

    ssas.forEach(_updateSsaDriverMap);

    _processSsa(conditionals, context: context);

    // no need to keep any of this old info around anymore
    signalToSsaDrivers.clear();

    return Combinational(conditionals, name: name);
  }

  /// A map from SSA proxies to signals that they drive.
  ///
  /// This only stores information temporarily during construction of a
  /// [Combinational.ssa] and clears afterwards.
  @internal
  static final Map<Logic, Set<Logic>> signalToSsaDrivers = {};

  /// Tags each downstream [Logic] from [ssaDriver] as such in
  /// [signalToSsaDrivers].
  static void _updateSsaDriverMap(Logic ssaDriver) {
    final toParse = TraverseableCollection<Logic>()
      ..addAll(ssaDriver.dstConnections);
    for (var i = 0; i < toParse.length; i++) {
      final tpi = toParse[i];

      signalToSsaDrivers.putIfAbsent(tpi, () => <Logic>{}).add(ssaDriver);

      if (tpi.isInput && tpi.parentModule! is SystemVerilog) {
        toParse.addAll(tpi.parentModule!.outputs.values);
      } else {
        toParse.addAll(tpi.dstConnections);
      }

      // This is critical to make sure we are notifying downstream SSA's even
      // if they are driven as a result of being a part of a modified structure.
      if (tpi.parentStructure != null) {
        toParse.add(tpi.parentStructure!);
      }

      // This is probably unnecessary, as the SSA would not allow someone to
      // reference an element of a structure without separately SSA'ing it.
      // However, leaving this in here just in case (probably negligible perf
      // impact).
      if (tpi is LogicStructure && !SsaLogic.containsTypedProxy(tpi)) {
        toParse.addAll(tpi.elements);
      }
    }
  }

  /// Executes the remapping for all the [conditionals] recursively.
  static void _processSsa(List<Conditional> conditionals,
      {required int context}) {
    var mappings = <Logic, Logic>{};
    for (final conditional in conditionals) {
      // ignore: invalid_use_of_protected_member, invalid_use_of_visible_for_overriding_member - special case that combinational can call it
      mappings = conditional.processSsa(mappings, context: context);
    }

    for (final mapping in mappings.entries) {
      if (mapping.key.srcConnection != null) {
        throw MappedSignalAlreadyAssignedException(mapping.key.name);
      }

      mapping.key <= mapping.value;
    }
  }

  /// Keeps track of whether this block is already mid-execution, in order to
  /// detect reentrance.
  bool get _isExecuting {
    final kernel = _kernel;
    return kernel != null ? kernel.isBlockExecuting(_record) : _isExecutingHere;
  }

  set _isExecuting(bool isExecuting) {
    final kernel = _kernel;
    if (kernel != null) {
      kernel.setBlockExecuting(_record, isExecuting: isExecuting);
    } else {
      _isExecutingHere = isExecuting;
    }
  }

  bool _isExecutingHere = false;

  /// Keeps track of already-driven logics during [_execute].
  ///
  /// Must be cleared at the end of each [_execute].
  final EpochSet<Logic> _drivenLogics = EpochSet<Logic>();

  /// Counts executions, so that a signal [_guard]ed in the current one can be
  /// told apart from one guarded in an earlier one.
  int _execution = 0;

  /// The listener to each signal this reads, which notes the [_execution] in
  /// which the signal was last [_guard]ed.
  ///
  /// Each signal keeps one listener, rather than subscribing and cancelling on
  /// every execution.
  final Map<Logic, _CombinationalInput> _listeners = HashMap();

  /// A function that sub-[Conditional]s should call to guard signals they
  /// are consuming.
  void _guard(Logic toGuard) {
    _guardFor(toGuard).execution = _execution;
  }

  /// The listener to [signal], which guards it.
  ///
  /// A signal read by a [Conditional] which does not list it as a driver has
  /// no listener yet, so it is given one which only guards it.
  _CombinationalInput _guardFor(Logic signal) => _listeners[signal] ??=
      signal.glitch.subscribe(_CombinationalInput(this, reexecutes: false))
          as _CombinationalInput;

  /// What executing this does, once it has been built.
  ExecutionPlan? _plan;

  @override
  @internal
  void bindSimulation() {
    super.bindSimulation();

    final builder =
        ExecutionPlanBuilder(guardFor: _guardFor, drivenSet: _drivenLogics);
    for (final conditional in conditionals) {
      conditional.compileInto(builder);
    }
    _plan = builder.toPlan();
    _alwaysDrivesAll =
        _plan!.alwaysDriven == assignedReceiverToOutputMap.length;

    // including those which only guard what the plan reads
    _listeners.values.forEach(SimulationKernel.pend);
  }

  /// Whether however [_plan] runs, it drives every signal this could, so that
  /// there is no need to look for those left undriven.
  bool _alwaysDrivesAll = false;

  /// Performs the functional behavior of this block.
  void _execute() {
    if (_isExecuting) {
      // this combinational is already executing, which means an input has
      // changed as a result of some output of this combinational changing.
      // this is imperative style, so don't loop
      return;
    }

    _isExecuting = true;
    if (_execution == ReadGuard.lastExecution) {
      // start counting again, with no signal read in any execution
      _execution = 0;
      for (final listener in _listeners.values) {
        listener.execution = -1;
      }
    }
    _execution++;

    final plan = _plan;
    if (_alwaysDrivesAll) {
      plan!.run(null, _guard, _execution);
      _isExecuting = false;
      return;
    }

    if (plan != null) {
      plan.run(_drivenLogics, _guard, _execution);
    } else {
      // indexed, since this runs too often to make an iterator each time
      final toExecute = conditionalsToExecute;
      for (var i = 0; i < toExecute.length; i++) {
        // ignore: invalid_use_of_protected_member - special case, combo can call
        toExecute[i].execute(_drivenLogics, _guard);
      }
    }

    // combinational must always drive all outputs or else you get X!
    if (assignedReceiverToOutputMap.length != _drivenLogics.length) {
      for (final receiverOutputPair in assignedReceiverToOutputMap.entries) {
        if (!_drivenLogics.contains(receiverOutputPair.key)) {
          receiverOutputPair.value.put(LogicValue.x, fill: true);
        }
      }
    }

    // clean up after execution
    _drivenLogics.clear();

    _isExecuting = false;
  }

  @override
  String alwaysVerilogStatement(Map<String, String> inputs) => 'always_comb';

  @override
  String assignOperator() => '=';
}

/// A listener to a signal read by a [Combinational].
///
/// While the block is executing, a change of the signal after it was read in
/// that execution throws a [WriteAfterReadException], and any other change is
/// ignored, since it is caused by the block itself. Otherwise, a change of an
/// input re-executes the block.
class _CombinationalInput extends SynchronousSubscription<LogicValueChanged>
    with ReadGuard
    implements KernelGate {
  /// The block which reads the signal.
  final Combinational _combinational;

  /// Whether a change of the signal re-executes the block, which it does for
  /// the drivers of its conditionals.
  final bool _reexecutes;

  _CombinationalInput(this._combinational, {required bool reexecutes})
      : _reexecutes = reexecutes,
        super.direct();

  @override
  void describeTo(KernelGates gates) {
    // the kernel tells this of a change only when what follows would do
    // something, which it can tell from what the block keeps with it
    final combinational = _combinational;
    final kernel = combinational._kernel;
    if (kernel == null) {
      final isPending = combinational._isPending;
      final isExecuting = combinational._isExecuting;
      combinational
        .._record = gates.block(-1, reexecutes: _reexecutes)
        .._kernel = gates.kernel
        .._isPending = isPending
        .._isExecuting = isExecuting;
    } else if (identical(kernel, gates.kernel)) {
      gates.block(combinational._record, reexecutes: _reexecutes);
    }
  }

  @override
  void notify(LogicValueChanged args) {
    final combinational = _combinational;
    if (combinational._isExecuting) {
      if (execution == combinational._execution) {
        throw WriteAfterReadException();
      }
    } else if (_reexecutes) {
      combinational._inputChanged();
    }
  }
}
