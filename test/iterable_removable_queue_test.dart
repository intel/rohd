// Copyright (C) 2023-2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// iterable_removable_queue_test.dart
// Tests for `IterableRemovableQueue`.
//
// 2023 April 21
// Author: Max Korbel <max.korbel@intel.com>

import 'package:rohd/src/collections/iterable_removable_queue.dart';
import 'package:test/test.dart';

class LateRemovable {
  bool doRemove = false;
  final int i;
  LateRemovable(this.i);
}

void main() {
  group('iterable removable queue', () {
    const numItems = 100;
    IterableRemovableQueue<int> buildQueue(
        {bool Function(int item)? removeWhere}) {
      final q = IterableRemovableQueue<int>(removeWhere: removeWhere);
      for (var i = 0; i < numItems; i++) {
        q.add(i);
      }
      return q;
    }

    int getCount<T>(IterableRemovableQueue<T> q) {
      var count = 0;
      q.iterate(action: (item) {
        count++;
      });
      return count;
    }

    group('forEach', () {
      test('no removal', () {
        final q = buildQueue();
        expect(getCount(q), numItems);
        expect(q.isEmpty, false);
      });

      test('remove even', () {
        final q = buildQueue(removeWhere: (i) => i.isEven)..iterate();
        expect(getCount(q), numItems / 2);
        expect(q.isEmpty, false);
      });

      test('remove odd', () {
        final q = buildQueue(removeWhere: (i) => i.isOdd)..iterate();
        expect(getCount(q), numItems / 2);
        expect(q.isEmpty, false);
      });

      test('remove all', () {
        final q = buildQueue(removeWhere: (i) => true)..iterate();
        expect(getCount(q), 0);
        expect(q.isEmpty, true);
      });
    });

    // clear
    test('clear', () {
      final q = buildQueue()..clear();
      expect(getCount(q), 0);
      expect(q.isEmpty, true);
    });

    // takeAll
    test('takeAll', () {
      final q1 = buildQueue();
      final q2 = buildQueue();
      q1.takeAll(q2);
      expect(getCount(q1), numItems * 2);
      expect(q2.isEmpty, true);
    });

    test('takeAll transfers into an empty queue and ignores an empty queue',
        () {
      final receiver = IterableRemovableQueue<int>();
      final donor = buildQueue();

      receiver.takeAll(donor);

      expect(receiver.size, numItems);
      expect(donor.isEmpty, isTrue);

      receiver.takeAll(donor);
      expect(receiver.size, numItems);
    });

    test('takeAll from self leaves queue unchanged', () {
      final q = buildQueue();

      q.takeAll(q);

      expect(q.size, numItems);
      expect(getCount(q), numItems);
    });

    test('size', () {
      final q = buildQueue();
      expect(getCount(q), numItems);
      expect(q.size, numItems);
    });

    group('patrol', () {
      test('clears a single removable item before adding', () {
        final removableItems = <int>{};
        final q = IterableRemovableQueue<int>(
          removeWhere: removableItems.contains,
        )..add(1);

        removableItems.add(1);
        q.add(2);

        expect(q.size, 1);
        q.iterate(action: expectAsync1((item) => expect(item, 2)));
      });

      test('clears the final patrol item after removing earlier items', () {
        final removableItems = <int>{};
        final q = IterableRemovableQueue<int>(
          removeWhere: removableItems.contains,
        )
          ..add(1)
          ..add(2);

        removableItems.addAll([1, 2]);
        q.add(3);

        expect(q.size, 1);
        q.iterate(action: expectAsync1((item) => expect(item, 3)));
      });

      test('patrol removes even when added', () {
        final q = buildQueue(removeWhere: (i) => i.isEven);
        expect(q.size, numItems / 2);
        expect(q.isEmpty, false);
      });

      test('patrol removes later when status changes', () {
        final q = IterableRemovableQueue<LateRemovable>(
          removeWhere: (item) => item.doRemove,
        );
        final items = <LateRemovable>[];
        for (var i = 0; i < numItems; i++) {
          final item = LateRemovable(i);
          items.add(item);
          q.add(item);
        }

        q.iterate();

        expect(getCount(q), numItems);
        expect(q.isEmpty, false);
        expect(q.size, numItems);

        // Now change the status of all items to be removed.
        for (final item in items) {
          if (item.i % 3 == 0) {
            item.doRemove = true;
          }
        }

        // now add more, and make sure patrol is removing things too
        for (var i = numItems; i < numItems * 2; i++) {
          final item = LateRemovable(i);
          items.add(item);
          q.add(item);
        }

        expect(q.size, lessThan(numItems + numItems * 0.75));

        q.iterate();

        expect(q.isEmpty, false);
        expect(q.size, numItems + 2 * numItems ~/ 3);
      });

      test('never iterated but adds', () {
        final q = IterableRemovableQueue<LateRemovable>(
          removeWhere: (item) => item.doRemove,
        );

        var biggestQueueSize = 0;

        // keep a bunch in queue permanently
        final keepItems = <LateRemovable>[];
        for (var i = 0; i < 35; i++) {
          final item = LateRemovable(i);
          keepItems.add(item);
          q.add(item);
        }

        biggestQueueSize = q.size;

        // for many iterations, add batches of them, then mark them all for
        // removal
        for (var iter = 0; iter < 1000; iter++) {
          final newItems = <LateRemovable>[];
          for (var x = 0; x < 10; x++) {
            final newItem = LateRemovable(x);
            newItems.add(newItem);
            q.add(newItem);

            if (q.size > biggestQueueSize) {
              biggestQueueSize = q.size;
            }
          }

          for (final item in newItems) {
            item.doRemove = true;
          }

          if (q.size > biggestQueueSize) {
            biggestQueueSize = q.size;
          }
        }

        expect(biggestQueueSize, lessThan(100));
      });
    });

    test('iterate removes changed items and processes retained items', () {
      final removableItems = <int>{2};
      final q = IterableRemovableQueue<int>(
        removeWhere: removableItems.contains,
      )
        ..add(1)
        ..add(2)
        ..add(3);
      final visited = <int>[];

      q.iterate(action: visited.add);

      expect(visited, [1, 3]);
      expect(q.size, 2);
    });

    test('iterate clears a single removable item', () {
      final item = LateRemovable(1);
      final q = IterableRemovableQueue<LateRemovable>(
        removeWhere: (item) => item.doRemove,
      )..add(item);

      item.doRemove = true;

      q.iterate(action: (_) => fail('removed item should not be visited'));

      expect(q.isEmpty, isTrue);
      expect(q.size, 0);
    });

    test('iterate removes first, middle, and last items', () {
      final items = List.generate(5, (i) => LateRemovable(i + 1));
      final q = IterableRemovableQueue<LateRemovable>(
        removeWhere: (item) => item.doRemove,
      );
      items.forEach(q.add);
      for (final item in [items[0], items[2], items[4]]) {
        item.doRemove = true;
      }
      final visited = <int>[];

      q.iterate(action: (item) => visited.add(item.i));

      expect(visited, [2, 4]);
      expect(q.size, 2);

      final retained = <int>[];
      q.iterate(action: (item) => retained.add(item.i));
      expect(retained, [2, 4]);
    });
  });
}
