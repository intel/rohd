// Copyright (C) 2021-2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// case.dart
// Definition for case statements.
//
// 2024 December
// Author: Max Korbel <max.korbel@intel.com>

import 'package:collection/collection.dart';
import 'package:meta/meta.dart';
import 'package:rohd/rohd.dart';
import 'package:rohd/src/modules/conditionals/conditional.dart';
import 'package:rohd/src/modules/conditionals/execution_plan.dart';
import 'package:rohd/src/modules/conditionals/ssa.dart';
import 'package:rohd/src/modules/operation_utils.dart';

/// Represents a single case within a [Case] block.
class CaseItem {
  /// The value to match against.
  final Logic value;

  /// A [List] of [Conditional]s to execute when [value] is matched.
  final List<Conditional> then;

  /// Executes [then] when [value] matches.
  CaseItem(this.value, this.then);

  @override
  String toString() => '$value : $then';
}

/// Shorthand for a [Case] inside a [Conditional] block.
///
/// It is used to assign a signal based on a condition with multiple cases to
/// consider. For e.g., this can be used instead of a nested [mux].
///
/// The result is of type [LogicType] and is determined by conditionally
/// matching [expression] with values in [conditions].
///
/// When [outputGenerator] is omitted, a requested [Logic] result is
/// normalized to ordinary [Logic]. For a more specific [LogicType], the first
/// matching typed branch supplies the output prototype. Supply
/// [outputGenerator] to establish an explicit result representation when
/// sources are mixed or no typed branch is available.
///
/// With [exactMatch], simulation compares all four logic states exactly, as
/// SystemVerilog `case` does. By default, unknown expressions and dynamic
/// patterns produce unknown results.
LogicType cases<LogicType extends Logic>(
  Logic expression,
  Map<dynamic, dynamic> conditions, {
  int? width,
  ConditionalType conditionalType = ConditionalType.none,
  bool exactMatch = false,
  dynamic defaultValue,
  LogicType Function({String? name})? outputGenerator,
  String name = 'result',
}) {
  final resultValues = [
    ...conditions.values,
    if (defaultValue != null) defaultValue,
  ];

  if (resultValues.any((value) => value is Enum)) {
    throw ArgumentError.value(
      resultValues,
      'conditions',
      'Bare enum result values have no hardware encoding. Convert each result '
          'to a LogicEnum signal with an explicit mapping.',
    );
  }

  for (final conditionValue in resultValues) {
    int? inferredWidth;

    if (conditionValue is Logic) {
      inferredWidth = conditionValue.width;
    } else if (conditionValue is LogicValue) {
      inferredWidth = conditionValue.width;
    }

    if (width != inferredWidth && width != null && inferredWidth != null) {
      throw SignalWidthMismatchException.forDynamic(
        conditionValue,
        width,
        inferredWidth,
      );
    }

    width ??= inferredWidth;
  }

  final prototype = resultValues.whereType<LogicType>().firstOrNull;
  if (width == null && prototype == null && outputGenerator == null) {
    throw SignalWidthMismatchException.forNull(conditions);
  }

  Logic conditionLogic(dynamic condition) {
    if (expression is LogicEnum && condition is Enum) {
      if (!expression.mapping.containsKey(condition)) {
        throw ArgumentError.value(
          condition,
          'conditions',
          'Not present in the mapping for ${expression.runtimeType}.',
        );
      }

      return expression.clone()..gets(Const(expression.mapping[condition]));
    } else if (condition is Logic) {
      return condition;
    } else {
      return Const(condition, width: expression.width);
    }
  }

  final result = createOperationOutput<LogicType>(
    width: width ?? prototype?.width,
    name: name,
    operation: 'cases<$LogicType>',
    naming: Naming.mergeable,
    prototype: prototype,
    outputGenerator: outputGenerator,
  );

  for (final condition in conditions.entries) {
    if (condition.key is Logic) {
      if (expression.width != (condition.key as Logic).width) {
        throw SignalWidthMismatchException.forDynamic(
          condition.key,
          expression.width,
          (condition.key as Logic).width,
        );
      }
    }

    if (condition.key is LogicValue) {
      if (expression.width != (condition.key as LogicValue).width) {
        throw SignalWidthMismatchException.forDynamic(
          condition.key,
          expression.width,
          (condition.key as LogicValue).width,
        );
      }
    }
  }

  for (final conditionValue in resultValues) {
    if (conditionValue is Logic) {
      validateOperationSource(
        conditionValue,
        result,
        operation: 'cases branch',
      );
    } else if (conditionValue is LogicValue &&
        conditionValue.width != result.width) {
      throw SignalWidthMismatchException.forDynamic(
        conditionValue,
        result.width,
        conditionValue.width,
      );
    }
  }

  Combinational([
    Case(
      expression,
      [
        for (final condition in conditions.entries)
          CaseItem(
            conditionLogic(condition.key),
            [result < condition.value],
          ),
      ],
      conditionalType: conditionalType,
      exactMatch: exactMatch,
      defaultItem: defaultValue != null ? [result < defaultValue] : null,
    ),
  ]);

  return result;
}

/// A block of [CaseItem]s where only the one with a matching [CaseItem.value]
/// is executed.
///
/// Searches for which of [items] appropriately matches [expression], then
/// executes the matching [CaseItem].  If [defaultItem] is specified, and no
/// other item matches, then that one is executed.  Use [conditionalType] to
/// modify behavior in ways similar to what is available in SystemVerilog.
class Case extends Conditional {
  /// A logical signal to match against.
  final Logic expression;

  /// An ordered collection of [CaseItem]s to search through for a match
  /// to [expression].
  final List<CaseItem> items;

  /// The default to execute when there was no match with any other [CaseItem]s.
  List<Conditional>? get defaultItem => _defaultItem;
  List<Conditional>? _defaultItem;

  /// The type of case block this is, for special attributes
  /// (e.g. [ConditionalType.unique], [ConditionalType.priority]).
  ///
  /// See [ConditionalType] for more details.
  final ConditionalType conditionalType;

  /// Whether functional simulation compares X and Z as exact bit values.
  ///
  /// The default is false: unknown expressions or dynamic item values
  /// pessimistically drive the outputs to X. When true, matching follows
  /// SystemVerilog `case` four-state equality. Generated SystemVerilog uses
  /// `case` in either mode.
  final bool exactMatch;

  @override
  Map<Logic, Logic> get portTypePairs => {
        ...super.portTypePairs,
        ..._itemTypePortPairs,
      };

  /// Case-item values whose generated ports must match [expression]'s type.
  final Map<Logic, Logic> _itemTypePortPairs = {};

  @override
  bool shouldPropagateType(Logic reference, LogicValue? constantValue) {
    if (reference is LogicEnum &&
        constantValue != null &&
        !reference.mapping.containsValue(constantValue)) {
      throw StateError(
          'Constant is not representable by the enum case expression.');
    }
    return true;
  }

  /// Whenever an item in [items] matches [expression], it will be executed.
  ///
  /// If none of [items] match, then [defaultItem] is executed.
  /// Set [exactMatch] to compare X and Z exactly in functional simulation.
  Case(
    this.expression,
    this.items, {
    List<Conditional>? defaultItem,
    this.conditionalType = ConditionalType.none,
    this.exactMatch = false,
  }) : _defaultItem = defaultItem {
    for (final item in items) {
      if (item.value.width != expression.width) {
        throw PortWidthMismatchException.equalWidth(expression, item.value);
      }

      _itemTypePortPairs[item.value] = expression;
    }
  }

  /// Returns true iff [value] matches the expressions current value.
  @protected
  bool isMatch(LogicValue value, LogicValue expressionValue) =>
      expressionValue == value;

  /// Returns whether [value] can be safely evaluated as [item]'s pattern.
  ///
  /// Invalid dynamic patterns cannot determine whether they match a valid case
  /// expression, so they poison the case result instead of selecting a branch
  /// or falling through to the default.
  @protected
  bool isMatchableItemValue(CaseItem item, LogicValue value) => value.isValid;

  /// Returns the SystemVerilog keyword to represent this case block.
  @protected
  String get caseType => 'case';

  /// A cached reader of [expression] to save on lookups.
  DriverValueReader? _expressionReader;

  /// Cached readers of the value of each of [items] to save on lookups.
  List<DriverValueReader>? _itemReaders;

  @override
  @internal
  void compileInto(ExecutionPlanBuilder builder) {
    if (runtimeType != Case && runtimeType != CaseZ) {
      super.compileInto(builder);
      return;
    }

    builder.guard(expression);
    for (final item in items) {
      builder.guard(item.value);
    }

    // a unique case executes every matching item before driving X
    final isUnique = conditionalType == ConditionalType.unique;

    // an item of a `CaseZ` which is a constant may have `z` as a wildcard
    final isCaseZ = this is CaseZ;
    final select = builder.select(this, driverReader(expression),
        [for (final item in items) driverReader(item.value)],
        comparesBits: !exactMatch,
        matchesAnyWhereZ: [
          for (final item in items)
            isCaseZ && CaseZ._isConstantAlias(item.value)
        ],
        looksForAnother: isUnique);

    final toEnd = <int>[];
    for (var i = 0; i < items.length; i++) {
      builder.whereIfSelected(select, i, builder.position);
      for (final conditional in items[i].then) {
        conditional.compileInto(builder);
      }
      if (isUnique) {
        builder.jumpTo(builder.jump(), select);
      } else {
        toEnd.add(builder.jump());
      }
    }

    builder.whereIfNoneSelected(select, builder.position);
    final defaultItem = this.defaultItem;
    if (defaultItem != null) {
      for (final conditional in defaultItem) {
        conditional.compileInto(builder);
      }
    } else if (isUnique || conditionalType == ConditionalType.priority) {
      builder.driveX(this);
    }
    toEnd.add(builder.jump());

    builder.whereIfUnselectable(select, builder.position);
    builder.driveX(this);

    final end = builder.position;
    if (isUnique) {
      builder.whereIfNoOther(select, end);
    }
    for (final jump in toEnd) {
      builder.jumpTo(jump, end);
    }
  }

  /// The index of the first of [items] from the one at [from] which matches
  /// [expressionValue], as [execute] would find it, where the reader of
  /// [expression] is at [first] in [readers], followed by those of [items].
  ///
  /// Returns -1 if none matches, or -2 if X should be driven instead.
  @internal
  int selectItem(List<DriverValueReader> readers, int first,
      LogicValue expressionValue, int from) {
    if (!exactMatch && !expressionValue.isValid) {
      return -2;
    }

    for (var i = from; i < items.length; i++) {
      final itemValue = readers[first + 1 + i].value;
      if (!exactMatch && !isMatchableItemValue(items[i], itemValue)) {
        return -2;
      }
      if (isMatch(itemValue, expressionValue)) {
        return i;
      }
    }
    return -1;
  }

  @override
  @protected
  @internal
  void resetDriverReaders() {
    _expressionReader = null;
    _itemReaders = null;
  }

  @override
  @protected
  void execute(Set<Logic>? drivenSignals, [void Function(Logic)? guard]) {
    if (guard != null) {
      guard(expression);
      for (var i = 0; i < items.length; i++) {
        guard(items[i].value);
      }
    }

    final expressionReader = _expressionReader ??= driverReader(expression);
    final itemReaders =
        _itemReaders ??= [for (final item in items) driverReader(item.value)];

    final expressionValue = expressionReader.value;
    if (!exactMatch && !expressionValue.isValid) {
      // if expression has X or Z, then propagate X's!
      driveX(drivenSignals);
      return;
    }

    CaseItem? foundMatch;

    for (var i = 0; i < items.length; i++) {
      final item = items[i];
      final itemValue = itemReaders[i].value;
      if (!exactMatch && !isMatchableItemValue(item, itemValue)) {
        driveX(drivenSignals);
        return;
      }

      // match on the first matching item
      if (isMatch(itemValue, expressionValue)) {
        final then = item.then;
        for (var j = 0; j < then.length; j++) {
          then[j].execute(drivenSignals, guard);
        }

        if (foundMatch != null && conditionalType == ConditionalType.unique) {
          driveX(drivenSignals);
          return;
        }

        foundMatch = item;

        if (conditionalType != ConditionalType.unique) {
          break;
        }
      }
    }

    // no items matched
    final defaultItem = this.defaultItem;
    if (foundMatch == null && defaultItem != null) {
      for (var i = 0; i < defaultItem.length; i++) {
        defaultItem[i].execute(drivenSignals, guard);
      }
    } else if (foundMatch == null &&
        (conditionalType == ConditionalType.unique ||
            conditionalType == ConditionalType.priority)) {
      driveX(drivenSignals);
      return;
    }
  }

  @override
  late final List<Conditional> conditionals = UnmodifiableListView(
    _getConditionals(),
  );

  /// Calculates the set of conditionals directly within this.
  List<Conditional> _getConditionals() => [
        ...items.map((item) => item.then).expand((conditional) => conditional),
        if (defaultItem != null) ...defaultItem!,
      ];

  @override
  late final List<Logic> drivers = _getDrivers();

  /// Calculates the set of drivers recursively down.
  List<Logic> _getDrivers() {
    final drivers = <Logic>[expression];
    for (final item in items) {
      drivers
        ..add(item.value)
        ..addAll(
          item.then
              .map((conditional) => conditional.drivers)
              .expand((driver) => driver)
              .toList(growable: false),
        );
    }
    if (defaultItem != null) {
      drivers.addAll(
        defaultItem!
            .map((conditional) => conditional.drivers)
            .expand((driver) => driver)
            .toList(growable: false),
      );
    }
    return drivers;
  }

  @override
  late final List<Logic> receivers = calculateReceivers();

  @override
  List<Logic> calculateReceivers() {
    final receivers = <Logic>[];
    for (final item in items) {
      receivers.addAll(
        item.then
            .map((conditional) => conditional.receivers)
            .flattened
            .toList(growable: false),
      );
    }
    if (defaultItem != null) {
      receivers.addAll(
        defaultItem!
            .map((conditional) => conditional.receivers)
            .flattened
            .toList(growable: false),
      );
    }
    return receivers;
  }

  @override
  String verilogContents(
    int indent,
    Map<String, String> inputsNameMap,
    Map<String, String> outputsNameMap,
    String assignOperator,
  ) {
    final padding = Conditional.calcPadding(indent);
    final expressionName = inputsNameMap[driverInput(expression).name];
    var caseHeader = caseType;
    if (conditionalType == ConditionalType.priority) {
      caseHeader = 'priority $caseType';
    } else if (conditionalType == ConditionalType.unique) {
      caseHeader = 'unique $caseType';
    }
    final verilog = StringBuffer('$padding$caseHeader ($expressionName) \n');
    final subPadding = Conditional.calcPadding(indent + 2);
    for (final item in items) {
      final conditionName = inputsNameMap[driverInput(item.value).name];
      final caseContents = item.then
          .map(
            (conditional) => conditional.verilogContents(
              indent + 4,
              inputsNameMap,
              outputsNameMap,
              assignOperator,
            ),
          )
          .join('\n');
      verilog.write('''
$subPadding$conditionName : begin
$caseContents
${subPadding}end
''');
    }
    if (defaultItem != null) {
      final defaultCaseContents = defaultItem!
          .map(
            (conditional) => conditional.verilogContents(
              indent + 4,
              inputsNameMap,
              outputsNameMap,
              assignOperator,
            ),
          )
          .join('\n');
      verilog.write('''
${subPadding}default : begin
$defaultCaseContents
${subPadding}end
''');
    }
    verilog.write('${padding}endcase\n');

    return verilog.toString();
  }

  @override
  Map<Logic, Logic> processSsa(
    Map<Logic, Logic> currentMappings, {
    required int context,
  }) {
    // add an empty default if there isn't already one, since we need it for phi
    _defaultItem ??= [];

    // first connect direct drivers into the case statement
    Conditional.connectSsaDriverFromMappings(
      expression,
      currentMappings,
      context: context,
    );
    for (final itemDriver in items.map((e) => e.value)) {
      Conditional.connectSsaDriverFromMappings(
        itemDriver,
        currentMappings,
        context: context,
      );
    }

    // calculate mappings locally within each item
    final phiMappings = <Logic, Logic>{};
    for (final conditionals in [...items.map((e) => e.then), defaultItem!]) {
      var localMappings = {...currentMappings};

      for (final conditional in conditionals) {
        localMappings = conditional.processSsa(localMappings, context: context);
      }

      for (final localMapping in localMappings.entries) {
        if (!phiMappings.containsKey(localMapping.key)) {
          phiMappings[localMapping.key] = SsaLogic.cloneLike(
            localMapping.key,
            localMapping.value,
            name: '${localMapping.key.name}_phi',
          );
        }

        conditionals.add(phiMappings[localMapping.key]! < localMapping.value);
      }
    }

    final newMappings = <Logic, Logic>{...currentMappings}..addAll(phiMappings);

    // find all the SSA signals that are driven by anything in this case block,
    // since we need to ensure every case drives them or else we may create
    // an inferred latch
    final signalsNeedingInit = [
      ...items.map((e) => e.then).flattened,
      ...defaultItem!
    ]
        .map((e) => e.calculateReceivers())
        .flattened
        .where((signal) => SsaLogic.isSsaProxy(signal, context: context))
        .toSet();
    for (final conditionals in [...items.map((e) => e.then), defaultItem!]) {
      final alreadyDrivenSsaSignals = conditionals
          .map((e) => e.calculateReceivers())
          .flattened
          .where((signal) => SsaLogic.isSsaProxy(signal, context: context))
          .toSet();

      for (final signalNeedingInit in signalsNeedingInit) {
        if (!alreadyDrivenSsaSignals.contains(signalNeedingInit)) {
          conditionals.add(
            signalNeedingInit < SsaLogic.branchDefaultValue(signalNeedingInit),
          );
        }
      }
    }

    return newMappings;
  }

  @override
  String toString() {
    final buffer = StringBuffer()..writeln('$caseType($expression, ');
    for (final item in items) {
      buffer.writeln('  $item');
    }
    buffer.writeln(')');
    return buffer.toString();
  }
}

/// A special version of [Case] which can do wildcard matching via `z` in
/// the expression.
///
/// Any `z` in a literal [Const] [CaseItem] value, or an alias of one, acts as
/// a wildcard.
///
/// Invalid dynamic item values drive the case result to `x`, because they
/// cannot safely be treated as compile-time wildcard patterns.
///
/// Does not support SystemVerilog's `?` syntax, which is exactly functionally
/// equivalent to `z` syntax.
class CaseZ extends Case {
  @override
  bool shouldPropagateType(Logic reference, LogicValue? constantValue) {
    if (constantValue != null &&
        Iterable.generate(
                constantValue.width, (bitIndex) => constantValue[bitIndex])
            .contains(LogicValue.z)) {
      return false;
    }
    return super.shouldPropagateType(reference, constantValue);
  }

  /// Whenever an item in [items] matches [expression], it will be executed, but
  /// the definition of matches allows for `z` to be a wildcard.
  ///
  /// If none of [items] match, then [defaultItem] is executed.
  CaseZ(
    super.expression,
    super.items, {
    super.defaultItem,
    super.conditionalType,
  });

  @override
  String get caseType => 'casez';

  @override
  bool isMatch(LogicValue value, LogicValue expressionValue) {
    for (var i = 0; i < expression.width; i++) {
      if (expressionValue[i] != value[i] && value[i] != LogicValue.z) {
        return false;
      }
    }
    return true;
  }

  @override
  bool isMatchableItemValue(CaseItem item, LogicValue value) {
    if (value.isValid) {
      return true;
    }

    return _isConstantAlias(item.value) &&
        Iterable.generate(value.width, (index) => value[index]).every(
          (bit) => bit.isValid || bit == LogicValue.z,
        );
  }

  /// Returns whether [logic] is a [Const] or a connected alias of one.
  static bool _isConstantAlias(Logic logic) {
    final visited = <Logic>{};
    while (visited.add(logic)) {
      if (logic is Const) {
        return true;
      }

      final source = logic.srcConnection;
      if (source == null) {
        return false;
      }
      logic = source;
    }
    return false;
  }
}
