// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// synchronous_propagator_test.dart
// Tests for synchronous propagation utilities.
//
// 2026 December 29
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/src/utilities/synchronous_propagator.dart';
import 'package:test/test.dart';

void main() {
  late SynchronousPropagator<int> propagator;
  late List<String> calls;

  setUp(() {
    propagator = SynchronousPropagator<int>();
    calls = [];
  });

  void Function(int) record(String name) => (event) => calls.add('$name$event');

  test('listener added while emitting is notified of the same event', () {
    propagator.emitter.listen((event) {
      calls.add('a$event');
      if (event == 1) {
        propagator.emitter.listen(record('late'));
      }
    });
    propagator.emitter.listen(record('b'));

    propagator
      ..add(1)
      ..add(2);

    expect(calls, ['a1', 'b1', 'late1', 'a2', 'b2', 'late2']);
  });

  test('listener cancelled while emitting is no longer notified', () {
    late final SynchronousSubscription<int> later;
    propagator.emitter.listen((event) {
      calls.add('a$event');
      later.cancel();
    });
    later = propagator.emitter.listen(record('b'));
    propagator.emitter.listen(record('c'));

    propagator
      ..add(1)
      ..add(2);

    expect(calls, ['a1', 'c1', 'a2', 'c2']);
    expect(later.isActive, isFalse);
  });

  test('listener cancelling itself does not stop later listeners', () {
    late final SynchronousSubscription<int> once;
    once = propagator.emitter.listen((event) {
      calls.add('once$event');
      once.cancel();
    });
    propagator.emitter.listen(record('b'));

    propagator
      ..add(1)
      ..add(2);

    expect(calls, ['once1', 'b1', 'b2']);
  });

  test('cancelling during a nested emit keeps the outer emit in step', () {
    late final SynchronousSubscription<int> first;
    first = propagator.emitter.listen((event) {
      calls.add('a$event');
      if (event == 1) {
        first.cancel();
        propagator.add(2);
      }
    });
    propagator.emitter.listen(record('b'));
    propagator.emitter.listen(record('c'));

    propagator.add(1);

    expect(calls, ['a1', 'b2', 'c2', 'b1', 'c1']);
    expect(propagator.emitter.isEmitting, isFalse);
  });

  test('adopted listeners are notified in order and can still be cancelled',
      () {
    final other = SynchronousPropagator<int>();
    propagator.emitter.listen(record('a'));
    final moved = other.emitter.listen(record('b'));
    other.emitter.listen(record('c'));

    propagator.emitter.adopt(other.emitter);
    other.add(0);
    propagator.add(1);
    expect(calls, ['a1', 'b1', 'c1']);

    moved.cancel();
    propagator.add(2);
    expect(calls, ['a1', 'b1', 'c1', 'a2', 'c2']);
    expect(other.emitter.hasListeners, isFalse);
  });

  test('a listener added by the only listener is notified of the same event',
      () {
    propagator.emitter.listen((event) {
      calls.add('a$event');
      if (event == 1) {
        propagator.emitter.listen(record('late'));
      }
    });

    propagator
      ..add(1)
      ..add(2);

    expect(calls, ['a1', 'late1', 'a2', 'late2']);
  });

  test('the only listener cancelling itself leaves nothing listening', () {
    late final SynchronousSubscription<int> once;
    once = propagator.emitter.listen((event) {
      calls.add('once$event');
      once.cancel();
    });

    propagator
      ..add(1)
      ..add(2);

    expect(calls, ['once1']);
    expect(propagator.emitter.hasListeners, isFalse);
  });

  test('a rebound listener is notified in its original position', () {
    propagator.emitter.listen(record('a'));
    final middle = propagator.emitter.listen(record('b'));
    propagator.emitter.listen(record('c'));
    final alone = SynchronousPropagator<int>();
    final only = alone.emitter.listen(record('x'));

    middle.rebind(record('B'));
    only.rebind(record('X'));
    propagator.add(1);
    alone.add(2);

    expect(calls, ['a1', 'B1', 'c1', 'X2']);
  });

  group('SynchronousPropagator', () {
    test('reports active emission and rejects reentrant adds when configured',
        () {
      final propagator = SynchronousPropagator<int>()..throwOnReentrance = true;
      final seen = <int>[];

      propagator.emitter.listen((value) {
        seen.add(value);
        expect(propagator.emitter.isEmitting, isTrue);
        expect(() => propagator.add(value + 1), throwsException);
      });

      expect(propagator.emitter.isEmitting, isFalse);
      propagator.add(1);
      expect(propagator.emitter.isEmitting, isFalse);
      expect(seen, [1]);
    });

    test('can adopt listeners and cancel subscriptions idempotently', () {
      final first = SynchronousPropagator<int>();
      final second = SynchronousPropagator<int>();
      final seen = <int>[];

      final subscription = second.emitter.listen(seen.add);
      first.emitter.adopt(second.emitter);

      second.add(1);
      expect(seen, isEmpty);

      first.add(2);
      expect(seen, [2]);

      subscription
        ..cancel()
        ..cancel();
      first.add(3);
      expect(seen, [2]);
    });
  });
}
