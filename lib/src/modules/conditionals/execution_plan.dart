// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// execution_plan.dart
// A flat form of the conditionals of a built block, for executing them.
//
// 2026 December 29
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:collection';
import 'dart:typed_data';

import 'package:meta/meta.dart';
import 'package:rohd/rohd.dart';
import 'package:rohd/src/collections/epoch_set.dart';
import 'package:rohd/src/modules/conditionals/conditional.dart';
import 'package:rohd/src/signals/signals.dart'
    show KernelEdgeAction, SimulationKernel, SimulationWire, WideSignals;

/// Notes which execution of a block last read a signal, so that a change to
/// that signal later in the same execution can be detected.
@internal
mixin ReadGuard {
  /// The execution of the block in which the signal was last read.
  int get execution => _executions?[_executionAt] ?? _execution;
  set execution(int execution) {
    final executions = _executions;
    if (executions != null) {
      executions[_executionAt] = execution;
    } else {
      _execution = execution;
    }
  }

  int _execution = -1;

  /// Where the plan of the block keeps [execution], at [_executionAt], once it
  /// has one, so that noting a read reaches an array rather than this.
  ///
  /// An execution is at most [lastExecution], to fit.
  Int32List? _executions;
  int _executionAt = 0;

  /// The last number an execution may have.
  static const int lastExecution = 0x7fffffff;
}

/// The conditionals of a built block, flattened into an array of instructions
/// over arrays of what they read and write.
///
/// Executing this does what executing each conditional in turn would, but
/// reaches only a few arrays, which are allocated together, rather than the
/// objects of every conditional, so that a large design touches fewer cache
/// lines on each execution.
@internal
final class ExecutionPlan implements KernelEdgeAction {
  /// Assigns a value: the index in [_assigns], the index in [_readIn] or -1,
  /// the index in [_reads], and the index in [_writes].
  static const int _assign = 0;

  /// Notes a read: the index in [_readIn].
  static const int _guard = 1;

  /// Branches on a condition: the index in [_reads], where to go if it is 0,
  /// and where to go if it is neither 0 nor 1. If it is 1, the next
  /// instruction follows.
  static const int _branch = 2;

  /// Goes to the given position.
  static const int _jump = 3;

  /// Executes a conditional as usual: the index in [_conditionals].
  static const int _execute = 4;

  /// Drives X onto the receivers of a conditional: the index in
  /// [_conditionals].
  static const int _driveX = 5;

  /// Selects an item of a [Case]: the index of the [Case] in
  /// [_conditionals], the index in [_reads] of its expression, which those of
  /// its items follow, the number of items, then where to go for each item,
  /// if none is selected, and if X should be driven, then for each item
  /// whether a `z` in its value matches anything.
  ///
  /// Then, for a [Case] which looks for another item to match after one has,
  /// its index in [_selectingFrom], and where to go when there is no other,
  /// or -1 for one which does not. What an item which matches does ends by
  /// coming back here to look for another, which there should not be.
  static const int _select = 6;

  /// As [_select], for a [Case] whose expression and items are all held by
  /// [SimulationKernel], so that the item is selected from their bits.
  static const int _selectFromBits = 7;

  /// Starts looking for the items of a [Case] which match, when it may look
  /// for more than one: its index in [_selectingFrom].
  static const int _startSelecting = 8;

  /// Where in [_code] each [_select] is which could be a [_selectFromBits].
  final Int32List _selects;

  /// For each [Case] which looks for another item to match after one has, the
  /// item to look from, which is not the first once one has matched, or -1
  /// once a second has.
  final Int32List _selectingFrom;

  /// For each such [Case], the value of its expression when it started
  /// looking, as bits if that is what it compares, and otherwise as an object.
  ///
  /// These are kept here rather than by a run, since neither kind of block
  /// runs its plan again while it is running. The bits are only made room
  /// for where they are used, which is not where 64-bit lists are missing.
  late final Int64List _selectingBits = Int64List(_selectingFrom.length);
  final List<LogicValue?> _selectingValues;

  final Int32List _code;
  final List<DriverValueReader> _reads;
  final List<SimulationWire> _writes;

  /// The execution of the block in which each of the signals it guards was
  /// last read, which is what its [ReadGuard] gives from then on.
  final Int32List _readIn;
  final List<ConditionalAssign> _assigns;
  final List<EpochSetEntry<Logic>?> _drivenEntries;
  final List<Conditional> _conditionals;

  /// How many signals are driven however this runs, or a negative number if
  /// that cannot be told, as it cannot if a conditional executes as usual.
  ///
  /// A block which drives all it could has no need to be told what was driven.
  late final int alwaysDriven = _countAlwaysDriven();

  /// For each of [_reads], the signal of [SimulationKernel] which holds what
  /// it reads, [_readsSample] if it reads a sample, or [_readsOtherwise].
  final Int32List _readSignals;

  /// For each of [_assigns], the signal of [SimulationKernel] which it drives,
  /// if the kernel holds its receiver, [_notYetLinked] until that is known, or
  /// [_neverLinked] if what it reads is not the width of its receiver.
  final Int32List _destinations;

  /// In [_readSignals] for a reader of a sample.
  static const int _readsSample = -2;

  /// In [_readSignals] for a reader of anything not held by the kernel.
  static const int _readsOtherwise = -1;

  /// In [_destinations] for a receiver not held, or not yet known to be held,
  /// by the kernel.
  static const int _notYetLinked = -1;

  /// In [_destinations] for an assignment which the kernel cannot make.
  static const int _neverLinked = -2;

  ExecutionPlan._(ExecutionPlanBuilder builder)
      : _code = Int32List.fromList(builder._code),
        _reads = List.of(builder._reads, growable: false),
        _writes = List.of(builder._writes, growable: false),
        _readIn = Int32List(builder._guards.length),
        _assigns = List.of(builder._assigns, growable: false),
        _drivenEntries = List.of(builder._drivenEntries, growable: false),
        _conditionals = List.of(builder._conditionals, growable: false),
        _selects = Int32List.fromList(builder._selects),
        _selectingFrom = Int32List(builder._selectingCount),
        _selectingValues = List.filled(builder._selectingCount, null),
        _readSignals = Int32List(builder._reads.length)
          ..fillRange(0, builder._reads.length, _readsOtherwise),
        _destinations = Int32List.fromList([
          for (final sameWidth in builder._assignsSameWidth)
            if (sameWidth) _notYetLinked else _neverLinked
        ]) {
    for (var i = 0; i < builder._guards.length; i++) {
      final guard = builder._guards[i];
      _readIn[i] = guard.execution;
      guard
        .._executions = _readIn
        .._executionAt = i;
    }
    _threadJumps();
    SimulationKernel.pendLink([
      ..._writes,
      for (final reader in _reads)
        if (reader.wire case final wire?) wire,
    ], _linkToKernel);
  }

  /// Has whatever goes to a [_jump] go where that jump goes instead.
  void _threadJumps() {
    final code = _code;
    int whereFrom(int position) {
      var to = position;
      for (var hops = 0;
          to >= 0 && to < code.length && code[to] == _jump && hops < 64;
          hops++) {
        to = code[to + 1];
      }
      return to;
    }

    var at = 0;
    while (at < code.length) {
      switch (code[at]) {
        case _assign:
          at += 5;
        case _branch:
          code[at + 2] = whereFrom(code[at + 2]);
          code[at + 3] = whereFrom(code[at + 3]);
          at += 4;
        case _jump:
          code[at + 1] = whereFrom(code[at + 1]);
          at += 2;
        case _select:
          final count = code[at + 3];
          for (var i = at + 4; i < at + 6 + count; i++) {
            code[i] = whereFrom(code[i]);
          }
          code[at + 7 + 2 * count] = whereFrom(code[at + 7 + 2 * count]);
          at += 8 + 2 * count;
        default:
          at += 2;
      }
    }
  }

  /// How many signals are driven on every way through the instructions, or a
  /// negative number if a conditional which executes as usual may drive some.
  int _countAlwaysDriven() {
    final code = _code;
    final numbers = <Logic, int>{};
    BigInt bitOf(Logic receiver) =>
        BigInt.one << (numbers[receiver] ??= numbers.length);

    // the signals driven on every way to each position, where known, and
    // then on every way back to each selection which looks for another item
    // to match, since where it goes next is not where it goes at first
    final positions = code.length + 1;
    final drivenBefore = List<BigInt?>.filled(2 * positions, null);
    final toFollow = <int>[];
    void reach(int position, BigInt driven, {bool isStarting = false}) {
      final isBack = !isStarting &&
          position < code.length &&
          (code[position] == _select || code[position] == _selectFromBits) &&
          code[position + 6 + 2 * code[position + 3]] >= 0;
      final at = isBack ? positions + position : position;
      final known = drivenBefore[at];
      final onEveryWay = known == null ? driven : known & driven;
      if (onEveryWay != known) {
        drivenBefore[at] = onEveryWay;
        if (position < code.length) {
          toFollow.add(at);
        }
      }
    }

    reach(0, BigInt.zero, isStarting: true);
    while (toFollow.isNotEmpty) {
      final following = toFollow.removeLast();
      final isBack = following >= positions;
      final at = isBack ? following - positions : following;
      var driven = drivenBefore[following]!;
      switch (code[at]) {
        case _assign:
          reach(at + 5, driven | bitOf(_assigns[code[at + 1]].receiver));
        case _branch:
          reach(at + 4, driven);
          reach(code[at + 2], driven);
          reach(code[at + 3], driven);
        case _jump:
          reach(code[at + 1], driven);
        case _execute:
          return -1;
        case _driveX:
          for (final receiver in _conditionals[code[at + 1]].receivers) {
            driven |= bitOf(receiver);
          }
          reach(at + 2, driven);
        case _startSelecting:
          reach(at + 2, driven, isStarting: true);
        case _select:
        case _selectFromBits:
          // an item, and then either none or X at first, or no other once
          // one has matched
          final count = code[at + 3];
          for (var i = at + 4; i < at + 4 + count; i++) {
            reach(code[i], driven);
          }
          reach(code[at + 5 + count], driven);
          reach(code[at + (isBack ? 7 + 2 * count : 4 + count)], driven);
        default:
          reach(at + 2, driven);
      }
    }

    var atEnd = drivenBefore[code.length];
    if (atEnd == null) {
      return -1;
    }
    var count = 0;
    while (atEnd! != BigInt.zero) {
      atEnd &= atEnd - BigInt.one;
      count++;
    }
    return count;
  }

  /// Takes up which of the signals this reads and drives are held by
  /// [kernel], so that they are read and driven there without reaching their
  /// wires.
  void _linkToKernel(SimulationKernel kernel) {
    _kernel = kernel;
    for (var i = 0; i < _reads.length; i++) {
      final reader = _reads[i];
      final wire = reader.wire;
      final sample = reader.sample;
      _readSignals[i] = wire != null
          ? _held(kernel.signalOf(wire), WideSignals.signalOf(kernel, wire))
          : sample == null
              ? _readsOtherwise
              : identical(sample.heldBy, kernel)
                  ? _held(sample.kernelSample, sample.wideSample)
                  : _readsSample;
    }

    for (var i = 0; i < _writes.length; i++) {
      if (_destinations[i] == _notYetLinked) {
        _destinations[i] = _held(kernel.signalOf(_writes[i]),
            WideSignals.signalOf(kernel, _writes[i]));
      }
    }

    // an item is selected from bits if the kernel holds all that is compared
    for (final at in _selects) {
      final first = _code[at + 2];
      final count = _code[at + 3];
      var allHeld = true;
      for (var i = first; i <= first + count; i++) {
        allHeld &= _readSignals[i] >= 0;
      }
      if (allHeld) {
        _code[at] = _selectFromBits;
      }
    }
  }

  /// Drives [receiver] with what [reader] reads, copying the bits of a value
  /// held as bits rather than making an object for it.
  static void _assignFrom(DriverValueReader reader, SimulationWire receiver) {
    if (receiver.holdsBits) {
      final wire = reader.wire;
      if (wire != null) {
        receiver.driveFrom(wire);
        return;
      }

      final sample = reader.sample;
      if (sample != null &&
          sample.holdsBits &&
          receiver.width == reader.input.width) {
        receiver.driveBits(sample.bits, sample.invalidBits, sample.valueIfMade);
        return;
      }
    }

    receiver.drive(reader.value);
  }

  @override
  void runOnEdge() => run(null, null, 0);

  /// Executes the conditionals, as each one's `execute` would with
  /// [drivenSignals] and [guard], where [execution] counts the executions of
  /// the block for its [ReadGuard]s.
  void run(Set<Logic>? drivenSignals, void Function(Logic toGuard)? guard,
      int execution) {
    // failures are caught here, around the loop rather than within it, since
    // what a loop keeps across something which may be caught, it keeps in
    // memory
    try {
      _run(drivenSignals, guard, execution);
    } on WriteAfterReadException catch (e) {
      final assigning = _assigning;
      if (assigning < 0) {
        rethrow;
      }
      _assigning = -1;
      throw _assigns[assigning].withPath(e);
    }
  }

  /// The index in [_assigns] of the assignment being made, if one is.
  int _assigning = -1;

  /// The kernel which holds the signals this reads and drives which have
  /// places in [_readSignals] and [_destinations], if any do.
  SimulationKernel? _kernel;

  @pragma('vm:never-inline')
  void _run(Set<Logic>? drivenSignals, void Function(Logic toGuard)? guard,
      int execution) {
    final code = _code;
    final end = code.length;

    // there is one if any signal is held by it
    final kernel = _kernel;
    var at = 0;
    while (at < end) {
      // the commonest are looked for first, and what is rare is done apart
      // from this loop, so that the loop keeps little
      final operation = code[at];
      if (operation == _assign) {
        final index = code[at + 1];
        final guardIndex = code[at + 2];
        if (guardIndex >= 0) {
          _readIn[guardIndex] = execution;
        }
        final destination = _destinations[index];
        final source = _readSignals[code[at + 3]];
        _assigning = index;
        if (destination >= 0 && source >= 0) {
          // both are held by the kernel, at the same width
          kernel!.drive(
              destination, kernel.bitsOf(source), kernel.invalidBitsOf(source));
        } else {
          _assignOtherwise(at, destination, source);
        }
        _assigning = -1;
        if (drivenSignals != null) {
          final drivenEntry = _drivenEntries[index];
          if (drivenEntry != null &&
              identical(drivenEntry.set, drivenSignals)) {
            drivenEntry.add();
          } else {
            _assigns[index].noteDriven(drivenSignals);
          }
        }
        at += 5;
      } else if (operation == _branch) {
        final signal = _readSignals[code[at + 1]];

        // 1 for a 1, 0 for a 0, and -1 for neither
        final condition = signal < 0
            ? _conditionOtherwise(at)
            : kernel!.invalidBitsOf(signal) != 0
                ? -1
                : kernel.bitsOf(signal);
        if (condition == 1) {
          at += 4;
        } else if (condition == 0) {
          at = code[at + 2];
        } else {
          at = code[at + 3];
        }
      } else if (operation == _jump) {
        at = code[at + 1];
      } else if (operation == _guard) {
        _readIn[code[at + 1]] = execution;
        at += 2;
      } else {
        at = _runOther(at, drivenSignals, guard);
      }
    }
  }

  /// In [_readSignals] and [_destinations], what is held by the kernel as the
  /// signal [signal], if that is not negative, or by [WideSignals] as [wide],
  /// if that is not, or -1 if it is held by neither.
  static int _held(int signal, int wide) => signal >= 0
      ? signal
      : wide >= 0
          ? _heldWide - wide
          : -1;

  /// In [_readSignals] and [_destinations], this less the signal for one held
  /// by [WideSignals].
  static const int _heldWide = -16;

  /// Makes the assignment at [at], which is not from one signal held by the
  /// kernel to another, where [destination] and [source] are what it has in
  /// [_destinations] and [_readSignals].
  @pragma('vm:never-inline')
  void _assignOtherwise(int at, int destination, int source) {
    if (destination <= _heldWide && source <= _heldWide) {
      // both are held as words, at the same width
      WideSignals.driveFrom(
          _kernel!, _heldWide - destination, _heldWide - source);
      return;
    }

    final index = _code[at + 1];
    final readAt = _code[at + 3];
    if (destination >= 0 && source == _readsSample) {
      final sample = _reads[readAt].sample!;
      if (sample.holdsBits) {
        _kernel!.drive(destination, sample.bits, sample.invalidBits);
        return;
      }
    }
    _assignFrom(_reads[readAt], _writes[index]);
  }

  /// The condition of the [_branch] at [at], which is not held by the kernel:
  /// 1 for a 1, 0 for a 0, and -1 for neither.
  @pragma('vm:never-inline')
  int _conditionOtherwise(int at) {
    final reader = _reads[_code[at + 1]];
    final wire = reader.wire;
    if (wire != null && wire.holdsBits) {
      return wire.invalidBits != 0 ? -1 : wire.bits;
    }

    final value = reader.value;
    return value == LogicValue.one
        ? 1
        : value == LogicValue.zero
            ? 0
            : -1;
  }

  /// Does what the instruction at [at] does, which is not one of those [_run]
  /// does itself, and returns where to go.
  @pragma('vm:never-inline')
  int _runOther(
      int at, Set<Logic>? drivenSignals, void Function(Logic toGuard)? guard) {
    final code = _code;
    switch (code[at]) {
      case _execute:
        // ignore: invalid_use_of_protected_member - the block executes these
        _conditionals[code[at + 1]].execute(drivenSignals, guard);
        return at + 2;
      case _driveX:
        // ignore: invalid_use_of_protected_member - as the conditional would
        _conditionals[code[at + 1]].driveX(drivenSignals);
        return at + 2;
      case _startSelecting:
        _selectingFrom[code[at + 1]] = 0;
        return at + 2;
      default:
        return _afterSelecting(at);
    }
  }

  /// Selects an item for the [_select] at [at], and returns where to go.
  ///
  /// This is apart from [run] so that it does not weigh on the loop there.
  @pragma('vm:never-inline')
  int _afterSelecting(int at) {
    final code = _code;
    final first = code[at + 2];
    final count = code[at + 3];
    final selecting = code[at + 6 + 2 * count];
    final from = selecting < 0 ? 0 : _selectingFrom[selecting];
    var selected = -1;
    if (from < 0) {
      // a second item matched, which is what should not happen
      selected = -2;
    } else if (code[at] == _selectFromBits) {
      // as [Case.selectItem] and [CaseZ] do, on bits
      final kernel = _kernel!;
      final expression = _readSignals[first];
      var bits = 0;
      if (from > 0) {
        bits = _selectingBits[selecting];
      } else if (kernel.invalidBitsOf(expression) != 0) {
        selected = -2;
      } else {
        bits = kernel.bitsOf(expression);
        if (selecting >= 0) {
          _selectingBits[selecting] = bits;
        }
      }

      for (var i = from; selected == -1 && i < count; i++) {
        final item = _readSignals[first + 1 + i];
        final itemBits = kernel.bitsOf(item);
        final itemInvalidBits = kernel.invalidBitsOf(item);
        if (itemInvalidBits != 0 &&
            (code[at + 6 + count + i] == 0 ||
                itemInvalidBits & ~itemBits != 0)) {
          // not just the `z` of a wildcard, so nothing can be told
          selected = -2;
        } else if ((bits ^ itemBits) & ~itemInvalidBits == 0) {
          selected = i;
        }
      }
    } else {
      final LogicValue value;
      if (from > 0) {
        value = _selectingValues[selecting]!;
      } else {
        value = _reads[first].value;
        if (selecting >= 0) {
          _selectingValues[selecting] = value;
        }
      }
      selected = (_conditionals[code[at + 1]] as Case)
          .selectItem(_reads, first, value, from);
    }

    if (selected >= 0) {
      if (selecting >= 0) {
        _selectingFrom[selecting] = from > 0 ? -1 : selected + 1;
      }
      return code[at + 4 + selected];
    } else if (selected == -1 && from > 0) {
      // only the one item matched, as it should be
      return code[at + 7 + 2 * count];
    }
    return code[at + 4 + count - 1 - selected];
  }
}

/// Builds an [ExecutionPlan] from the conditionals of a block, which add
/// themselves through [Conditional.compileInto].
@internal
final class ExecutionPlanBuilder {
  /// Gives the [ReadGuard] of a signal read by the block, if the block guards
  /// what it reads.
  final ReadGuard Function(Logic signal)? _guardFor;

  /// The set of driven signals the block always executes with, if there is
  /// one, so that each assignment can keep its entry.
  final EpochSet<Logic>? _drivenSet;

  /// Starts a plan for a block which guards its reads with [guardFor], if
  /// given, and is executed with [drivenSet], if given.
  ExecutionPlanBuilder(
      {ReadGuard Function(Logic signal)? guardFor, EpochSet<Logic>? drivenSet})
      : _guardFor = guardFor,
        _drivenSet = drivenSet;

  final List<int> _code = [];
  final List<DriverValueReader> _reads = [];
  final List<SimulationWire> _writes = [];
  final List<ReadGuard> _guards = [];
  final List<ConditionalAssign> _assigns = [];

  /// For each of [_assigns], whether what it reads is the width of its
  /// receiver.
  final List<bool> _assignsSameWidth = [];
  final List<EpochSetEntry<Logic>?> _drivenEntries = [];
  final List<Conditional> _conditionals = [];

  /// The index of the [ReadGuard] for [signal], or -1 if reads are not
  /// guarded.
  int _guardIndexOf(Logic signal) {
    final guardFor = _guardFor;
    if (guardFor == null) {
      return -1;
    }

    // one for each signal, however often it is read
    final guard = guardFor(signal);
    return _guardIndexes[guard] ??= () {
      _guards.add(guard);
      return _guards.length - 1;
    }();
  }

  final Map<ReadGuard, int> _guardIndexes = HashMap.identity();

  /// Notes a read of [signal] before it is read, if reads are guarded.
  void guard(Logic signal) {
    final index = _guardIndexOf(signal);
    if (index >= 0) {
      _code.addAll([ExecutionPlan._guard, index]);
    }
  }

  /// Assigns the value of [reader] to [receiver], as [assign] would, guarding
  /// [driver] first.
  void assign(ConditionalAssign assign, Logic driver, DriverValueReader reader,
      SimulationWire receiver) {
    _code.addAll([
      ExecutionPlan._assign,
      _assigns.length,
      _guardIndexOf(driver),
      _reads.length,
      _writes.length,
    ]);
    _reads.add(reader);
    _writes.add(receiver);
    _assigns.add(assign);
    _assignsSameWidth.add(receiver.width == reader.input.width);
    _drivenEntries.add(_drivenSet?.entryFor(assign.receiver));
  }

  /// Executes [conditional] as usual.
  void execute(Conditional conditional) {
    _code.addAll([ExecutionPlan._execute, _conditionals.length]);
    _conditionals.add(conditional);
  }

  /// Drives X onto the receivers of [conditional].
  void driveX(Conditional conditional) {
    _code.addAll([ExecutionPlan._driveX, _conditionals.length]);
    _conditionals.add(conditional);
  }

  /// Branches on the value of [reader], returning where the branch is, for
  /// [whereIfZero] and [whereIfInvalid].
  int branch(DriverValueReader reader) {
    final at = _code.length;
    _code.addAll([ExecutionPlan._branch, _reads.length, -1, -1]);
    _reads.add(reader);
    return at;
  }

  /// Jumps, to where is given to [jumpTo] for the returned jump.
  int jump() {
    final at = _code.length;
    _code.addAll([ExecutionPlan._jump, -1]);
    return at;
  }

  /// Selects an item of [caseBlock], with [expression] reading its expression
  /// and [items] reading the value of each of its items, returning where the
  /// selection is, for [whereIfSelected], [whereIfNoneSelected] and
  /// [whereIfUnselectable].
  ///
  /// If [comparesBits], the item selected is the first whose value is the
  /// same as a valid expression, except that an item which [matchesAnyWhereZ]
  /// need not be the same in its bits which are `z`, and nothing is
  /// selectable where an item is otherwise invalid. Then the kernel may select
  /// the item itself, rather than [caseBlock].
  ///
  /// If [looksForAnother], what an item which matches does must end by
  /// jumping back to the selection, which then looks for another item which
  /// matches: if there is one, it goes there, and then to where X should be
  /// driven, and if there is none, to where [whereIfNoOther] says.
  int select(Case caseBlock, DriverValueReader expression,
      List<DriverValueReader> items,
      {required bool comparesBits,
      required List<bool> matchesAnyWhereZ,
      bool looksForAnother = false}) {
    final selecting = looksForAnother ? _selectingCount++ : -1;
    if (looksForAnother) {
      _code.addAll([ExecutionPlan._startSelecting, selecting]);
    }

    final at = _code.length;
    _code
      ..addAll([
        ExecutionPlan._select,
        _conditionals.length,
        _reads.length,
        items.length,
      ])
      ..addAll(List.filled(items.length + 2, -1))
      ..addAll([
        for (final matchesAny in matchesAnyWhereZ)
          if (matchesAny) 1 else 0
      ])
      ..addAll([selecting, -1]);
    _conditionals.add(caseBlock);
    _reads
      ..add(expression)
      ..addAll(items);
    if (comparesBits) {
      _selects.add(at);
    }
    return at;
  }

  /// Where each selection is which compares bits.
  final List<int> _selects = [];

  /// How many selections look for another item which matches.
  int _selectingCount = 0;

  /// Makes [selectAt], which looks for another item after one has matched, go
  /// to [position] if there is no other.
  void whereIfNoOther(int selectAt, int position) =>
      _code[selectAt + 7 + 2 * _code[selectAt + 3]] = position;

  /// Makes [selectAt] go to [position] if the item at [index] is selected.
  void whereIfSelected(int selectAt, int index, int position) =>
      _code[selectAt + 4 + index] = position;

  /// Makes [selectAt] go to [position] if no item is selected.
  void whereIfNoneSelected(int selectAt, int position) =>
      _code[selectAt + 4 + _code[selectAt + 3]] = position;

  /// Makes [selectAt] go to [position] if X should be driven.
  void whereIfUnselectable(int selectAt, int position) =>
      _code[selectAt + 5 + _code[selectAt + 3]] = position;

  /// The position of the next instruction.
  int get position => _code.length;

  /// Makes [branchAt] go to [position] if its condition is 0.
  void whereIfZero(int branchAt, int position) =>
      _code[branchAt + 2] = position;

  /// Makes [branchAt] go to [position] if its condition is neither 0 nor 1.
  void whereIfInvalid(int branchAt, int position) =>
      _code[branchAt + 3] = position;

  /// Makes [jumpAt] go to [position].
  void jumpTo(int jumpAt, int position) => _code[jumpAt + 1] = position;

  /// The plan built.
  ExecutionPlan toPlan() => ExecutionPlan._(this);
}
