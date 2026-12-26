// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// fst_waveform_query.dart
// Live, bounded-memory queries over FST writer output.
//
// 2026 October 16
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/src/fst/fst_block_reader.dart';
import 'package:rohd/src/fst/fst_writer.dart';

/// Queries an [FstWriter]'s flushed blocks and unflushed hot buffer.
///
/// This provider does not own the writer. It may be used while simulation is
/// running, after [FstWriter.flushBlock] has moved historical changes to disk,
/// or after the writer has finished.
class FstWaveformQuery {
  /// Creates a query provider for a writer whose signals have been declared.
  FstWaveformQuery(this.writer)
      : _reader = FstBlockReader(writer.filePath, writer.signalInfoList);

  /// The writer supplying the indexed disk blocks and hot buffer.
  final FstWriter writer;

  final FstBlockReader _reader;

  /// Returns emitted values for [signal] within the inclusive time range.
  ///
  /// Results merge matching flushed blocks with the writer's unflushed changes
  /// and are ordered by timestamp. FST block frames are carry-over
  /// checkpoints, so only encoded signal-chain entries are returned.
  /// If a signal has multiple emitted values at the same timestamp, only its
  /// final value is returned.
  List<FstValueChange> changes(
    FstSignalHandle signal, {
    required int startTime,
    required int endTime,
  }) {
    if (startTime > endTime) {
      throw ArgumentError.value(
        endTime,
        'endTime',
        'must be greater than or equal to startTime',
      );
    }

    final handleIndex = signal.handle - 1;
    _validateHandle(handleIndex);
    final result = <FstValueChange>[];
    for (final block in writer.blockIndex) {
      if (block.endTime < startTime || block.startTime > endTime) {
        continue;
      }
      result.addAll(
        _reader.readBlock(
              block,
              handleIndices: {handleIndex},
              startTime: startTime,
              endTime: endTime,
              includeFrame: false,
            )[handleIndex] ??
            const [],
      );
    }
    result.addAll(
      writer
          .queryHotBuffer(handleIndex, startTime, endTime)
          .map((change) => FstValueChange(change.time, change.value)),
    );

    final ordered = [
      for (var index = 0; index < result.length; index++)
        (index, result[index]),
    ]..sort((a, b) {
        final timeCmp = a.$2.time.compareTo(b.$2.time);
        return timeCmp != 0 ? timeCmp : a.$1.compareTo(b.$1);
      });

    final coalesced = <FstValueChange>[];
    for (final entry in ordered) {
      final change = entry.$2;
      if (coalesced.isNotEmpty && coalesced.last.time == change.time) {
        coalesced[coalesced.length - 1] = change;
      } else {
        coalesced.add(change);
      }
    }
    return coalesced;
  }

  /// Returns the value of every signal at or immediately before [time],
  /// indexed by handle index (0-based), as [valueAt] would return for each.
  ///
  /// Reads at most one flushed block, so a snapshot of every signal costs
  /// about as much as one [valueAt].
  List<String?> valuesAt(int time) {
    final values = List<String?>.filled(writer.signalCount, null);

    final blocks = writer.blockIndex;
    for (var index = blocks.length - 1; index >= 0; index--) {
      final block = blocks[index];
      if (block.startTime > time) {
        continue;
      }
      values.setAll(0, _reader.readBlockFrame(block));
      final blockChanges =
          _reader.readBlock(block, endTime: time, includeFrame: false);
      for (final MapEntry(key: handleIndex, value: changes)
          in blockChanges.entries) {
        if (changes.isNotEmpty) {
          values[handleIndex] = changes.last.value;
        }
      }
      break;
    }

    // Unflushed changes are newer than every flushed block.
    for (var handleIndex = 0; handleIndex < values.length; handleIndex++) {
      final hotChanges = writer.queryHotBuffer(handleIndex, 0, time);
      if (hotChanges.isNotEmpty) {
        values[handleIndex] = hotChanges.last.value;
      }
    }
    return values;
  }

  /// Returns [signal]'s value at or immediately before [time].
  ///
  /// Returns `null` when the writer has not emitted a value for [signal].
  String? valueAt(FstSignalHandle signal, int time) {
    final handleIndex = signal.handle - 1;
    _validateHandle(handleIndex);

    final hotChanges = writer.queryHotBuffer(handleIndex, 0, time);
    if (hotChanges.isNotEmpty) {
      return hotChanges.last.value;
    }

    final blocks = writer.blockIndex;
    for (var index = blocks.length - 1; index >= 0; index--) {
      final block = blocks[index];
      if (block.startTime > time) {
        continue;
      }
      final changes = _reader.readBlock(
        block,
        handleIndices: {handleIndex},
        endTime: time,
      )[handleIndex];
      if (changes != null && changes.isNotEmpty) {
        return changes.last.value;
      }
      return _reader.readBlockFrame(block)[handleIndex];
    }
    return null;
  }

  void _validateHandle(int handleIndex) {
    if (handleIndex < 0 || handleIndex >= writer.signalCount) {
      throw RangeError.index(handleIndex, writer.signalInfoList, 'signal');
    }
  }
}
