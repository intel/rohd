// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// signal_occurrence_test.dart
// Unit tests for SignalOccurrence type metadata and derived properties.
//
// 2026 July 17
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd_hierarchy/rohd_hierarchy.dart';
import 'package:test/test.dart';

void main() {
  group('SignalOccurrence derived properties', () {
    test('plain internal signal has scalar defaults', () {
      final signal = SignalOccurrence(name: 'net', width: 8);

      expect(signal.isStruct, isFalse);
      expect(signal.isArray, isFalse);
      expect(signal.typeName, isNull);
      expect(signal.structFields, isEmpty);
      expect(signal.arrayDims, isNull);
      expect(signal.arrayElementWidth, isNull);
      expect(signal.subFieldDescriptors, isEmpty);
      expect(signal.path(), 'net');
      expect(signal.isPort, isFalse);
      expect(signal.isInput, isFalse);
      expect(signal.isOutput, isFalse);
      expect(signal.isInout, isFalse);
      expect(signal.toString(), 'net (width=8)');
    });

    test(
      'port direction predicates and display text are derived correctly',
      () {
        final input = SignalOccurrence(name: 'a', width: 1, direction: 'input');
        final output = SignalOccurrence(
          name: 'y',
          width: 1,
          direction: 'output',
        );
        final inout = SignalOccurrence(
          name: 'pad',
          width: 1,
          direction: 'inout',
        );

        expect(input.isInput, isTrue);
        expect(output.isOutput, isTrue);
        expect(inout.isInout, isTrue);
        expect(inout.toString(), 'pad (width=1, inout)');
      },
    );
  });

  group('SignalOccurrence struct metadata', () {
    test('exposes struct metadata and derives field descriptors', () {
      final signal = SignalOccurrence(
        name: 'packet',
        width: 8,
        logicType: {
          'typeName': 'Packet',
          'fields': [
            {
              'name': 'payload',
              'width': 4,
              'bits': [0, 1, 2, 3],
            },
            {
              'name': 'valid',
              'width': 1,
              'bits': [7],
            },
          ],
        },
      );

      expect(signal.isStruct, isTrue);
      expect(signal.isArray, isFalse);
      expect(signal.typeName, 'Packet');
      expect(signal.structFields, hasLength(2));

      final descriptors = signal.subFieldDescriptors;
      expect(descriptors, hasLength(2));
      expect(descriptors[0].expectedName, 'packet_payload');
      expect(descriptors[0].fieldLabel, 'payload');
      expect(descriptors[0].width, 4);
      expect(descriptors[0].startBit, 0);
      expect(descriptors[0].subLogicType, isNull);
      expect(descriptors[1].expectedName, 'packet_valid');
      expect(descriptors[1].startBit, 7);
    });

    test('uses sensible field defaults when metadata is incomplete', () {
      final descriptors = SignalOccurrence.subFieldDescriptorsForType({
        'fields': [
          {'bits': <int>[]},
        ],
      }, 'value');

      expect(descriptors.single.expectedName, 'value_?');
      expect(descriptors.single.fieldLabel, '?');
      expect(descriptors.single.width, 1);
      expect(descriptors.single.startBit, 0);
    });
  });

  group('SignalOccurrence array metadata', () {
    test('derives multidimensional array field descriptors', () {
      final signal = SignalOccurrence(
        name: 'matrix',
        width: 12,
        logicType: {
          'arrayDims': [2, 3],
          'elementWidth': 2,
        },
      );

      expect(signal.isStruct, isFalse);
      expect(signal.isArray, isTrue);
      expect(signal.arrayDims, [2, 3]);
      expect(signal.arrayElementWidth, 2);

      final descriptors = signal.subFieldDescriptors;
      expect(descriptors, hasLength(2));
      expect(descriptors[0].expectedName, 'matrix_0_');
      expect(descriptors[0].fieldLabel, '[0]');
      expect(descriptors[0].width, 6);
      expect(descriptors[0].startBit, 0);
      expect(descriptors[0].subLogicType, {
        'width': 6,
        'arrayDims': [3],
        'elementWidth': 2,
      });
      expect(descriptors[1].expectedName, 'matrix_1_');
      expect(descriptors[1].startBit, 6);
    });

    test('returns no descriptors for empty array dimensions', () {
      final descriptors = SignalOccurrence.subFieldDescriptorsForType({
        'arrayDims': <int>[],
      }, 'empty');

      expect(descriptors, isEmpty);
    });
  });
}
