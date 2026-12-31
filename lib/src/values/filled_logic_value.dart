// Copyright (C) 2021-2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// filled_logic_value.dart
// Definition for a logical value where all bits are the same value.
//
// 2022 March 28
// Author: Max Korbel <max.korbel@intel.com>

part of 'values.dart';

/// A [LogicValue] of any width where all bits are the same [LogicValue].
class _FilledLogicValue extends LogicValue {
  final _LogicValueEnum _value;

  const _FilledLogicValue(_LogicValueEnum value, super.width)
      : _value = width > 0 ? value : _LogicValueEnum.zero,
        assert(width >= 0, 'Must be non-negative width'),
        super._();

  /// The filled value of [value] with [width] bits, which is shared rather
  /// than made anew when [width] is at most [INT_BITS].
  ///
  /// Simulation then neither allocates such values nor reaches values spread
  /// across memory, and two of them are equal exactly when identical.
  // ignore: prefer_constructors_over_static_methods - kept short for its uses
  static _FilledLogicValue _of(_LogicValueEnum value, int width) =>
      width <= INT_BITS
          ? _shared[value.index * (INT_BITS + 1) + width]
          : _FilledLogicValue(value, width);

  /// The shared values for [_of], by kind and then by width.
  static final List<_FilledLogicValue> _shared = List.unmodifiable([
    for (final value in _LogicValueEnum.values)
      for (var width = 0; width <= INT_BITS; width++)
        switch (width) {
          0 => LogicValue.empty as _FilledLogicValue,
          1 => switch (value) {
              _LogicValueEnum.zero => LogicValue.zero as _FilledLogicValue,
              _LogicValueEnum.one => LogicValue.one as _FilledLogicValue,
              _LogicValueEnum.x => LogicValue.x as _FilledLogicValue,
              _LogicValueEnum.z => LogicValue.z as _FilledLogicValue,
            },
          _ => _FilledLogicValue(value, width),
        }
  ]);

  @override
  bool _equals(LogicValue other) {
    if (other.width == 0 && width == 0) {
      return true;
    }

    if (other is _FilledLogicValue) {
      return _value == other._value;
    } else if (other is _SmallLogicValue) {
      if (_value == _LogicValueEnum.zero) {
        return other._value == 0 && other._invalid == 0;
      } else if (_value == _LogicValueEnum.one) {
        return other._value == other._mask && other._invalid == 0;
      } else if (_value == _LogicValueEnum.x) {
        return other._value == 0 && other._invalid == other._mask;
      } else if (_value == _LogicValueEnum.z) {
        return other._value == other._mask && other._invalid == other._mask;
      }
    } else if (other is _BigLogicValue) {
      if (_value == _LogicValueEnum.zero) {
        return other._value.sign == 0 && other._invalid.sign == 0;
      } else if (_value == _LogicValueEnum.one) {
        return other._value == other._mask && other._invalid.sign == 0;
      } else if (_value == _LogicValueEnum.x) {
        return other._value.sign == 0 && other._invalid == other._mask;
      } else if (_value == _LogicValueEnum.z) {
        return other._value == other._mask && other._invalid == other._mask;
      }
    }
    // LogicValue implementations are sealed within this library; all known
    // representations are handled above.
    // coverage:ignore-start
    throw Exception('Unexpected unknown comparison between $runtimeType'
        ' and ${other.runtimeType}.');
    // coverage:ignore-end
  }

  @override
  int get smallValueBits =>
      _value == _LogicValueEnum.one || _value == _LogicValueEnum.z
          ? _SmallLogicValue._maskOfWidth(width)
          : 0;

  @override
  int get smallInvalidBits =>
      _value == _LogicValueEnum.x || _value == _LogicValueEnum.z
          ? _SmallLogicValue._maskOfWidth(width)
          : 0;

  @override
  void wideBitsInto(Int64List words, int valueAt, int invalidAt) {
    final count = (width + 63) >> 6;
    final valueWord =
        _value == _LogicValueEnum.one || _value == _LogicValueEnum.z ? -1 : 0;
    final invalidWord =
        _value == _LogicValueEnum.x || _value == _LogicValueEnum.z ? -1 : 0;
    words
      ..fillRange(valueAt, valueAt + count, valueWord)
      ..fillRange(invalidAt, invalidAt + count, invalidWord);

    // no bit is set beyond the width
    final beyond = width & 63;
    if (beyond != 0) {
      final within = (1 << beyond) - 1;
      words[valueAt + count - 1] &= within;
      words[invalidAt + count - 1] &= within;
    }
  }

  @override
  LogicValue _getIndex(int index) => _of(_value, 1);

  @override
  LogicValue _getRange(int start, int end) => _of(_value, end - start);

  @override
  LogicValue get reversed => this;

  @override
  int get _hashCode => _value.hashCode ^ width.hashCode;

  @override
  bool get isValid => _value.isValid;

  @override
  bool get isFloating => _value == _LogicValueEnum.z;

  @override
  BigInt toBigInt() {
    if (_value == _LogicValueEnum.one) {
      return _BigLogicValue._maskOfWidth(width);
    } else if (_value == _LogicValueEnum.zero) {
      return BigInt.zero;
    }
    throw InvalidValueOperationException(this, 'toBigInt');
  }

  @override
  int toInt() {
    if (_value == _LogicValueEnum.zero) {
      return 0;
    } else if (!isValid) {
      throw InvalidValueOperationException(this, 'toInt');
    } else if (width > INT_BITS) {
      throw InvalidTruncationException(
          'LogicValue $this is too long to convert to int.'
          ' Use toBigInt() instead.');
    } else if (_value == _LogicValueEnum.one) {
      return _SmallLogicValue._maskOfWidth(width);
    }

    // The previous branches cover every valid filled enum value; retained as a
    // defensive guard if the enum grows.
    // coverage:ignore-start
    throw InvalidValueOperationException(this, 'toInt');
    // coverage:ignore-end
  }

  @override
  LogicValue operator ~() => _of(
      !isValid
          ? _LogicValueEnum.x
          : _value == _LogicValueEnum.zero
              ? _LogicValueEnum.one
              : _LogicValueEnum.zero,
      width);

  /// Constructs a [_SmallLogicValue] based on [value] and [invalid],
  /// and bypasses assertions for inefficient representations.
  _SmallLogicValue _buildSmallLogicValue(bool value, bool invalid) =>
      _SmallLogicValue(
        value ? _SmallLogicValue._maskOfWidth(width) : 0,
        invalid ? _SmallLogicValue._maskOfWidth(width) : 0,
        width,
        allowInefficientRepresentation: true,
      );

  /// Converts this to a [_SmallLogicValue] representation.
  ///
  /// This should only be used for temporary calculations.
  _SmallLogicValue _toSmallLogicValue() {
    switch (_value) {
      case _LogicValueEnum.x:
        return _buildSmallLogicValue(false, true);
      case _LogicValueEnum.z:
        return _buildSmallLogicValue(true, true);
      // Public operations reach this helper for invalid filled values; valid
      // cases are preserved for completeness but are optimized elsewhere.
      // coverage:ignore-start
      case _LogicValueEnum.one:
        return _buildSmallLogicValue(true, false);
      case _LogicValueEnum.zero:
        return _buildSmallLogicValue(false, false);
      // coverage:ignore-end
    }
  }

  /// Constructs a [_BigLogicValue] based on [value] and [invalid],
  /// and bypasses assertions for inefficient representations.
  _BigLogicValue _buildBigLogicValue(bool value, bool invalid) =>
      _BigLogicValue(
        value ? _BigLogicValue._maskOfWidth(width) : BigInt.zero,
        invalid ? _BigLogicValue._maskOfWidth(width) : BigInt.zero,
        width,
        allowInefficientRepresentation: true,
      );

  /// Converts this to a [_BigLogicValue] representation.
  ///
  /// This should only be used for temporary calculations.
  _BigLogicValue _toBigLogicValue() {
    switch (_value) {
      case _LogicValueEnum.x:
        return _buildBigLogicValue(false, true);
      case _LogicValueEnum.z:
        return _buildBigLogicValue(true, true);
      // Public operations reach this helper for invalid filled values; valid
      // cases are preserved for completeness but are optimized elsewhere.
      // coverage:ignore-start
      case _LogicValueEnum.one:
        return _buildBigLogicValue(true, false);
      case _LogicValueEnum.zero:
        return _buildBigLogicValue(false, false);
      // coverage:ignore-end
    }
  }

  @override
  LogicValue _and2(LogicValue other) {
    if (other is _FilledLogicValue) {
      if (_value == _LogicValueEnum.zero ||
          other._value == _LogicValueEnum.zero) {
        return _of(_LogicValueEnum.zero, width);
      }
      if (!isValid || !other.isValid) {
        return _of(_LogicValueEnum.x, width);
      }
      return (_value == _LogicValueEnum.one &&
              other._value == _LogicValueEnum.one)
          ? _of(_LogicValueEnum.one, width)
          // Earlier branches handle all non-zero/invalid cases; this false arm
          // is a defensive fallback for future enum/logic changes.
          // coverage:ignore-start
          : _of(_LogicValueEnum.zero, width);
      // coverage:ignore-end
    } else if (_value == _LogicValueEnum.zero) {
      return _of(_LogicValueEnum.zero, width);
    } else if (!isValid) {
      if (other is _SmallLogicValue) {
        return other & _toSmallLogicValue();
      } else if (other is _BigLogicValue) {
        return other & _toBigLogicValue();
      }
    } else if (other is _SmallLogicValue) {
      // _value is 1
      return LogicValue._smallLogicValueOrFilled(
          other._value & ~other._invalid, other._invalid, width);
    } else if (other is _BigLogicValue) {
      // _value is 1
      return LogicValue._bigLogicValueOrFilled(
          other._value & ~other._invalid, other._invalid, width);
    }
    // LogicValue implementations are sealed within this library; all known
    // representations are handled above.
    // coverage:ignore-start
    throw Exception('Unhandled scenario.');
    // coverage:ignore-end
  }

  @override
  LogicValue _or2(LogicValue other) {
    if (other is _FilledLogicValue) {
      return (_value == _LogicValueEnum.one ||
              other._value == _LogicValueEnum.one)
          ? _of(_LogicValueEnum.one, width)
          : (isValid && other.isValid)
              ? _of(_LogicValueEnum.zero, width)
              : _of(_LogicValueEnum.x, width);
    } else if (_value == _LogicValueEnum.one) {
      return _of(_LogicValueEnum.one, width);
    } else if (!isValid) {
      if (other is _SmallLogicValue) {
        return other | _toSmallLogicValue();
      } else if (other is _BigLogicValue) {
        return other | _toBigLogicValue();
      }
      // With the current sealed representations, non-filled invalid operands
      // are always small or big values.
      // coverage:ignore-start
      return _of(_LogicValueEnum.x, width);
      // coverage:ignore-end
    } else if (other is _SmallLogicValue) {
      // _value is 0
      return LogicValue._smallLogicValueOrFilled(
          other._value & ~other._invalid, other._invalid, width);
    } else if (other is _BigLogicValue) {
      // _value is 0
      return LogicValue._bigLogicValueOrFilled(
          other._value & ~other._invalid, other._invalid, width);
    }
    // LogicValue implementations are sealed within this library; all known
    // representations are handled above.
    // coverage:ignore-start
    throw Exception('Unhandled scenario.');
    // coverage:ignore-end
  }

  @override
  LogicValue _xor2(LogicValue other) {
    if (other is _FilledLogicValue) {
      if (!isValid || !other.isValid) {
        return _of(_LogicValueEnum.x, width);
      }
      return ((_value == _LogicValueEnum.one) ^
              (other._value == _LogicValueEnum.one))
          ? _of(_LogicValueEnum.one, width)
          : _of(_LogicValueEnum.zero, width);
    } else if (!isValid) {
      return _of(_LogicValueEnum.x, width);
    } else if (_value == _LogicValueEnum.zero) {
      if (other is _SmallLogicValue) {
        return LogicValue._smallLogicValueOrFilled(
            other._value & ~other._invalid, other._invalid, width);
      } else if (other is _BigLogicValue) {
        return LogicValue._bigLogicValueOrFilled(
            other._value & ~other._invalid, other._invalid, width);
      }
    } else if (_value == _LogicValueEnum.one) {
      if (other is _SmallLogicValue) {
        return LogicValue._smallLogicValueOrFilled(
            ~other._value & other._mask & ~other._invalid,
            other._invalid,
            width);
      } else if (other is _BigLogicValue) {
        return LogicValue._bigLogicValueOrFilled(
            ~other._value & other._mask & ~other._invalid,
            other._invalid,
            width);
      }
    }
    // LogicValue implementations are sealed within this library; all known
    // representations are handled above.
    // coverage:ignore-start
    throw Exception('Unhandled scenario.');
    // coverage:ignore-end
  }

  @override
  LogicValue _triState2(LogicValue other) {
    if (other is _FilledLogicValue) {
      if (this == other) {
        return this;
      } else if (_value == _LogicValueEnum.z) {
        return other;
      } else if (other._value == _LogicValueEnum.z) {
        return this;
      } else {
        return _of(_LogicValueEnum.x, width);
      }
    } else if (_value == _LogicValueEnum.z) {
      return other;
    } else if (_value == _LogicValueEnum.x) {
      return this;
    } else if (_value == _LogicValueEnum.zero) {
      if (other is _SmallLogicValue) {
        return LogicValue._smallLogicValueOrFilled(
            0, (other._value ^ other._invalid) & other._mask, width);
      } else if (other is _BigLogicValue) {
        return LogicValue._bigLogicValueOrFilled(
            BigInt.zero, (other._value ^ other._invalid) & other._mask, width);
      }
    } else if (_value == _LogicValueEnum.one) {
      if (other is _SmallLogicValue) {
        return LogicValue._smallLogicValueOrFilled(
            other._value, ~other._value & other._mask, width);
      } else if (other is _BigLogicValue) {
        return LogicValue._bigLogicValueOrFilled(
            other._value, ~other._value & other._mask, width);
      }
    }
    // LogicValue implementations are sealed within this library; all known
    // representations are handled above.
    // coverage:ignore-start
    throw Exception('Unhandled scenario.');
    // coverage:ignore-end
  }

  @override
  LogicValue and() => !isValid
      ? LogicValue.x
      : _value == _LogicValueEnum.one
          ? LogicValue.one
          : LogicValue.zero;

  @override
  LogicValue or() => and();

  @override
  LogicValue xor() => !isValid
      ? LogicValue.x
      : _value == _LogicValueEnum.zero
          ? LogicValue.zero
          : width.isOdd
              ? LogicValue.one
              : LogicValue.zero;

  @override
  LogicValue _shiftLeft(int shamt) {
    if (_value == _LogicValueEnum.zero) {
      return this;
    }

    return [
      getRange(0, width - shamt),
      _of(_LogicValueEnum.zero, shamt),
    ].concat();
  }

  @override
  LogicValue _shiftRight(int shamt) {
    if (_value == _LogicValueEnum.zero) {
      return this;
    }

    return [
      _of(_LogicValueEnum.zero, shamt),
      _getRange(shamt, width),
    ].concat();
  }

  @override
  LogicValue _shiftArithmeticRight(int shamt) =>
      // every bit is the same, so shifting in the sign bit changes nothing
      this;

  @override
  BigInt get _bigIntInvalid =>
      (_value == _LogicValueEnum.z || _value == _LogicValueEnum.x)
          ? _BigLogicValue._maskOfWidth(width)
          : BigInt.zero;

  @override
  BigInt get _bigIntValue =>
      (_value == _LogicValueEnum.one || _value == _LogicValueEnum.z)
          ? _BigLogicValue._maskOfWidth(width)
          : BigInt.zero;

  @override
  int get _intInvalid =>
      (_value == _LogicValueEnum.z || _value == _LogicValueEnum.x)
          ? _SmallLogicValue._maskOfWidth(width)
          : 0;

  @override
  int get _intValue =>
      (_value == _LogicValueEnum.one || _value == _LogicValueEnum.z)
          ? _SmallLogicValue._maskOfWidth(width)
          : 0;

  @override
  bool get isZero => _value == _LogicValueEnum.zero;
}
