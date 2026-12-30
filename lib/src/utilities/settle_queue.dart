// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// settle_queue.dart
// Defers evaluation until a batch of signal changes has propagated.
//
// 2026 December 29
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:collection';

import 'package:meta/meta.dart';

/// Something whose evaluation can wait until its inputs stop changing.
@internal
abstract interface class Deferrable {
  /// Performs the pending evaluation.
  void evaluateDeferred();

  /// Forgets the pending evaluation without performing it.
  void cancelDeferred();
}

/// Holds back evaluations while signal changes are propagating, so that a
/// block with many changed inputs is evaluated once for all of them.
///
/// Every [hold] must be matched by a [release], or by an [abandon] if an
/// error is propagating. Pending evaluations run, in the order they were
/// scheduled, when the outermost hold is released.
@internal
abstract final class SettleQueue {
  static int _holds = 0;

  static final Queue<Deferrable> _pending = ListQueue<Deferrable>();

  /// Identifies the current (or most recent) drain of the queue.
  static int get drain => _drain;
  static int _drain = 0;

  /// Defers evaluations until the matching [release].
  static void hold() => _holds++;

  /// Whether the queue is being held, as it is while a change propagates.
  static bool get isHeld => _holds != 0;

  /// Ends a [hold], running pending evaluations if it was the outermost one.
  static void release() {
    if (--_holds == 0 && _pending.isNotEmpty) {
      _run();
    }
  }

  /// Ends a [hold] after a failure, discarding pending evaluations if it was
  /// the outermost one.
  static void abandon() {
    if (--_holds == 0) {
      for (final pending in _pending) {
        pending.cancelDeferred();
      }
      _pending.clear();
    }
  }

  /// Adds [evaluation] to the queue, running it immediately if nothing is
  /// held. It must not already be pending.
  static void schedule(Deferrable evaluation) {
    _pending.add(evaluation);
    if (_holds == 0) {
      _run();
    }
  }

  static void _run() {
    _drain++;
    hold();
    var completed = false;
    try {
      while (_pending.isNotEmpty) {
        _pending.removeFirst().evaluateDeferred();
      }
      completed = true;
    } finally {
      // the queue is empty on success, so releasing does not run it again
      completed ? release() : abandon();
    }
  }
}
