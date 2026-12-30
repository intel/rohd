// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// evaluated_directly.dart
// Evaluation of a primitive which does not go through its module once built.
//
// 2026 December 29
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:meta/meta.dart';
import 'package:rohd/rohd.dart';
import 'package:rohd/src/signals/signals.dart'
    show KernelGate, KernelGates, SimulationKernel, SimulationWire;
import 'package:rohd/src/utilities/synchronous_propagator.dart';

/// A primitive [Module] which, once it has been built, is evaluated by a
/// function that holds the wires of its ports.
///
/// Simulating it then does not touch the module or its ports each time an
/// input changes, only the wires and their values.
@internal
mixin EvaluatedDirectly on Module {
  /// What is listening to the inputs, until this is built.
  List<SynchronousSubscription<LogicValueChanged>>? _listeners;

  /// Has [evaluate] called whenever [input] changes.
  @protected
  void evaluateOnChange(
      Logic input, void Function(LogicValueChanged change) evaluate) {
    (_listeners ??= []).add(input.glitch.listen(evaluate));
  }

  /// A function which does the same as those given to [evaluateOnChange] but
  /// refers only to wires and values, or `null` if there is none.
  ///
  /// This is for when one function serves every input. Otherwise, override
  /// [directEvaluators].
  @protected
  void Function(LogicValueChanged change)? directEvaluator() => null;

  /// Functions which do the same as each of the [count] given to
  /// [evaluateOnChange], in that order, but refer only to wires and values, or
  /// `null` if there are none.
  @protected
  List<void Function(LogicValueChanged change)>? directEvaluators(int count) {
    final evaluate = directEvaluator();
    return evaluate == null ? null : List.filled(count, evaluate);
  }

  /// Listeners which do the same as each of the [count] functions given to
  /// [evaluateOnChange], in that order, but are notified directly and refer
  /// only to wires and values, or `null` if there are none.
  ///
  /// These are preferred to [directEvaluators], since notifying them reaches
  /// no function or context of its own.
  @protected
  List<SynchronousSubscription<LogicValueChanged>>? directListeners(
          int count) =>
      null;

  @override
  void bindSimulation() {
    super.bindSimulation();

    final listeners = _listeners;
    _listeners = null;
    if (listeners == null) {
      return;
    }

    final replacements = directListeners(listeners.length);
    if (replacements != null) {
      for (var i = 0; i < listeners.length; i++) {
        listeners[i].replaceWith(replacements[i]);
        SimulationKernel.pend(replacements[i]);
      }
      return;
    }

    final evaluators = directEvaluators(listeners.length);
    if (evaluators != null) {
      for (var i = 0; i < listeners.length; i++) {
        listeners[i].rebind(evaluators[i]);
      }
    }
  }
}

/// A listener to an input of a gate with one input, which drives [_out] with
/// [_op] of [_in].
@internal
final class UnaryGateListener
    extends SynchronousSubscription<LogicValueChanged> {
  final SimulationWire _in;
  final SimulationWire _out;
  final LogicValue Function(LogicValue in_) _op;

  /// Drives [_out] with [_op] of [_in].
  UnaryGateListener(this._in, this._out, this._op) : super.direct();

  @override
  void notify(LogicValueChanged args) => _out.drive(_op(_in.value));
}

/// A listener to an input of a gate with two inputs, which drives [_out] with
/// [_op] of [_in0] and [_in1].
@internal
final class BinaryGateListener
    extends SynchronousSubscription<LogicValueChanged> {
  final SimulationWire _in0;
  final SimulationWire _in1;
  final SimulationWire _out;
  final LogicValue Function(LogicValue in0, LogicValue in1) _op;

  /// Drives [_out] with [_op] of [_in0] and [_in1].
  BinaryGateListener(this._in0, this._in1, this._out, this._op)
      : super.direct();

  @override
  void notify(LogicValueChanged args) =>
      _out.drive(_op(_in0.value, _in1.value));
}

/// The bit-wise operations that [BitwiseBitsListener] performs.
@internal
enum BitwiseOperation {
  /// Bit-wise AND.
  and,

  /// Bit-wise OR.
  or,

  /// Bit-wise XOR.
  xor,
}

/// A listener to an input of a bit-wise gate with two inputs, whose wires
/// all hold their values as bits of the same width, which drives [_out] with
/// [_operation] of [_in0] and [_in1] computed on those bits.
///
/// The results are those of the operations of [LogicValue], so that no object
/// is made for any value.
@internal
final class BitwiseBitsListener
    extends SynchronousSubscription<LogicValueChanged> implements KernelGate {
  final SimulationWire _in0;
  final SimulationWire _in1;
  final SimulationWire _out;
  final BitwiseOperation _operation;

  /// The bits within the width of the wires.
  final int _mask;

  /// Drives [_out] with [_operation] of [_in0] and [_in1].
  BitwiseBitsListener(this._in0, this._in1, this._out, this._operation)
      : _mask = LogicValue.smallMask(_out.width),
        super.direct();

  @override
  void describeTo(KernelGates gates) {
    switch (_operation) {
      case BitwiseOperation.and:
        gates.and(_in0, _in1, _out);
      case BitwiseOperation.or:
        gates.or(_in0, _in1, _out);
      case BitwiseOperation.xor:
        gates.xor(_in0, _in1, _out);
    }
  }

  @override
  void notify(LogicValueChanged args) {
    final a = _in0.bits;
    final aInvalid = _in0.invalidBits;
    final b = _in1.bits;
    final bInvalid = _in1.invalidBits;
    final eitherInvalid = aInvalid | bInvalid;
    switch (_operation) {
      case BitwiseOperation.and:
        // a known 0 on either side makes a 0, even with x or z on the other
        final eitherZero = (~a & ~aInvalid) | (~b & ~bInvalid);
        _out.driveBits(~eitherInvalid & ~eitherZero & _mask,
            eitherInvalid & ~eitherZero & _mask);
      case BitwiseOperation.or:
        // a known 1 on either side makes a 1, even with x or z on the other
        final eitherOne = (a & ~aInvalid) | (b & ~bInvalid);
        _out.driveBits(eitherOne & _mask, eitherInvalid & ~eitherOne & _mask);
      case BitwiseOperation.xor:
        _out.driveBits((a ^ b) & ~eitherInvalid & _mask, eitherInvalid & _mask);
    }
  }
}

/// A listener to the input of an inverter, whose wires both hold their values
/// as bits of the same width, which drives [_out] with the inverse of [_in]
/// computed on those bits, as [LogicValue.~] would.
@internal
final class InvertBitsListener
    extends SynchronousSubscription<LogicValueChanged> implements KernelGate {
  final SimulationWire _in;
  final SimulationWire _out;

  /// The bits within the width of the wires.
  final int _mask;

  /// Drives [_out] with the inverse of [_in].
  InvertBitsListener(this._in, this._out)
      : _mask = LogicValue.smallMask(_out.width),
        super.direct();

  @override
  void describeTo(KernelGates gates) => gates.invert(_in, _out);

  @override
  void notify(LogicValueChanged args) {
    final invalid = _in.invalidBits;
    // x and z both invert to x
    _out.driveBits(~_in.bits & ~invalid & _mask, invalid);
  }
}

/// A listener to an input of an equality comparison, whose inputs hold their
/// values as bits of the same width and whose output holds its value as bits,
/// which drives [_out] with whether [_in0] and [_in1] are [_equal], computed
/// on those bits when both are valid, and as [_op] would otherwise.
@internal
final class EqualityBitsListener
    extends SynchronousSubscription<LogicValueChanged> implements KernelGate {
  final SimulationWire _in0;
  final SimulationWire _in1;
  final SimulationWire _out;
  final bool _equal;
  final LogicValue Function(LogicValue in0, LogicValue in1) _op;

  /// Drives [_out] with whether [_in0] and [_in1] are [_equal].
  EqualityBitsListener(this._in0, this._in1, this._out, this._op,
      {required bool equal})
      : _equal = equal,
        super.direct();

  @override
  void describeTo(KernelGates gates) =>
      gates.equality(_in0, _in1, _out, equal: _equal);

  @override
  void notify(LogicValueChanged args) {
    if ((_in0.invalidBits | _in1.invalidBits) == 0) {
      _out.driveBits((_in0.bits == _in1.bits) == _equal ? 1 : 0, 0);
    } else {
      // some bits which are known may still decide it
      _out.drive(_op(_in0.value, _in1.value));
    }
  }
}
