// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// hierarchy_occurrence_test.dart
// Unit tests for HierarchyOccurrence derived helpers.
//
// 2026 July 17
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd_hierarchy/rohd_hierarchy.dart';
import 'package:test/test.dart';

void main() {
  group('HierarchyOccurrence helpers', () {
    test('classifies primitives from definition or explicit flag', () {
      expect(HierarchyOccurrence.isPrimitiveType(r'$mux'), isTrue);
      expect(HierarchyOccurrence.isPrimitiveType('FlipFlop'), isFalse);
      expect(
        HierarchyOccurrence(name: 'gate', definition: r'$and').isPrimitiveCell,
        isTrue,
      );
      expect(
        HierarchyOccurrence(name: 'hidden', isPrimitive: true).isPrimitiveCell,
        isTrue,
      );
      expect(HierarchyOccurrence(name: 'user').isPrimitiveCell, isFalse);
    });

    test('filters ports and recursively counts signals', () {
      final child = HierarchyOccurrence(
        name: 'child',
        signals: [
          SignalOccurrence(name: 'derived', width: 1, isComputed: true),
        ],
      );
      final root = HierarchyOccurrence(
        name: 'top',
        signals: [
          SignalOccurrence(name: 'a', width: 1, direction: 'input'),
          SignalOccurrence(name: 'y', width: 1, direction: 'output'),
          SignalOccurrence(name: 'pad', width: 1, direction: 'inout'),
          SignalOccurrence(name: 'net', width: 1),
        ],
        children: [child],
      );

      expect(root.inputs.map((s) => s.name), ['a']);
      expect(root.outputs.map((s) => s.name), ['y']);
      expect(root.inouts.map((s) => s.name), ['pad']);
      expect(root.ports.map((s) => s.name), ['a', 'y', 'pad']);
      expect(root.depthFirstSignals().map((s) => s.name), [
        'a',
        'y',
        'pad',
        'net',
        'derived',
      ]);
      expect(root.signalCount, 5);
      expect(root.computedSignalCount, 1);
    });

    test('finds emitted struct sub-fields and preserves missing fields', () {
      final parent = SignalOccurrence(
        name: 'packet',
        width: 3,
        logicType: {
          'fields': [
            {
              'name': 'payload',
              'width': 2,
              'bits': [0, 1],
            },
            {
              'name': 'valid',
              'width': 1,
              'bits': [2],
            },
          ],
        },
      );
      final emittedPayload = SignalOccurrence(name: 'packet_payload', width: 2);
      final occurrence = HierarchyOccurrence(
        name: 'top',
        signals: [parent, emittedPayload],
      );

      final fields = occurrence.findSubFieldSignals(parent);

      expect(fields, hasLength(2));
      expect(fields[0].signal, same(emittedPayload));
      expect(fields[0].fieldLabel, 'payload');
      expect(fields[0].width, 2);
      expect(fields[0].startBit, 0);
      expect(fields[1].signal, isNull);
      expect(fields[1].fieldLabel, 'valid');
      expect(fields[1].startBit, 2);
      expect(
        occurrence.findSubFieldSignals(
          SignalOccurrence(name: 'plain', width: 1),
        ),
        isEmpty,
      );
    });
  });
}
