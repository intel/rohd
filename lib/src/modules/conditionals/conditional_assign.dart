// Copyright (C) 2021-2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// conditional_assign.dart
// Definition for conditional assignment.
//
// 2024 December
// Author: Max Korbel <max.korbel@intel.com>

import 'package:meta/meta.dart';
import 'package:rohd/rohd.dart';
import 'package:rohd/src/modules/conditionals/conditional.dart';
import 'package:rohd/src/modules/conditionals/ssa.dart';

/// An assignment that only happens under certain conditions.
///
/// [Logic] has a short-hand for creating [ConditionalAssign] via the `<`
/// operator.
class ConditionalAssign extends Conditional {
  /// The receiver for this assignment.
  final Logic receiver;

  /// The driver for this assignment.
  final Logic driver;

  @override
  Map<Logic, Logic> get portTypePairs => {driver: receiver};

  /// Conditionally assigns [receiver] to the value of [driver].
  ///
  /// A constant [driver] must be in a [LogicEnum] receiver's mapping.
  /// An enum [driver] must have the same enum type and a compatible mapping.
  ConditionalAssign(this.receiver, this.driver) {
    if (driver.width != receiver.width) {
      throw PortWidthMismatchException.equalWidth(receiver, driver);
    }

    final enumReceiver = receiver;
    final enumDriver = driver;
    if (enumReceiver is LogicEnum &&
        enumDriver is LogicEnum &&
        !enumReceiver.canAcceptValuesFrom(enumDriver)) {
      throw ArgumentError.value(driver, 'driver',
          'Enum values must be representable in this mapping.');
    }

    if (enumReceiver is LogicEnum &&
        driver is Const &&
        !enumReceiver.mapping.containsValue(driver.value)) {
      throw ArgumentError.value(driver.value, 'driver',
          'Not present in the mapping for ${enumReceiver.runtimeType}.');
    }
  }

  @override
  String toString() => '${receiver.name} < ${driver.name}';

  @override
  late final List<Logic> receivers = [receiver];

  @override
  @protected
  List<Logic> calculateReceivers() => receivers;

  @override
  late final List<Logic> drivers = [driver];

  @override
  late final List<Conditional> conditionals = const [];

  /// A cached copy of the result of [receiverOutput] to save on lookups.
  late final Logic _receiverOutput = receiverOutput(receiver);

  /// A cached reader of [driver] to save on lookups.
  DriverValueReader? _driverReader;

  @override
  @protected
  @internal
  void resetDriverReaders() => _driverReader = null;

  @override
  @protected
  void execute(Set<Logic>? drivenSignals,
      [void Function(Logic toGuard)? guard]) {
    if (guard != null) {
      guard(driver);
    }

    final currentValue = (_driverReader ??= driverReader(driver)).value;

    try {
      _receiverOutput.put(currentValue);
    } on WriteAfterReadException catch (e) {
      throw e.cloneWithAddedPath('  at $this  [$hierarchyString]');
    }

    if (drivenSignals != null &&
        (!drivenSignals.contains(receiver) || receiver.value.isValid)) {
      drivenSignals.add(receiver);
    }
  }

  @override
  String verilogContents(int indent, Map<String, String> inputsNameMap,
      Map<String, String> outputsNameMap, String assignOperator) {
    if (receiver.width == 0) {
      return '';
    }

    final padding = Conditional.calcPadding(indent);
    final driverName = inputsNameMap[driverInput(driver).name]!;
    final receiverName = outputsNameMap[receiverOutput(receiver).name]!;
    return '$padding$receiverName $assignOperator $driverName;';
  }

  @override
  Map<Logic, Logic> processSsa(Map<Logic, Logic> currentMappings,
      {required int context}) {
    Conditional.connectSsaDriverFromMappings(driver, currentMappings,
        context: context);

    final newMappings = <Logic, Logic>{...currentMappings};
    // If the receiver is an SSA node, update the mapping.
    if (SsaLogic.isSsaProxy(receiver, context: context)) {
      newMappings[SsaLogic.referenceOf(receiver, context: context)] = receiver;
    }

    return newMappings;
  }
}
