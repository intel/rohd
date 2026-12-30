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
  final Map<E, EpochSetEntry<E>> _entries = HashMap<E, EpochSetEntry<E>>();

  /// An entry is in the set only if its epoch matches this one.
  int _epoch = 1;

  int _length = 0;

  /// The entry for [value], which can add it to this set without looking it up
  /// each time.
  ///
  /// This does not add [value] to the set.
  EpochSetEntry<E> entryFor(E value) =>
      _entries[value] ??= EpochSetEntry._(this, value);

  @override
  bool add(E value) => entryFor(value).add();

  @override
  bool contains(Object? element) => _entries[element]?._epoch == _epoch;

  @override
  E? lookup(Object? element) {
    final entry = _entries[element];
    return entry?._epoch == _epoch ? entry!.element : null;
  }

  @override
  bool remove(Object? value) {
    final entry = _entries[value];
    if (entry?._epoch != _epoch) {
      return false;
    }
    entry!._epoch = 0;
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
      .where((entry) => entry._epoch == _epoch)
      .map((entry) => entry.element)
      .iterator;

  @override
  Set<E> toSet() => HashSet<E>()..addAll(this);
}

/// An element which is, or has been, in an [EpochSet].
@internal
class EpochSetEntry<E> {
  /// The set which this is an entry of.
  final EpochSet<E> set;

  /// The element which this adds to [set].
  final E element;

  /// The epoch of [set] in which this was last added.
  int _epoch = 0;

  EpochSetEntry._(this.set, this.element);

  /// Adds [element] to [set], returning whether it was not already in it.
  bool add() {
    final epoch = set._epoch;
    if (_epoch == epoch) {
      return false;
    }
    _epoch = epoch;
    set._length++;
    return true;
  }
}
