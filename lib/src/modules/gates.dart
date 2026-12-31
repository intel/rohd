// Copyright (C) 2021-2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// gates.dart
// Definition for basic gates
//
// 2021 May 7
// Author: Max Korbel <max.korbel@intel.com>

import 'package:meta/meta.dart';
import 'package:rohd/rohd.dart';
import 'package:rohd/src/modules/evaluated_directly.dart';
import 'package:rohd/src/modules/operation_utils.dart';
import 'package:rohd/src/signals/logic_structure_signature.dart';
import 'package:rohd/src/signals/signals.dart'
    show KernelGate, KernelGates, SimulationWire;
import 'package:rohd/src/utilities/synchronous_propagator.dart';
import 'package:rohd/src/utilities/web.dart';

// The operations of gates are functions declared once, rather than closures,
// so that every gate of a kind shares one object for its operation instead of
// each having its own, which simulating would reach on every evaluation.

LogicValue _invert(LogicValue a) => ~a;
LogicValue _andReduce(LogicValue a) => a.and();
LogicValue _orReduce(LogicValue a) => a.or();
LogicValue _xorReduce(LogicValue a) => a.xor();
LogicValue _and(LogicValue a, LogicValue b) => a & b;
LogicValue _or(LogicValue a, LogicValue b) => a | b;
LogicValue _xor(LogicValue a, LogicValue b) => a ^ b;
LogicValue _power(LogicValue a, LogicValue b) => a.pow(b);
LogicValue _subtract(LogicValue a, LogicValue b) => a - b;
LogicValue _multiply(LogicValue a, LogicValue b) => a * b;
LogicValue _divide(LogicValue a, LogicValue b) => a / b;
LogicValue _modulo(LogicValue a, LogicValue b) => a % b;
LogicValue _equals(LogicValue a, LogicValue b) => a.eq(b);
LogicValue _notEquals(LogicValue a, LogicValue b) => a.neq(b);
LogicValue _lessThan(LogicValue a, LogicValue b) => a < b;
LogicValue _greaterThan(LogicValue a, LogicValue b) => a > b;
LogicValue _lessThanOrEqual(LogicValue a, LogicValue b) => a <= b;
LogicValue _greaterThanOrEqual(LogicValue a, LogicValue b) => a >= b;
LogicValue _shiftRight(LogicValue a, LogicValue b) => a >>> b;
LogicValue _shiftRightArithmetic(LogicValue a, LogicValue b) => a >> b;
LogicValue _shiftLeft(LogicValue a, LogicValue b) => a << b;

/// A gate [Module] that performs bit-wise inversion.
class NotGate extends Module with InlineSystemVerilog, EvaluatedDirectly {
  /// Name for the input of this inverter.
  late final String _inName;

  /// Name for the output of this inverter.
  late final String _outName;

  /// The input to this [NotGate].
  late final Logic _in = input(_inName);

  /// The output of this [NotGate].
  late final Logic out = output(_outName);

  /// Constructs a [NotGate] with [in_] as its input.
  ///
  /// You can optionally set [name] to name this [Module].
  NotGate(Logic in_, {super.name = 'not'}) {
    _inName = Naming.unpreferredName(in_.name);
    _outName = Naming.unpreferredName('${in_.name}_b');
    addInput(_inName, in_, width: in_.width);
    addOutput(
      _outName,
      width: in_.width,
    ).makeUnassignable(reason: 'Output of a gate $this cannot be assigned.');
    _setup();
  }

  /// Performs setup steps for custom functional behavior.
  void _setup() {
    _execute(); // for initial values
    evaluateOnChange(_in, (args) {
      _execute();
    });
  }

  /// Executes the functional behavior of this gate.
  void _execute() {
    out.put(~_in.value);
  }

  @override
  List<SynchronousSubscription<LogicValueChanged>>? directListeners(int count) {
    final in_ = _in.simulationWire;
    final out = this.out.simulationWire;
    if (in_ == null || out == null) {
      return null;
    }
    final onBits = in_.holdsBits && out.holdsBits && in_.width == out.width;
    return [
      for (var i = 0; i < count; i++)
        if (onBits)
          InvertBitsListener(in_, out)
        else
          UnaryGateListener(in_, out, _invert)
    ];
  }

  @override
  String inlineVerilog(Map<String, String> inputs) {
    assert(inputs.length == 1, 'Gate has exactly one input.');

    final in_ = inputs[_inName]!;
    return '~$in_';
  }
}

/// A generic unary gate [Module].
///
/// It always takes one input, and the output width is always 1.
class _OneInputUnaryGate extends Module
    with InlineSystemVerilog, EvaluatedDirectly {
  /// Name for the input port of this module.
  late final String _inName;

  /// Name for the output port of this module.
  late final String _outName;

  /// The input to this gate.
  late final Logic _in = input(_inName);

  /// The output of this gate (width is always 1).
  late final Logic out = output(_outName);

  final LogicValue Function(LogicValue a) _op;
  final String _opStr;

  /// Constructs a unary gate for an arbitrary custom functional implementation.
  ///
  /// The function [_op] is executed as the custom functional behavior.  When
  /// this [Module] is in-lined as SystemVerilog, it will use [_opStr] as the
  /// prefix to the input signal name (e.g. if [_opStr] was "&", generated
  /// SystemVerilog may look like "&a").
  _OneInputUnaryGate(this._op, this._opStr, Logic in_, {String name = 'ugate'})
      : super(name: name) {
    _inName = Naming.unpreferredName(in_.name);
    _outName = Naming.unpreferredName('${name}_${in_.name}');
    addInput(_inName, in_, width: in_.width);
    addOutput(_outName)
        .makeUnassignable(reason: 'Output of a gate $this cannot be assigned.');
    _setup();
  }

  /// Performs setup steps for custom functional behavior.
  void _setup() {
    _execute(); // for initial values
    evaluateOnChange(_in, (args) {
      _execute();
    });
  }

  /// Executes the functional behavior of this gate.
  void _execute() {
    out.put(_op(_in.value));
  }

  @override
  List<SynchronousSubscription<LogicValueChanged>>? directListeners(int count) {
    final in_ = _in.simulationWire;
    final out = this.out.simulationWire;
    if (in_ == null || out == null) {
      return null;
    }
    return [for (var i = 0; i < count; i++) UnaryGateListener(in_, out, _op)];
  }

  @override
  String inlineVerilog(Map<String, String> inputs) {
    if (inputs.length != 1) {
      throw Exception('Gate has exactly one input.');
    }
    final in_ = inputs[_inName]!;
    return '$_opStr$in_';
  }
}

/// A generic two-input bitwise gate [Module].
///
/// It always takes two inputs and has one output.  All ports have the
/// same width.
abstract class _TwoInputBitwiseGate extends Module
    with InlineSystemVerilog, EvaluatedDirectly {
  /// Name for a first input port of this module.
  late final String _in0Name;

  /// Name for a second input port of this module.
  late final String _in1Name;

  /// Name for the output port of this module.
  late final String _outName;

  /// An input to this gate.
  late final Logic _in0 = input(_in0Name);

  /// An input to this gate.
  late final Logic _in1 = input(_in1Name);

  /// The output of this gate.
  // Coverage cannot reliably attribute the split ternary after formatting;
  // tests cover both normal output and the SystemVerilog width-expansion path.
  // coverage:ignore-start
  late final Logic out = _outputSvWidthExpansion != 0
      // this is sub-optimal, but it's tricky to make special SV for it
      ? BusSubset(output(_outName), 0, width - _outputSvWidthExpansion).subset
      : output(_outName);
  // coverage:ignore-end

  /// The functional operation to perform for this gate.
  final LogicValue Function(LogicValue in0, LogicValue in1) _op;

  /// The `String` representing the operation to perform in generated code.
  final String _opStr;

  /// The width of the inputs and outputs for this operation.
  final int width;

  /// If non-zero, then the output generated SystemVerilog may have a larger
  /// width than the inputs, which should be considered in generated verilog.
  final int _outputSvWidthExpansion;

  /// If true, it will wrap the expression in `{}` to try to force the
  /// expression to behave as a self-determined width.
  final bool _makeSelfDetermined;

  /// Constructs a two-input bitwise gate for an arbitrary custom functional
  /// implementation.
  ///
  /// The function [_op] is executed as the custom functional behavior.  When
  /// this [Module] is in-lined as SystemVerilog, it will use [_opStr] as a
  /// String between the two input signal names (e.g. if [_opStr] was "&",
  /// generated SystemVerilog may look like "a & b").
  _TwoInputBitwiseGate(
    this._op,
    this._opStr,
    Logic in0,
    dynamic in1, {
    String name = 'gate2',
    int outputSvWidthExpansion = 0,
    bool makeSelfDetermined = false,
  })  : width = in0.width,
        assert(!outputSvWidthExpansion.isNegative, 'Should not be negative.'),
        _outputSvWidthExpansion = outputSvWidthExpansion,
        _makeSelfDetermined = makeSelfDetermined,
        super(name: name) {
    if (in1 is Logic && in0.width != in1.width) {
      throw PortWidthMismatchException.equalWidth(in0, in1);
    }

    final in1Logic = in1 is Logic ? in1 : Const(in1, width: width);

    _in0Name = Naming.unpreferredName('in0_${in0.name}');
    _in1Name = Naming.unpreferredName('in1_${in1Logic.name}');
    _outName = Naming.unpreferredName('${in0.name}_${name}_${in1Logic.name}');

    addInput(_in0Name, in0, width: width);
    addInput(_in1Name, in1Logic, width: width);
    addOutput(
      _outName,
      width: width + _outputSvWidthExpansion,
    ).makeUnassignable(reason: 'Output of a gate $this cannot be assigned.');

    _setup();
  }

  /// Performs setup steps for custom functional behavior.
  void _setup() {
    _execute(); // for initial values
    evaluateOnChange(_in0, (args) {
      _execute();
    });
    evaluateOnChange(_in1, (args) {
      _execute();
    });
  }

  /// Executes the functional behavior of this gate.
  void _execute() {
    out.put(_op(_in0.value, _in1.value));
  }

  @override
  List<SynchronousSubscription<LogicValueChanged>>? directListeners(int count) {
    final in0 = _in0.simulationWire;
    final in1 = _in1.simulationWire;
    final out = this.out.simulationWire;
    if (in0 == null || in1 == null || out == null) {
      return null;
    }

    final operation = identical(_op, _and)
        ? BitwiseOperation.and
        : identical(_op, _or)
            ? BitwiseOperation.or
            : identical(_op, _xor)
                ? BitwiseOperation.xor
                : null;
    final onBits = operation != null &&
        in0.holdsBits &&
        in1.holdsBits &&
        out.holdsBits &&
        in0.width == out.width &&
        in1.width == out.width;
    return [
      for (var i = 0; i < count; i++)
        if (onBits)
          BitwiseBitsListener(in0, in1, out, operation)
        else
          BinaryGateListener(in0, in1, out, _op)
    ];
  }

  @override
  String inlineVerilog(Map<String, String> inputs) {
    assert(inputs.length == 2, 'Gate has exactly two inputs.');

    final in0 = inputs[_in0Name]!;
    final in1 = inputs[_in1Name]!;
    var sv = '$in0 $_opStr $in1';
    if (_makeSelfDetermined) {
      sv = '{$sv}';
    }
    return sv;
  }
}

/// A generic two-input comparison gate [Module].
///
/// It always takes two inputs of the same width and has one 1-bit output.
abstract class _TwoInputComparisonGate extends Module
    with InlineSystemVerilog, EvaluatedDirectly {
  /// Name for a first input port of this module.
  late final String _in0Name;

  /// Name for a second input port of this module.
  late final String _in1Name;

  /// Name for the output port of this module.
  late final String _outName;

  /// An input to this gate.
  late final Logic _in0 = input(_in0Name);

  /// An input to this gate.
  late final Logic _in1 = input(_in1Name);

  /// The output of this gate.
  late final Logic out = output(_outName);

  /// The functional operation to perform for this gate.
  final LogicValue Function(LogicValue in0, LogicValue in1) _op;

  /// The `String` representing the operation to perform in generated code.
  final String _opStr;

  /// Constructs a two-input comparison gate for an arbitrary custom functional
  /// implementation.
  ///
  /// The function [_op] is executed as the custom functional behavior.  When
  /// this [Module] is in-lined as SystemVerilog, it will use [_opStr] as a
  /// String between the two input signal names (e.g. if [_opStr] was ">",
  /// generated SystemVerilog may look like "a > b").
  _TwoInputComparisonGate(
    this._op,
    this._opStr,
    Logic in0,
    dynamic in1, {
    String name = 'cmp2',
  }) : super(name: name) {
    if (in1 is Logic && in0.width != in1.width) {
      throw PortWidthMismatchException.equalWidth(in0, in1);
    }

    final in1Logic = in1 is Logic ? in1 : Const(in1, width: in0.width);

    _in0Name = Naming.unpreferredName('in0_${in0.name}');
    _in1Name = Naming.unpreferredName('in1_${in1Logic.name}');
    _outName = Naming.unpreferredName('${in0.name}_${name}_${in1Logic.name}');

    addInput(_in0Name, in0, width: in0.width);
    addInput(_in1Name, in1Logic, width: in1Logic.width);
    addOutput(_outName)
        .makeUnassignable(reason: 'Output of a gate $this cannot be assigned.');

    _setup();
  }

  /// Performs setup steps for custom functional behavior.
  void _setup() {
    _execute(); // for initial values
    evaluateOnChange(_in0, (args) {
      _execute();
    });
    evaluateOnChange(_in1, (args) {
      _execute();
    });
  }

  /// Executes the functional behavior of this gate.
  void _execute() {
    out.put(_op(_in0.value, _in1.value));
  }

  @override
  List<SynchronousSubscription<LogicValueChanged>>? directListeners(int count) {
    final in0 = _in0.simulationWire;
    final in1 = _in1.simulationWire;
    final out = this.out.simulationWire;
    if (in0 == null || in1 == null || out == null) {
      return null;
    }

    final isEquals = identical(_op, _equals);
    final onBits = (isEquals || identical(_op, _notEquals)) &&
        in0.holdsBits &&
        in1.holdsBits &&
        out.holdsBits &&
        in0.width == in1.width;
    return [
      for (var i = 0; i < count; i++)
        if (onBits)
          EqualityBitsListener(in0, in1, out, _op, equal: isEquals)
        else
          BinaryGateListener(in0, in1, out, _op)
    ];
  }

  @override
  String inlineVerilog(Map<String, String> inputs) {
    assert(inputs.length == 2, 'Gate has exactly two inputs.');

    final in0 = inputs[_in0Name]!;
    final in1 = inputs[_in1Name]!;
    return '$in0 $_opStr $in1';
  }
}

/// A generic two-input shift gate [Module].
///
/// It always takes two inputs and has one output of equal width to the primary
/// of the input.
abstract class _ShiftGate extends Module
    with InlineSystemVerilog, EvaluatedDirectly {
  /// Name for the main input port of this module.
  late final String _inName;

  /// Name for the shift amount input port of this module.
  late String _shiftAmountName;

  /// Name for the output port of this module.
  late final String _outName;

  @override
  String get resultSignalName => _outName;

  /// The primary input to this gate.
  late final Logic _in;

  /// The shift amount for this gate.
  late final Logic _shiftAmount;

  /// The output of this gate.
  late final Logic out;

  /// The functional operation to perform for this gate.
  final LogicValue Function(LogicValue in_, LogicValue shiftAmount) _op;

  /// The `String` representing the operation to perform in generated code.
  final String _opStr;

  /// Whether or not this gate operates on a signed number.
  final bool signed;

  /// The width of the output for this operation.
  final int width;

  /// If true, then the output generated SystemVerilog may have a larger width
  /// than the inputs, which should be considered in generated verilog.
  final bool _outputSvWidthExpansion;

  @override
  List<String> get expressionlessInputs => [
        if (_outputSvWidthExpansion) _shiftAmountName,
      ];

  /// Indicates whether this operates on nets, supporting bidirectionality.
  final bool _isNet;

  /// If the shift amount is a constant, this will be set to that constant.
  late final LogicValue? _shiftAmountConstant;

  /// The amount of a constant shift as a non-negative integer, or `null` if
  /// [shiftAmount] is negative or has unknown bits.
  static BigInt? _constantAmount(dynamic shiftAmount) => switch (shiftAmount) {
        int() when shiftAmount >= 0 => BigInt.from(shiftAmount),
        BigInt() when !shiftAmount.isNegative => shiftAmount,
        LogicValue() when shiftAmount.isValid => shiftAmount.toBigInt(),
        _ => null,
      };

  /// Constructs a two-input shift gate for an arbitrary custom functional
  /// implementation.
  ///
  /// The function [_op] is executed as the custom functional behavior.  When
  /// this [Module] is in-lined as SystemVerilog, it will use [_opStr] as a
  /// String between the two input signal names (e.g. if [_opStr] was ">>",
  /// generated SystemVerilog may look like "a >> b").
  _ShiftGate(
    this._op,
    this._opStr,
    Logic in_,
    dynamic shiftAmount, {
    String name = 'gate2',
    this.signed = false,
    bool outputSvWidthExpansion = false,
  })  : width = in_.width,
        _outputSvWidthExpansion = outputSvWidthExpansion,
        _isNet = in_.isNet &&
            // if it's a Logic, then we can't treat this like a net
            shiftAmount is! Logic,
        super(name: name) {
    final Logic shiftAmountLogic;
    if (shiftAmount is Const) {
      shiftAmountLogic = shiftAmount;
      _shiftAmountConstant = shiftAmount.value;
    } else if (shiftAmount is Logic) {
      shiftAmountLogic = shiftAmount;
      _shiftAmountConstant = null;
    } else {
      if (_outputSvWidthExpansion) {
        // The amount is built at the width of the value shifted. An amount
        // of that width or more clears the result, and the width itself
        // always fits, so a larger amount is limited to it rather than
        // reduced to its low bits.
        final amount = _constantAmount(shiftAmount);
        _shiftAmountConstant = amount != null && amount > BigInt.from(width)
            ? LogicValue.ofInt(width, width)
            : LogicValue.of(shiftAmount, width: width);
        shiftAmountLogic = Const(_shiftAmountConstant);
      } else {
        _shiftAmountConstant = LogicValue.ofInferWidth(shiftAmount);
        if (_shiftAmountConstant!.isZero) {
          shiftAmountLogic = Const(_shiftAmountConstant, width: 1);
        } else {
          shiftAmountLogic = Const(_shiftAmountConstant);
        }
      }
    }

    _inName = Naming.unpreferredName('in_${in_.name}');

    _shiftAmountName = Naming.unpreferredName(
      'shiftAmount_${shiftAmountLogic.name}',
    );

    _outName = Naming.unpreferredName(
      '${in_.name}_${name}_${shiftAmountLogic.name}',
    );

    final inputCreator = _isNet ? addInOut : addInput;

    _in = inputCreator(_inName, in_, width: in_.width);
    _shiftAmount = inputCreator(
      _shiftAmountName,
      shiftAmountLogic,
      width: shiftAmountLogic.width,
    );

    if (_isNet) {
      out = LogicNet(name: _outName, width: width, naming: Naming.unnamed);
      final internalOut = addInOut(_outName, out, width: width);

      _netSetup(internalOut);
    } else {
      out = addOutput(
        _outName,
        width: width,
      )..makeUnassignable(reason: 'Output of a gate $this cannot be assigned.');

      _setup();
    }
  }

  /// A setup function for net functionality.
  void _netSetup(LogicNet internalOut);

  /// Performs setup steps for custom functional behavior.
  void _setup() {
    _execute(); // for initial values
    evaluateOnChange(_in, (args) {
      _execute();
    });
    evaluateOnChange(_shiftAmount, (args) {
      _execute();
    });
  }

  /// Executes the functional behavior of this gate.
  void _execute() {
    out.put(_op(_in.value, _shiftAmount.value));
  }

  @override
  List<SynchronousSubscription<LogicValueChanged>>? directListeners(int count) {
    final in_ = _in.simulationWire;
    final shiftAmount = _shiftAmount.simulationWire;
    final out = this.out.simulationWire;
    if (in_ == null || shiftAmount == null || out == null) {
      return null;
    }
    return [
      for (var i = 0; i < count; i++)
        BinaryGateListener(in_, shiftAmount, out, _op)
    ];
  }

  @override
  String inlineVerilog(Map<String, String> inputs) {
    assert(inputs.length == 2, 'Gate has exactly two inputs.');

    final in_ = inputs[_inName]!;
    final shiftAmount = inputs[_shiftAmountName]!;

    String signWrap(String original) =>
        signed ? '\$signed($original)' : original;

    final aStr = signWrap(in_);

    final shiftStr = '$aStr $_opStr $shiftAmount';

    // In case of signed, wrap in {} to make it self-determined.
    return signed ? '{$shiftStr}' : shiftStr;
  }
}

/// A two-input AND gate.
class And2Gate extends _TwoInputBitwiseGate {
  /// Calculates the AND of [in0] and [in1].
  And2Gate(Logic in0, Logic in1, {super.name = 'and'})
      : super(_and, '&', in0, in1);
}

/// A two-input OR gate.
class Or2Gate extends _TwoInputBitwiseGate {
  /// Calculates the OR of [in0] and [in1].
  Or2Gate(Logic in0, Logic in1, {super.name = 'or'})
      : super(_or, '|', in0, in1);
}

/// A two-input XOR gate.
class Xor2Gate extends _TwoInputBitwiseGate {
  /// Calculates the XOR of [in0] and [in1].
  Xor2Gate(Logic in0, Logic in1, {super.name = 'xor'})
      : super(_xor, '^', in0, in1);
}

/// A two-input power module.
class Power extends _TwoInputBitwiseGate {
  /// Calculates [in0] raise to power of [in1].
  ///
  /// [in1] can be either a [Logic] or a constant be processable by
  /// [LogicValue.of].
  Power(Logic in0, dynamic in1, {super.name = 'power'})
      : super(_power, '**', in0, in1, makeSelfDetermined: true);
}

/// A two-input addition module.
class Add extends Module with SystemVerilog, EvaluatedDirectly {
  /// Name for a first input port of this module.
  late final String _in0Name;

  /// Name for a second input port of this module.
  late final String _in1Name;

  /// Name for the output port of this module.
  late final String _sumName;

  /// Name for the carry bit.
  late final String _carryName;

  /// An input to this gate.
  late final Logic _in0 = input(_in0Name);

  /// An input to this gate.
  late final Logic _in1 = input(_in1Name);

  /// The calculated sum output of this addition.
  late final Logic sum = output(_sumName);

  /// The calculated carry bit output of this addition.
  late final Logic carry = output(_carryName);

  /// The functional operation to perform for this gate.
  LogicValue _addOp(LogicValue in0, LogicValue in1) => in0 + in1;

  /// The `String` representing the operation to perform in generated code.
  final String _addOpStr = '+';

  /// The width of the inputs and [sum] for this operation.
  final int width;

  /// Calculates the sum of [in0] and [in1].
  ///
  /// [in1] can be either a [Logic] or a constant be processable by
  /// [LogicValue.of].
  Add(Logic in0, dynamic in1, {super.name = 'add'}) : width = in0.width {
    if (in1 is Logic && in0.width != in1.width) {
      throw PortWidthMismatchException.equalWidth(in0, in1);
    }

    final in1Logic = in1 is Logic ? in1 : Const(in1, width: width);

    _in0Name = Naming.unpreferredName('in0_${in0.name}');
    _in1Name = Naming.unpreferredName('in1_${in1Logic.name}');
    _sumName = Naming.unpreferredName('${in0.name}_${name}_${in1Logic.name}');
    _carryName = Naming.unpreferredName('${_sumName}_carry');

    addInput(_in0Name, in0, width: width);
    addInput(_in1Name, in1Logic, width: width);
    addOutput(_sumName, width: width);
    addOutput(_carryName);

    _setup();
  }

  /// Performs setup steps for custom functional behavior.
  void _setup() {
    _execute(); // for initial values
    evaluateOnChange(_in0, (args) {
      _execute();
    });
    evaluateOnChange(_in1, (args) {
      _execute();
    });
  }

  /// Executes the functional behavior of this gate.
  void _execute() {
    final fullSum = _addOp(
      _in0.value.zeroExtend(width + 1),
      _in1.value.zeroExtend(width + 1),
    );

    sum.put(fullSum.getRange(0, width));
    carry.put(fullSum[width]);
  }

  @override
  List<SynchronousSubscription<LogicValueChanged>>? directListeners(int count) {
    final in0 = _in0.simulationWire;
    final in1 = _in1.simulationWire;
    final sum = this.sum.simulationWire;
    final carry = this.carry.simulationWire;
    if (in0 == null || in1 == null || sum == null || carry == null) {
      return null;
    }
    return [
      for (var i = 0; i < count; i++) _AddListener(in0, in1, sum, carry, width)
    ];
  }

  @override
  String instantiationVerilog(
    String instanceType,
    String instanceName,
    Map<String, String> ports,
  ) {
    assert(inputs.length == 2, 'Gate has exactly two inputs');
    assert(outputs.length == 2, 'Gate has exactly two outputs');

    final carry = ports[_carryName]!;
    if (width == 0) {
      return "assign $carry = 1'b0;";
    }

    final in0 = ports[_in0Name]!;
    final in1 = ports[_in1Name]!;
    final sum = ports[_sumName]!;

    return "assign {$carry, $sum} = {1'b0, $in0} $_addOpStr {1'b0, $in1};";
  }
}

/// A listener to an input of an [Add], which drives its sum and carry,
/// computed on the bits of the values when all of its wires hold them.
final class _AddListener extends SynchronousSubscription<LogicValueChanged>
    implements KernelGate {
  final SimulationWire _in0;
  final SimulationWire _in1;
  final SimulationWire _sum;
  final SimulationWire _carry;
  final int _width;

  /// Whether the sum and carry can be computed on bits, which needs room in
  /// an `int` for the carry.
  final bool _onBits;

  /// The bits within [_width].
  final int _mask;

  _AddListener(this._in0, this._in1, this._sum, this._carry, this._width)
      : _onBits = _in0.holdsBits &&
            _in1.holdsBits &&
            _sum.holdsBits &&
            _carry.holdsBits &&
            _width < INT_BITS,
        _mask = _width < INT_BITS ? LogicValue.smallMask(_width) : 0,
        super.direct();

  @override
  void describeTo(KernelGates gates) {
    if (_onBits) {
      gates.add(_in0, _in1, _sum, _carry, _width);
    }
  }

  @override
  void notify(LogicValueChanged args) {
    if (!_onBits) {
      final fullSum =
          _in0.value.zeroExtend(_width + 1) + _in1.value.zeroExtend(_width + 1);
      _sum.drive(fullSum.getRange(0, _width));
      _carry.drive(fullSum[_width]);
    } else if ((_in0.invalidBits | _in1.invalidBits) != 0) {
      // any unknown bit makes the whole sum unknown
      _sum.driveBits(0, _mask);
      _carry.driveBits(0, 1);
    } else {
      final fullSum = _in0.bits + _in1.bits;
      _sum.driveBits(fullSum & _mask, 0);
      _carry.driveBits((fullSum >>> _width) & 1, 0);
    }
  }
}

/// A two-input subtraction module.
class Subtract extends _TwoInputBitwiseGate {
  /// Calculates the difference between [in0] and [in1].
  ///
  /// [in1] can be either a [Logic] or a constant be processable by
  /// [LogicValue.of].
  Subtract(Logic in0, dynamic in1, {super.name = 'subtract'})
      : super(_subtract, '-', in0, in1);
}

/// A two-input multiplication module.
class Multiply extends _TwoInputBitwiseGate {
  /// Calculates the product of [in0] and [in1].
  ///
  /// [in1] can be either a [Logic] or a constant be processable by
  /// [LogicValue.of].
  Multiply(Logic in0, dynamic in1, {super.name = 'multiply'})
      : super(_multiply, '*', in0, in1, makeSelfDetermined: true);
}

/// A two-input division module.
class Divide extends _TwoInputBitwiseGate {
  /// Calculates [in0] divided by [in1].
  ///
  /// [in1] can be either a [Logic] or a constant be processable by
  /// [LogicValue.of].
  Divide(Logic in0, dynamic in1, {super.name = 'divide'})
      : super(_divide, '/', in0, in1);
}

/// A two-input modulo module.
class Modulo extends _TwoInputBitwiseGate {
  /// Calculates the module of [in0] % [in1].
  ///
  /// [in1] can be either a [Logic] or a constant be processable by
  /// [LogicValue.of].
  Modulo(Logic in0, dynamic in1, {super.name = 'modulo'})
      : super(_modulo, '%', in0, in1);
}

/// A two-input equality comparison module.
class Equals extends _TwoInputComparisonGate {
  /// Calculates whether [in0] and [in1] are equal.
  ///
  /// [in1] can be either a [Logic] or a constant be processable by
  /// [LogicValue.of].
  Equals(Logic in0, dynamic in1, {super.name = 'equals'})
      : super(_equals, '==', in0, in1);
}

/// A two-input inequality comparison module.
class NotEquals extends _TwoInputComparisonGate {
  /// Calculates whether [in0] and [in1] are not-equal.
  ///
  /// [in1] can be either a [Logic] or a constant be processable by
  /// [LogicValue.of].
  NotEquals(Logic in0, dynamic in1, {super.name = 'notEquals'})
      : super(_notEquals, '!=', in0, in1);
}

/// A two-input comparison module for less-than.
class LessThan extends _TwoInputComparisonGate {
  /// Calculates whether [in0] is less than [in1].
  ///
  /// [in1] can be either a [Logic] or a constant be processable by
  /// [LogicValue.of].
  LessThan(Logic in0, dynamic in1, {super.name = 'lessthan'})
      : super(_lessThan, '<', in0, in1);
}

/// A two-input comparison module for greater-than.
class GreaterThan extends _TwoInputComparisonGate {
  /// Calculates whether [in0] is greater than [in1].
  ///
  /// [in1] can be either a [Logic] or a constant be processable by
  /// [LogicValue.of].
  GreaterThan(Logic in0, dynamic in1, {super.name = 'greaterThan'})
      : super(_greaterThan, '>', in0, in1);
}

/// A two-input comparison module for less-than-or-equal-to.
class LessThanOrEqual extends _TwoInputComparisonGate {
  /// Calculates whether [in0] is less than or equal to [in1].
  ///
  /// [in1] can be either a [Logic] or a constant be processable by
  /// [LogicValue.of].
  LessThanOrEqual(Logic in0, dynamic in1, {super.name = 'lessThanOrEqual'})
      : super(_lessThanOrEqual, '<=', in0, in1);
}

/// A two-input comparison module for greater-than-or-equal-to.
class GreaterThanOrEqual extends _TwoInputComparisonGate {
  /// Calculates whether [in0] is greater than or equal to [in1].
  ///
  /// [in1] can be either a [Logic] or a constant be processable by
  /// [LogicValue.of].
  GreaterThanOrEqual(
    Logic in0,
    dynamic in1, {
    super.name = 'greaterThanOrEqual',
  }) : super(_greaterThanOrEqual, '>=', in0, in1);
}

/// A unary AND gate.
class AndUnary extends _OneInputUnaryGate {
  /// Calculates whether all bits of [in_] are high.
  AndUnary(Logic in_, {super.name = 'uand'}) : super(_andReduce, '&', in_);
}

/// A unary OR gate.
class OrUnary extends _OneInputUnaryGate {
  /// Calculates whether any bits of [in_] are high.
  OrUnary(Logic in_, {super.name = 'uor'}) : super(_orReduce, '|', in_);
}

/// A unary XOR gate.
class XorUnary extends _OneInputUnaryGate {
  /// Calculates the parity of the bits of [in_].
  XorUnary(Logic in_, {super.name = 'uxor'}) : super(_xorReduce, '^', in_);
}

/// A logical right-shift module.
///
/// Note that many simulators do not support the SystemVerilog generated by this
/// module when it operates on [LogicNet]s. The default shift operators on
/// [Logic] will instead use concatenation to accomplish equivalent behavior.
class RShift extends _ShiftGate {
  /// Calculates the value of [in_] shifted right (logically) by [shiftAmount].
  ///
  /// [shiftAmount] can be either a [Logic] or a constant be processable by
  /// [LogicValue.of].
  RShift(Logic in_, dynamic shiftAmount, {super.name = 'rshift'})
      : // Note: >>> vs >> is backwards for SystemVerilog and Dart
        super(_shiftRight, '>>', in_, shiftAmount);

  @override
  void _netSetup(LogicNet internalOut) {
    assert(_shiftAmountConstant != null, 'Shift amount must be constant.');
    internalOut <= (_in >>> _shiftAmountConstant);
  }
}

/// An arithmetic right-shift module.
///
/// Note that many simulators do not support the SystemVerilog generated by this
/// module when it operates on [LogicNet]s. The default shift operators on
/// [Logic] will instead use concatenation to accomplish equivalent behavior.
class ARShift extends _ShiftGate {
  /// Calculates the value of [in_] shifted right (arithmetically) by
  /// [shiftAmount].
  ///
  /// [shiftAmount] can be either a [Logic] or a constant be processable by
  /// [LogicValue.of].
  ARShift(Logic in_, dynamic shiftAmount, {super.name = 'arshift'})
      : // Note: >>> vs >> is backwards for SystemVerilog and Dart
        super(_shiftRightArithmetic, '>>>', in_, shiftAmount, signed: true);

  @override
  void _netSetup(LogicNet internalOut) {
    assert(_shiftAmountConstant != null, 'Shift amount must be constant.');
    internalOut <= (_in >> _shiftAmountConstant);
  }
}

/// A logical left-shift module.
///
/// Note that many simulators do not support the SystemVerilog generated by this
/// module when it operates on [LogicNet]s. The default shift operators on
/// [Logic] will instead use concatenation to accomplish equivalent behavior.
class LShift extends _ShiftGate {
  /// Calculates the value of [in_] shifted left by [shiftAmount].
  ///
  /// [shiftAmount] can be either a [Logic] or a constant be processable by
  /// [LogicValue.of].
  LShift(Logic in_, dynamic shiftAmount, {super.name = 'lshift'})
      : super(
          _shiftLeft,
          '<<',
          in_,
          shiftAmount,
          outputSvWidthExpansion: true,
        );

  @override
  void _netSetup(LogicNet internalOut) {
    assert(_shiftAmountConstant != null, 'Shift amount must be constant.');
    internalOut <= (_in << _shiftAmountConstant);
  }
}

/// Performs a multiplexer/ternary operation.
///
/// This is equivalent to something like:
/// ```SystemVerilog
/// control ? d1 : d0
/// ```
///
/// If [control] is a valid [Const] and no [outputGenerator] is given, returns
/// the selected input directly without creating a [Mux] module. The generator
/// is only used when a [Mux] module is built.
///
/// When [d1] and [d0] are both [Const]s, the output type is inferred as
/// [Const], which cannot be driven by a non-constant [control]. Wrap each
/// source in `Logic.from(...)` to produce a driveable [Logic] output, for
/// example `mux(sel, Logic.from(Const(1)), Logic.from(Const(0)))`.
LogicType mux<LogicType extends Logic>(
  Logic control,
  LogicType d1,
  LogicType d0, {
  LogicType Function({String? name})? outputGenerator,
  String name = 'mux',
}) {
  if (control.width != 1) {
    throw PortWidthMismatchException(control, 1);
  }
  if (d0.width != d1.width) {
    throw PortWidthMismatchException.equalWidth(d0, d1);
  }
  if (d0 is LogicStructure && d1 is LogicStructure) {
    validateMatchingOperationStructure(d1, d0, operation: 'mux');
  }

  if (outputGenerator == null && control is Const && control.value.isValid) {
    return control.value == LogicValue.one ? d1 : d0;
  }

  return Mux<LogicType>(
    control,
    d1,
    d0,
    outputGenerator: outputGenerator,
    name: name,
  ).out;
}

String _muxSchemaSignature(Logic logic) => logic is LogicStructure
    ? logicStructureShapeSignature(logic)
    : '${logic.runtimeType}_W${logic.width}';

LogicValue _mergeUnknownMuxControl(LogicValue d0, LogicValue d1) =>
    d0.mergeUnknownSelect(d1);

/// A multiplexer with an output represented by [LogicType].
///
/// The false/default data operand `d0` supplies the output representation when
/// `outputGenerator` is omitted. A supplied `outputGenerator` overrides that
/// default and is invoked exactly once to create the output schema.
///
/// Plain [Logic] results normalize scalar constants and nets into driveable
/// outputs. A concrete [Const] or [LogicNet] result type is rejected because a
/// dynamic mux output must be driveable.
abstract class Mux<LogicType extends Logic> extends Module {
  /// Output selected by the control input.
  LogicType get out;

  /// Constructs a mux preserving [LogicType].
  ///
  /// Structured output schemas use leaf-level selection, including when an
  /// explicit [outputGenerator] preserves a structure widened to [Logic].
  factory Mux(
    Logic control,
    LogicType d1,
    LogicType d0, {
    LogicType Function({String? name})? outputGenerator,
    String name = 'mux',
  }) {
    if (control.width != 1) {
      throw PortWidthMismatchException(control, 1);
    }
    if (d0.width != d1.width) {
      throw PortWidthMismatchException.equalWidth(d0, d1);
    }
    if (d0 is LogicStructure && d1 is LogicStructure) {
      validateMatchingOperationStructure(d1, d0, operation: 'Mux');
    }

    final outputSchema = createOperationOutput<LogicType>(
      width: d0.width,
      name: 'out',
      operation: 'Mux<$LogicType>',
      prototype: d0,
      outputGenerator: outputGenerator,
    );
    validateOperationSource(d0, outputSchema, operation: 'Mux d0');
    validateOperationSource(d1, outputSchema, operation: 'Mux d1');

    if (outputSchema is! LogicStructure) {
      return _ScalarMux<LogicType>(
        control,
        d1,
        d0,
        outputSchema,
        usesOutputGenerator: outputGenerator != null,
        name: name,
      );
    }
    return _DomainMux<LogicType>(
      control,
      d1,
      d0,
      outputSchema,
      name: name,
    );
  }

  Mux._({super.name, super.definitionName});
}

/// A scalar inline implementation of [Mux].
class _ScalarMux<LogicType extends Logic> extends Mux<LogicType>
    with InlineSystemVerilog, EvaluatedDirectly {
  /// Name for the control signal of this mux.
  late final String _controlName;

  /// Name for the input selected when control is 0.
  late final String _d0Name;

  /// Name for the input selected when control is 1.
  late final String _d1Name;

  /// Name for the output port of this mux.
  late final String _outName;

  /// The control signal for this [Mux].
  late final Logic _control = input(_controlName);

  /// [Mux] input propagated when [out] is `0`.
  late final Logic _d0 = input(_d0Name);

  /// [Mux] input propagated when [out] is `1`.
  late final Logic _d1 = input(_d1Name);

  /// Output port of the mux.
  @override
  late final LogicType out;

  _ScalarMux(
    Logic control,
    LogicType d1,
    LogicType d0,
    LogicType outputSchema, {
    required bool usesOutputGenerator,
    super.name = 'mux',
  }) : super._() {
    _controlName = Naming.unpreferredName('control_${control.name}');
    _d0Name = Naming.unpreferredName('d0_${d0.name}');
    _d1Name = Naming.unpreferredName('d1_${d1.name}');
    _outName = Naming.unpreferredName('out');

    addInput(_controlName, control);
    if (LogicType == Logic) {
      addInput(_d0Name, d0, width: d0.width);
      addInput(_d1Name, d1, width: d1.width);
    } else {
      addTypedInput(_d0Name, d0);
      addTypedInput(_d1Name, d1);
    }
    out = (LogicType != Logic || usesOutputGenerator
        ? addTypedOutput(
            _outName,
            operationOutputClone(outputSchema),
          )
        : addOutput(
            _outName,
            width: d0.width,
          ) as LogicType)
      ..makeUnassignable(reason: 'Output of a gate $this cannot be assigned.');

    _setup();
  }

  /// Performs setup steps for custom functional behavior.
  void _setup() {
    _execute(); // for initial values

    evaluateOnChange(_d0, (args) {
      _execute();
    });
    evaluateOnChange(_d1, (args) {
      _execute();
    });
    evaluateOnChange(_control, (args) {
      _execute();
    });
  }

  @override
  List<SynchronousSubscription<LogicValueChanged>>? directListeners(int count) {
    final control = _control.simulationWire;
    final d0 = _d0.simulationWire;
    final d1 = _d1.simulationWire;
    final out = this.out.simulationWire;
    if (control == null || d0 == null || d1 == null || out == null) {
      return null;
    }
    return [for (var i = 0; i < count; i++) _MuxListener(control, d0, d1, out)];
  }

  /// Executes the functional behavior of the mux.
  void _execute() {
    if (!_control.value.isValid) {
      out.put(_mergeUnknownMuxControl(_d0.value, _d1.value));
    } else if (_control.value == LogicValue.zero) {
      out.put(_d0.value);
    } else if (_control.value == LogicValue.one) {
      out.put(_d1.value);
    }
  }

  @override
  String inlineVerilog(Map<String, String> inputs) {
    assert(inputs.length == 3, 'Mux2 has exactly three inputs.');

    final d0 = inputs[_d0Name]!;
    final d1 = inputs[_d1Name]!;
    final control = inputs[_controlName]!;
    return '$control ? $d1 : $d0';
  }
}

/// A listener to an input of a [_ScalarMux], which drives [_out] with the
/// selected input.
final class _MuxListener extends SynchronousSubscription<LogicValueChanged>
    implements KernelGate {
  final SimulationWire _control;
  final SimulationWire _d0;
  final SimulationWire _d1;
  final SimulationWire _out;

  _MuxListener(this._control, this._d0, this._d1, this._out) : super.direct();

  @override
  void describeTo(KernelGates gates) => gates.mux(_control, _d0, _d1, _out);

  @override
  void notify(LogicValueChanged args) {
    final control = _control;
    if (control.holdsBits && control.width == 1) {
      if (control.invalidBits == 0) {
        // the control is a single valid bit
        _out.driveFrom(control.bits == 0 ? _d0 : _d1);
      } else {
        _out.drive(_mergeUnknownMuxControl(_d0.value, _d1.value));
      }
      return;
    }

    final select = control.value;
    if (!select.isValid) {
      _out.drive(_mergeUnknownMuxControl(_d0.value, _d1.value));
    } else if (select == LogicValue.zero) {
      _out.drive(_d0.value);
    } else if (select == LogicValue.one) {
      _out.drive(_d1.value);
    }
  }
}

/// A non-inline implementation preserving a non-scalar [LogicType].
class _DomainMux<LogicType extends Logic> extends Mux<LogicType> {
  late final Logic _control;
  late final LogicType _d0;
  late final LogicType _d1;

  @override
  late final LogicType out;

  _DomainMux(
    Logic control,
    LogicType d1,
    LogicType d0,
    LogicType outputSchema, {
    super.name = 'mux',
  }) : super._(
          definitionName: 'Mux_${_muxSchemaSignature(outputSchema)}',
        ) {
    _control = addInput('control', control);
    _d0 = addTypedInput('d0', d0);
    _d1 = addTypedInput('d1', d1);
    out = addTypedOutput(
      'out',
      operationOutputClone(outputSchema),
    );

    if (out is LogicStructure &&
        _d0 is LogicStructure &&
        _d1 is LogicStructure) {
      final structuredOut = out as LogicStructure;
      final structuredD0 = _d0 as LogicStructure;
      final structuredD1 = _d1 as LogicStructure;
      for (var index = 0; index < structuredOut.leafElements.length; index++) {
        structuredOut.leafElements[index] <=
            mux<Logic>(
              _control,
              structuredD1.leafElements[index],
              structuredD0.leafElements[index],
            );
      }
    } else {
      out <= mux<Logic>(_control, _d1, _d0);
    }
  }
}

/// A two-input bit index gate [Module].
///
/// It always takes two inputs and has one output of width 1.
class IndexGate extends Module with InlineSystemVerilog, EvaluatedDirectly {
  late final String _originalName;
  late final String _indexName;
  late final String _selectionName;

  /// The primary input to this gate.
  late final Logic _original = input(_originalName);

  /// The bit index for this gate.
  late final Logic _index = input(_indexName);

  /// The output of this gate.
  late final Logic selection = output(_selectionName);

  /// Constructs a two-input bit index gate for an arbitrary custom functional
  /// implementation.
  ///
  /// The signal will be indexed by [index] as an output.
  /// [Module] is in-lined as SystemVerilog, it will use original[index], where
  /// target is index's int value
  /// When, the [original] has width '1', [index] is ignored in the generated
  /// SystemVerilog.
  IndexGate(Logic original, Logic index) : super() {
    _originalName = 'original_${original.name}';
    _indexName = Naming.unpreferredName('index_${index.name}');
    _selectionName = Naming.unpreferredName(
      '${original.name}_indexby_${index.name}',
    );

    addInput(_originalName, original, width: original.width);
    addInput(_indexName, index, width: index.width);
    addOutput(_selectionName)
        .makeUnassignable(reason: 'Output of a gate $this cannot be assigned.');

    _setup();
  }

  /// Performs setup steps for custom functional behavior.
  void _setup() {
    _execute(); // for initial values
    evaluateOnChange(_original, (args) {
      _execute();
    });
    evaluateOnChange(_index, (args) {
      _execute();
    });
  }

  @override
  void Function(LogicValueChanged change)? directEvaluator() {
    final original = _original.simulationWire;
    final index = _index.simulationWire;
    final selection = this.selection.simulationWire;
    final width = _original.width;
    if (original == null || index == null || selection == null) {
      return null;
    }
    return (change) {
      final indexValue = index.value;
      if (indexValue.isValid && indexValue.toInt() < width) {
        final at = indexValue.toInt();
        selection.drive(original.value.getRange(at, at + 1));
      } else {
        selection.drive(LogicValue.x);
      }
    };
  }

  /// Executes the functional behavior of this gate.
  void _execute() {
    if (_index.value.isValid && _index.value.toInt() < _original.width) {
      final indexVal = _index.value.toInt();
      final outputValue = _original.value.getRange(indexVal, indexVal + 1);
      selection.put(outputValue);
    } else {
      selection.put(LogicValue.x);
    }
  }

  @override
  String inlineVerilog(Map<String, String> inputs) {
    assert(inputs.length == 2, 'Gate has exactly two inputs.');

    final target = inputs[_originalName]!;

    if (_original.width == 1) {
      return target;
    }

    final idx = inputs[_indexName]!;
    return '$target[$idx]';
  }
}

/// A Replication Operator [Module].
///
/// It takes two inputs (original and multiplier) and outputs a [Logic]
/// representing the input repeated over the multiple.
///
/// Note that many simulators do not support the SystemVerilog generated by this
/// module when it operates on [LogicNet]s. The default [Logic.replicate]
/// function will instead use concatenation to accomplish equivalent behavior.
class ReplicationOp extends Module with InlineSystemVerilog, EvaluatedDirectly {
  /// Input name.
  final String _inputName;

  /// Output name.
  final String _outputName;

  /// Number of times to replicate the input in the output.
  final int _multiplier;

  /// The primary input to this gate.
  late final Logic _input = input(_inputName);

  /// The output of this gate.
  late final Logic replicated;

  /// Indicates whether this operates on nets, supporting bidirectionality.
  final bool _isNet;

  @internal
  @override
  bool get isWiresOnly => true;

  /// Constructs a ReplicationOp
  ///
  /// The signal [original] will be repeated over the [_multiplier] times as an
  /// output.
  /// Input [_multiplier] cannot be negative or zero, an exception will be
  /// thrown, otherwise.
  /// [Module] is in-lined as SystemVerilog, it will use {width{bit}}
  ReplicationOp(Logic original, this._multiplier)
      : _inputName = Naming.unpreferredName(original.name),
        _outputName = Naming.unpreferredName('replicated_${original.name}'),
        _isNet = original.isNet {
    final newWidth = original.width * _multiplier;
    if (newWidth < 1) {
      throw InvalidMultiplierException(newWidth);
    }

    if (_isNet) {
      original = addInOut(_inputName, original, width: original.width);

      replicated = LogicNet(
        name: _outputName,
        width: newWidth,
        naming: Naming.unnamed,
      );
      final internalOut = addInOut(_outputName, replicated, width: newWidth);

      for (var i = 0; i < _multiplier; i++) {
        internalOut.quietlyMergeSubsetTo(
          original as LogicNet,
          start: i * original.width,
        );
      }
    } else {
      addInput(_inputName, original, width: original.width);
      replicated = addOutput(
        _outputName,
        width: original.width * _multiplier,
      )..makeUnassignable(reason: 'Output of a gate $this cannot be assigned.');
      _setup();
    }
  }

  /// Performs setup steps for custom functional behavior.
  void _setup() {
    _execute(); // for initial values
    evaluateOnChange(_input, (args) {
      _execute();
    });
  }

  @override
  void Function(LogicValueChanged change)? directEvaluator() {
    final input = _input.simulationWire;
    final replicated = this.replicated.simulationWire;
    final multiplier = _multiplier;
    if (input == null || replicated == null) {
      return null;
    }
    return (change) => replicated.drive(input.value.replicate(multiplier));
  }

  /// Executes the functional behavior of this gate.
  void _execute() {
    replicated.put(_input.value.replicate(_multiplier));
  }

  @override
  String get resultSignalName => _outputName;

  @override
  String inlineVerilog(Map<String, String> inputs) {
    assert(inputs.length == 1, 'Gate has exactly one input.');

    final target = inputs[_inputName]!;
    final width = _multiplier;
    return '{$width{$target}}';
  }
}
