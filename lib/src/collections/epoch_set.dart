// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// epoch_set.dart
// A set which is cheap to repeatedly clear and refill.
//
// 2026 December 28
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:collection';

import 'package:meta/meta.dart';

/// A [Set] with a constant-time [clear] which keeps its storage, for sets that
/// are repeatedly cleared and refilled with mostly the same elements.
///
/// Both [HashSet.clear] and [LinkedHashSet.clear] release their storage, so
/// refilling them requires growing and rehashing all over again.
///
/// Elements are retained even after they are cleared or removed, so this is
/// only appropriate when the number of distinct elements is bounded.
@internal
class EpochSet<E> extends SetBase<E> {
  /// Every element ever added, whether or not it is currently in the set.
  final Map<E, _Entry<E>> _entries = HashMap<E, _Entry<E>>();

  /// An entry is in the set only if its epoch matches this one.
  int _epoch = 1;

  int _length = 0;

  @override
  bool add(E value) {
    final entry = _entries[value] ??= _Entry(value);
    if (entry.epoch == _epoch) {
      return false;
    }
    entry.epoch = _epoch;
    _length++;
    return true;
  }

  @override
  bool contains(Object? element) => _entries[element]?.epoch == _epoch;

  @override
  E? lookup(Object? element) {
    final entry = _entries[element];
    return entry?.epoch == _epoch ? entry!.element : null;
  }

  @override
  bool remove(Object? value) {
    final entry = _entries[value];
    if (entry?.epoch != _epoch) {
      return false;
    }
    entry!.epoch = 0;
    _length--;
    return true;
  }

  @override
  void clear() {
    _epoch++;
    _length = 0;
  }

  @override
  int get length => _length;

  @override
  Iterator<E> get iterator => _entries.values
      .where((entry) => entry.epoch == _epoch)
      .map((entry) => entry.element)
      .iterator;

  @override
  Set<E> toSet() => HashSet<E>()..addAll(this);
}

class _Entry<E> {
  final E element;

  int epoch = 0;

  _Entry(this.element);
}
