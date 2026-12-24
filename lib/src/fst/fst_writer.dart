// Copyright (C) 2021-2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// fst_writer.dart
// Pure Dart implementation of FST (Fast Signal Trace) binary writer.
//
// Writes FST files compatible with GTKWave, Surfer, and wellen/fst-reader.
// Implements the public FST binary format in pure Dart.
//
// 2026 February
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:meta/meta.dart';
import 'package:rohd/rohd.dart';
import 'package:rohd/src/fst/fst_block_reader.dart';

/// Configuration for the FST writer.
class FstWriterConfig {
  /// Zlib compression level (0-9). Higher = smaller but slower.
  /// Default: 4.
  final int compressionLevel;

  /// Writer version string embedded in the file header.
  final String version;

  /// File type: Verilog, VHDL, or combined.
  final FstFileType fileType;

  /// Default minimum number of value changes to buffer before auto-flushing a
  /// VcData block to disk.
  ///
  /// This keeps normal waveform captures incremental while avoiding frequent
  /// repeated frame snapshots for typical designs.
  static const int defaultMaxChangesPerBlock = 4096;

  /// Default number of buffered value changes per declared signal before an
  /// adaptive block limit auto-flushes.
  ///
  /// Every block stores a frame snapshot of all signals, so a limit that grows
  /// with the signal count keeps frame overhead small for large designs.
  static const int defaultChangesPerSignalPerBlock = 4;

  /// Maximum number of value changes to buffer before auto-flushing
  /// a VcData block to disk. Set to 0 to disable auto-flush and write a
  /// single block at [FstWriter.finish].
  ///
  /// When non-zero, [FstWriter.emitValueChange] automatically calls
  /// [FstWriter.flushBlock] once the buffer reaches the block limit.
  /// This bounds memory usage and makes historical data available on
  /// disk for read-back.
  ///
  /// When omitted, this is [defaultMaxChangesPerBlock] and
  /// [adaptiveBlockSize] is `true`; the writer then uses the larger of this
  /// value and [defaultChangesPerSignalPerBlock] changes per declared signal.
  /// An explicit value is used as the exact limit. See
  /// [FstWriter.blockChangeLimit].
  final int maxChangesPerBlock;

  /// Whether the block limit grows with the number of declared signals.
  ///
  /// This is `true` only when [maxChangesPerBlock] is omitted.
  final bool adaptiveBlockSize;

  /// Creates configuration for the FST writer.
  const FstWriterConfig({
    this.compressionLevel = 4,
    this.version = 'ROHD FST Writer',
    this.fileType = FstFileType.verilog,
    int? maxChangesPerBlock,
  })  : maxChangesPerBlock = maxChangesPerBlock ?? defaultMaxChangesPerBlock,
        adaptiveBlockSize = maxChangesPerBlock == null;
}

/// A handle to a declared signal in the FST file.
///
/// Handles are 1-based (matching VST convention). Index 0 is unused.
class FstSignalHandle {
  /// The 1-based handle value.
  final int handle;

  /// Creates a signal handle from a 1-based handle value.
  const FstSignalHandle(this.handle);
}

/// Metadata about a flushed VcData block in the FST file.
///
/// Each entry in [FstWriter.blockIndex] represents a block that has been
/// written to disk and can be read back independently for on-demand
/// signal queries without loading the entire file into memory.
class FstBlockIndex {
  /// File offset of the block_type byte in the FST file.
  final int fileOffset;

  /// Section length (the section_length field from the block header). The full
  /// block occupies bytes [fileOffset .. fileOffset + 1 + sectionLength).
  final int sectionLength;

  /// First timestamp in this block.
  final int startTime;

  /// Last timestamp in this block.
  final int endTime;

  /// Creates a block index entry.
  const FstBlockIndex({
    required this.fileOffset,
    required this.sectionLength,
    required this.startTime,
    required this.endTime,
  });
}

/// Public metadata about a declared signal in the FST writer.
class FstSignalInfo {
  /// Signal name.
  final String name;

  /// Bit width (number of bits for digital signals, 8 for real).
  final int width;

  /// Whether this is a real-valued (f64) signal.
  final bool isReal;

  /// Creates signal info.
  const FstSignalInfo({
    required this.name,
    required this.width,
    required this.isReal,
  });
}

/// Internal: information about a declared signal.
class _SignalDecl {
  final String name;
  final int width;
  final FstVarType varType;
  final FstVarDirection direction;
  final bool isReal;

  _SignalDecl({
    required this.name,
    required this.width,
    required this.varType,
    required this.direction,
    this.isReal = false,
  });

  /// The geometry file_format value for this signal.
  int get geometryValue {
    if (isReal) {
      return 0;
    }
    return width; // 1 for 1-bit, N for N-bit
  }

  /// The number of bytes this signal occupies in the frame section.
  int get frameLength {
    if (isReal) {
      return 8;
    }
    return width; // 1 byte per bit for character-encoded values
  }
}

/// Internal: a growable byte buffer holding one signal's encoded value
/// changes for the current block.
class _SignalChanges {
  Uint8List bytes = Uint8List(16);
  int length = 0;

  /// The block time index of the last change, from which the next change's
  /// time delta is measured.
  int lastTimeIndex = 0;

  void _reserve(int count) {
    if (length + count > bytes.length) {
      var capacity = bytes.length * 2;
      while (capacity < length + count) {
        capacity *= 2;
      }
      bytes = Uint8List(capacity)..setRange(0, length, bytes);
    }
  }

  void addByte(int byte) {
    _reserve(1);
    bytes[length++] = byte;
  }

  void addVarint(int value) {
    _reserve(10);
    var v = value;
    while (v > 0x7F) {
      bytes[length++] = (v & 0x7F) | 0x80;
      v >>= 7;
    }
    bytes[length++] = v;
  }

  void clear() {
    length = 0;
    lastTimeIndex = 0;
  }
}

/// Internal: an entry in the hierarchy being built.
sealed class _HierarchyEntry {}

class _ScopeEntry extends _HierarchyEntry {
  final FstScopeType type;
  final String name;
  final String component;
  _ScopeEntry(this.type, this.name, {this.component = ''});
}

class _UpScopeEntry extends _HierarchyEntry {}

class _VarEntry extends _HierarchyEntry {
  final FstVarType varType;
  final FstVarDirection direction;
  final String name;
  final int width;
  final int handle; // 1-based
  final bool isAlias;
  _VarEntry(this.varType, this.direction, this.name, this.width, this.handle,
      {this.isAlias = false});
}

/// Pure Dart writer for the FST (Fast Signal Trace) binary format.
///
/// Usage:
/// ```dart
/// final writer = FstWriter('output.fst');
/// writer.pushScope('top');
/// final clk = writer.declareSignal('clk', 1);
/// final data = writer.declareSignal('data', 8);
/// writer.popScope();
/// writer.writeHeader();
///
/// writer.emitValueChange(0, clk, '0');
/// writer.emitValueChange(0, data, '00000000');
/// writer.emitValueChange(5, clk, '1');
/// writer.emitValueChange(10, clk, '0');
///
/// writer.finish();
/// ```
class FstWriter {
  /// The output file path.
  final String filePath;

  /// Writer configuration.
  final FstWriterConfig config;

  /// Signed base-10 exponent in seconds written into the FST header.
  final int timescaleExponent;

  /// All declared signals (0-indexed).
  final List<_SignalDecl> _signals = [];

  /// Hierarchy entries in declaration order.
  final List<_HierarchyEntry> _hierEntries = [];

  /// Scope counts for header.
  int _scopeCount = 0;

  /// Variable counts for header (including aliases).
  int _varCount = 0;

  /// Each signal's encoded value changes in the current block, created when
  /// the signal first changes.
  late List<_SignalChanges?> _signalChanges;

  /// Indices of the signals with changes in the current block.
  final List<int> _changedSignals = [];

  /// The distinct timestamps of the current block, in increasing order.
  final List<int> _blockTimes = [];

  /// The number of value changes in the current block.
  int _blockChangeCount = 0;

  /// The start time of the simulation.
  int _startTime = 0;

  /// The end time of the simulation.
  int _endTime = 0;

  /// Whether the header has been written yet.
  bool _headerWritten = false;

  /// The output file random access handle.
  late final RandomAccessFile _file;

  /// Current value of each signal (tracks latest emitted value).
  /// Initialized in [writeHeader].
  late List<String> _currentValues;

  /// Byte offset of each signal's value within a frame.
  late List<int> _frameOffsets;

  /// Frame bytes holding the latest value of each signal.
  ///
  /// Updated in place by [emitValueChange] so that flushing a block copies
  /// the frame instead of rebuilding it from every signal's value.
  late Uint8List _currentFrame;

  /// A [ByteData] view of [_currentFrame] for real-valued signals.
  late ByteData _currentFrameData;

  /// Frame bytes holding each signal's value before the next block.
  /// Updated after each [flushBlock] call.
  late Uint8List _nextFrame;

  late int _blockChangeLimit;

  /// The number of buffered value changes that triggers an automatic
  /// [flushBlock], or 0 when auto-flush is disabled.
  ///
  /// Determined by [config] and the declared signals when [writeHeader] is
  /// called.
  int get blockChangeLimit => _blockChangeLimit;

  /// Index of flushed VcData blocks for read-back.
  final List<FstBlockIndex> _blockIndex = [];

  /// Number of VcData blocks written so far.
  int _vcSectionCount = 0;

  /// Creates an FST writer that will write to [filePath].
  FstWriter(
    this.filePath, {
    this.config = const FstWriterConfig(),
    this.timescaleExponent = -12,
  }) {
    if (timescaleExponent < -128 || timescaleExponent > 127) {
      throw ArgumentError.value(
        timescaleExponent,
        'timescaleExponent',
        'must fit in a signed 8-bit FST header field',
      );
    }
    final file = File(filePath)..createSync(recursive: true);
    _file = file.openSync(mode: FileMode.write);
  }

  /// Pushes a new scope onto the hierarchy.
  void pushScope(
    String name, {
    FstScopeType type = FstScopeType.module,
    String component = '',
  }) {
    _hierEntries.add(_ScopeEntry(type, name, component: component));
    _scopeCount++;
  }

  /// Pops the current scope.
  void popScope() {
    _hierEntries.add(_UpScopeEntry());
  }

  /// Declares a signal and returns its handle.
  ///
  /// [name] is the signal name. [width] is the bit width (1 for single bit).
  /// Returns an [FstSignalHandle] used for emitting value changes.
  FstSignalHandle declareSignal(
    String name,
    int width, {
    FstVarType varType = FstVarType.wire,
    FstVarDirection direction = FstVarDirection.implicit,
  }) {
    final handle = _signals.length + 1; // 1-based
    final decl = _SignalDecl(
      name: name,
      width: width,
      varType: varType,
      direction: direction,
      isReal: varType == FstVarType.real || varType == FstVarType.realParameter,
    );
    _signals.add(decl);
    _hierEntries.add(_VarEntry(varType, direction, name, width, handle));
    _varCount++;
    return FstSignalHandle(handle);
  }

  /// Declares [name] as another name for the signal of [handle], so that it
  /// shares that signal's value changes.
  FstSignalHandle declareAlias(
    String name,
    FstSignalHandle handle, {
    FstVarDirection direction = FstVarDirection.implicit,
  }) {
    if (_headerWritten) {
      throw StateError('Signals must be declared before writeHeader()');
    }
    final decl = _signals[handle.handle - 1];
    _hierEntries.add(_VarEntry(
        decl.varType, direction, name, decl.width, handle.handle,
        isAlias: true));
    _varCount++;
    return handle;
  }

  /// Writes the FST file header.
  ///
  /// Must be called after all signals are declared and before any value
  /// changes. The header is initially written with placeholder values for
  /// start_time and end_time, which are fixed up during [finish].
  void writeHeader() {
    if (_headerWritten) {
      throw StateError('Header already written');
    }
    _writeHeaderBlock();
    _headerWritten = true;

    // Initialize value tracking for incremental block flushing
    _currentValues = List<String>.generate(_signals.length, (i) {
      final sig = _signals[i];
      return sig.isReal ? '0.0' : 'x' * sig.width;
    });
    var frameLength = 0;
    _frameOffsets = List<int>.generate(_signals.length, (i) {
      final offset = frameLength;
      frameLength += _signals[i].frameLength;
      return offset;
    }, growable: false);
    _currentFrame = Uint8List(frameLength);
    _currentFrameData = ByteData.sublistView(_currentFrame);
    for (var i = 0; i < _signals.length; i++) {
      _storeFrameValue(i, _currentValues[i]);
    }
    _nextFrame = Uint8List.fromList(_currentFrame);
    _signalChanges = List<_SignalChanges?>.filled(_signals.length, null);
    _blockChangeLimit = config.adaptiveBlockSize
        ? math.max(
            config.maxChangesPerBlock,
            FstWriterConfig.defaultChangesPerSignalPerBlock * _signals.length,
          )
        : config.maxChangesPerBlock;
  }

  /// Records a value change for a signal at a given simulation time.
  ///
  /// [time] is the simulation timestamp.
  /// [handle] is the signal handle returned by [declareSignal].
  /// [value] is the new value as a string (e.g., '0', '1', '01010101', 'x').
  ///
  /// Times must not decrease from one change to the next, as in other FST
  /// writers; changes at the same time are kept in the order emitted.
  void emitValueChange(int time, FstSignalHandle handle, String value) {
    if (!_headerWritten) {
      throw StateError('Must call writeHeader() before emitting value changes');
    }
    if (_blockTimes.isEmpty || time > _blockTimes.last) {
      if (time < _lastEmittedTime) {
        throw ArgumentError.value(time, 'time',
            'must not precede the previous change at $_lastEmittedTime');
      }
      _blockTimes.add(time);
    } else if (time < _blockTimes.last) {
      throw ArgumentError.value(time, 'time',
          'must not precede the previous change at ${_blockTimes.last}');
    }
    _lastEmittedTime = time;
    if (_endTime < time) {
      _endTime = time;
    }

    final index = handle.handle - 1;
    final changes = _signalChanges[index] ??= _SignalChanges();
    if (changes.length == 0) {
      _changedSignals.add(index);
    }
    final timeIndex = _blockTimes.length - 1;
    _encodeChange(
        changes, _signals[index], timeIndex - changes.lastTimeIndex, value);
    changes.lastTimeIndex = timeIndex;
    _blockChangeCount++;

    _currentValues[index] = value;
    _storeFrameValue(index, value);

    // Auto-flush if threshold is reached
    if (_blockChangeLimit > 0 && _blockChangeCount >= _blockChangeLimit) {
      flushBlock();
    }
  }

  /// The time of the most recently emitted change, which later changes must
  /// not precede.
  int _lastEmittedTime = 0;

  /// Finalizes the FST file: flushes remaining value changes, writes
  /// geometry and hierarchy blocks, fixes up the header, and closes the file.
  void finish() {
    if (!_headerWritten) {
      writeHeader();
    }

    // Flush any remaining buffered changes as a final VcData block
    flushBlock();

    _writeGeometryBlock();
    _writeHierarchyBlock();
    _fixupHeader();

    _file.closeSync();
  }

  /// Releases resources. Call [finish] first for a valid file.
  void dispose() {
    try {
      _file.closeSync();
    } on FileSystemException {
      // already closed
    }
  }

  /// Flushes buffered value changes to disk as a VcData block.
  ///
  /// After flushing, the changes are cleared from memory and the block
  /// is recorded in [blockIndex] for later read-back. This enables
  /// incremental writing where only recent unflushed changes remain
  /// in memory while historical data lives on disk.
  ///
  /// Does nothing if no changes are buffered.
  void flushBlock() {
    if (_blockChangeCount == 0) {
      return;
    }
    if (!_headerWritten) {
      throw StateError('Must call writeHeader() before flushing blocks');
    }

    final blockStart = _blockTimes.first;
    final blockEnd = _blockTimes.last;

    final blockOffset = _file.positionSync();
    // A frame is the carry-over state before any changes at the block's
    // first timestamp. Those changes must remain in the encoded chains so
    // standard FST readers can observe them.
    _writeVcDataBlock(
      blockStartTime: blockStart,
      blockEndTime: blockEnd,
      frameBytes: _nextFrame,
    );
    final blockEndPos = _file.positionSync();

    // Record block in the index for read-back
    _blockIndex.add(
      FstBlockIndex(
        fileOffset: blockOffset,
        sectionLength: blockEndPos - blockOffset - 1,
        startTime: blockStart,
        endTime: blockEnd,
      ),
    );
    _vcSectionCount++;

    // Update global time range
    if (_vcSectionCount == 1) {
      _startTime = blockStart;
    }
    _endTime = blockEnd;

    // Carry-over state for next block's frame
    _nextFrame.setAll(0, _currentFrame);
    for (final index in _changedSignals) {
      _signalChanges[index]!.clear();
    }
    _changedSignals.clear();
    _blockTimes.clear();
    _blockChangeCount = 0;
  }

  // ─── Public query API for hybrid disk+memory access ───

  /// Index of all flushed VcData blocks.
  ///
  /// Each entry contains the file offset and time range, enabling
  /// the `FstBlockReader` to read specific blocks on demand.
  List<FstBlockIndex> get blockIndex => List.unmodifiable(_blockIndex);

  /// Number of declared signals.
  int get signalCount => _signals.length;

  /// Every declared variable in declaration order, including aliases, with
  /// the 0-based handle index whose value changes it shares.
  @internal
  List<({String name, int width, int handleIndex})> get variables => [
        for (final entry in _hierEntries)
          if (entry is _VarEntry)
            (
              name: entry.name,
              width: entry.width,
              handleIndex: entry.handle - 1
            ),
      ];

  /// Public metadata about each declared signal (indexed by handle-1).
  List<FstSignalInfo> get signalInfoList => _signals
      .map((s) => FstSignalInfo(name: s.name, width: s.width, isReal: s.isReal))
      .toList();

  /// The output file handle for read-back by `FstBlockReader`.
  ///
  /// **Warning**: The caller must not close or modify the file position
  /// without restoring it. The writer uses this same handle for writing.
  RandomAccessFile get file => _file;

  /// Query unflushed value changes for a specific signal handle.
  ///
  /// Returns changes from the hot buffer for signal [handleIndex] (0-based)
  /// within the time range \[startTime, endTime\].
  List<({int time, String value})> queryHotBuffer(
    int handleIndex,
    int startTime,
    int endTime,
  ) {
    final changes = _headerWritten ? _signalChanges[handleIndex] : null;
    if (changes == null || changes.length == 0) {
      return const [];
    }
    final signal = _signals[handleIndex];
    return [
      for (final change in decodeFstSignalChanges(
        Uint8List.sublistView(changes.bytes, 0, changes.length),
        FstSignalInfo(
            name: signal.name, width: signal.width, isReal: signal.isReal),
        _blockTimes,
        startTime: startTime,
        endTime: endTime,
      ))
        (time: change.time, value: change.value),
    ];
  }

  /// Returns the current (latest) value of signal [handleIndex] (0-based).
  String getCurrentValue(int handleIndex) => _currentValues[handleIndex];

  /// Returns the latest known values of all signals (read-only).
  List<String> get currentValues => List.unmodifiable(_currentValues);

  // ─────────────── Header Block ───────────────

  static const int _headerLength = 329;
  static const int _headerVersionMaxLen = 128;
  static const int _headerDateMaxLen = 119;

  /// Writes the FST_BL_HDR block.
  void _writeHeaderBlock() {
    _file.writeByteSync(FstBlockType.header.value);
    _writeU64(_headerLength); // section_length (fixed size)
    _writeU64(_startTime); // start_time (placeholder)
    _writeU64(_endTime); // end_time (placeholder)
    _writeF64LE(math.e); // double endian test
    _writeU64(0); // memory_used_by_writer
    _writeU64(_scopeCount); // scope_count
    _writeU64(_varCount); // var_count
    _writeU64(_signals.length); // max_var_id_code
    _writeU64(1); // vc_section_count (we write one block)
    _file.writeByteSync(timescaleExponent & 0xFF); // timescale_exponent
    _writeFixedString(config.version, _headerVersionMaxLen);
    _writeFixedString(_dateString(), _headerDateMaxLen);
    _file.writeByteSync(config.fileType.value); // file_type
    _writeU64(0); // time_zero
  }

  /// Fixes up the header with actual start/end times and block count.
  void _fixupHeader() {
    final savedPos = _file.positionSync();
    _file.setPositionSync(1 + 8); // skip block_type + section_length
    _writeU64(_startTime);
    _writeU64(_endTime);
    // Fix vc_section_count with actual number of blocks written
    // Layout: block_type(1) + section_length(8) + start_time(8) +
    //   end_time(8) + endian_test(8) + memory_used(8) + scope_count(8) +
    //   var_count(8) + max_var_id(8) = offset 65
    _file.setPositionSync(
      1 + 8 + 8 + 8 + 8 + 8 + 8 + 8 + 8,
    ); // at vc_section_count
    _writeU64(_vcSectionCount);
    _file.setPositionSync(savedPos);
  }

  // ─────────────── Hierarchy Block ───────────────

  static const int _hierTypeScopeBegin = 254;
  static const int _hierTypeUpScope = 255;

  /// Writes the FST_BL_HIER block (zlib/gzip compressed hierarchy).
  void _writeHierarchyBlock() {
    // Build uncompressed hierarchy bytes
    final buf = BytesBuilder(copy: false);
    var handleCount = 0;

    for (final entry in _hierEntries) {
      switch (entry) {
        case _ScopeEntry():
          buf
            ..addByte(_hierTypeScopeBegin)
            ..addByte(entry.type.value)
            ..add(_cString(entry.name))
            ..add(_cString(entry.component));
        case _UpScopeEntry():
          buf.addByte(_hierTypeUpScope);
        case _VarEntry():
          buf
            ..addByte(entry.varType.value)
            ..addByte(entry.direction.value)
            ..add(_cString(entry.name))
            ..add(encodeVarint(entry.width)) // length
            // alias = 0 means "new handle, not an alias"
            ..add(encodeVarint(entry.isAlias ? entry.handle : 0));
          if (!entry.isAlias) {
            handleCount++;
          }
      }
    }

    final uncompressed = buf.toBytes();
    assert(
      handleCount == _signals.length,
      'Handle count mismatch: $handleCount vs ${_signals.length}',
    );

    // Write as FST_BL_HIER (type 4) with gzip compression
    _file.writeByteSync(FstBlockType.hierarchy.value);
    final sectionLengthPos = _file.positionSync();
    _writeU64(0); // placeholder section_length
    _writeU64(uncompressed.length); // uncompressed_length

    // Write a complete gzip member.
    _writeGzipCompressed(uncompressed);

    // Fix section_length
    final endPos = _file.positionSync();
    final sectionLength = endPos - sectionLengthPos;
    _file.setPositionSync(sectionLengthPos);
    _writeU64(sectionLength);
    _file.setPositionSync(endPos);
  }

  // ─────────────── Geometry Block ───────────────

  /// Writes the FST_BL_GEOM block.
  void _writeGeometryBlock() {
    // Build uncompressed geometry: one varint per signal
    final buf = BytesBuilder(copy: false);
    for (final sig in _signals) {
      buf.add(encodeVarint(sig.geometryValue));
    }
    final uncompressed = buf.toBytes();
    final compressed = _zlibCompress(
      uncompressed,
      config.compressionLevel,
      allowRaw: true,
    );

    _file.writeByteSync(FstBlockType.geometry.value);
    final sectionLength = 3 * 8 + compressed.length;
    _writeU64(sectionLength); // section_length
    _writeU64(uncompressed.length); // uncompressed_length
    _writeU64(_signals.length); // max_handle
    _file.writeFromSync(compressed);
  }

  // ─────────────── VcData Block (DynamicAlias2) ───────────────

  /// Writes a single FST_BL_VCDATA_DYN_ALIAS2 block from the value changes
  /// encoded for the current block.
  ///
  /// [blockStartTime] and [blockEndTime] are the time range for this block.
  /// [frameBytes] contains the carry-over value of each signal immediately
  /// before [blockStartTime], encoded as a frame.
  void _writeVcDataBlock({
    required int blockStartTime,
    required int blockEndTime,
    required Uint8List frameBytes,
  }) {
    // Each signal's data is stored uncompressed, with a varint(0) prefix.
    final packedLengths = List<int>.filled(_signals.length, 0);
    var memRequired = 0;
    for (final index in _changedSignals) {
      final length = 1 + _signalChanges[index]!.length;
      packedLengths[index] = length;
      memRequired += length;
    }
    final valueChanges = Uint8List(memRequired);
    var position = 0;
    for (var index = 0; index < _signals.length; index++) {
      if (packedLengths[index] == 0) {
        continue;
      }
      final changes = _signalChanges[index]!;
      valueChanges[position] = 0; // means "uncompressed"
      valueChanges.setRange(
          position + 1, position + 1 + changes.length, changes.bytes);
      position += 1 + changes.length;
    }

    final frameCompressed = _zlibCompress(
      frameBytes,
      config.compressionLevel,
      allowRaw: true,
    );

    // Build the signal offset chain (DynamicAlias2 format)
    final chainBytes = _buildOffsetChain(packedLengths);

    // Build time table bytes
    final timeTableBytes = _buildTimeTableBytes(_blockTimes);

    // Now assemble the VcData block
    _file.writeByteSync(FstBlockType.vcDataDynamicAlias2.value);
    final sectionLengthPos = _file.positionSync();
    _writeU64(0); // placeholder section_length
    _writeU64(blockStartTime); // start_time
    _writeU64(blockEndTime); // end_time
    _writeU64(memRequired); // mem_required_for_traversal

    // Frame section
    _file
      ..writeFromSync(encodeVarint(frameBytes.length)) // unc len
      ..writeFromSync(encodeVarint(frameCompressed.length)) // comp len
      ..writeFromSync(encodeVarint(_signals.length)) // max_handle
      ..writeFromSync(frameCompressed)
      // Value change section
      ..writeFromSync(encodeVarint(_signals.length)) // max_handle
      ..writeByteSync(0x5A) // pack_type = 'Z' (zlib)
      // Per-signal packed data
      ..writeFromSync(valueChanges)
      // Offset chain
      ..writeFromSync(chainBytes);
    _writeU64(chainBytes.length); // chain_compressed_length

    // Write time table
    _file.writeFromSync(timeTableBytes);

    // Fix section_length
    final endPos = _file.positionSync();
    final sectionLength = endPos - sectionLengthPos;
    _file.setPositionSync(sectionLengthPos);
    _writeU64(sectionLength);
    _file.setPositionSync(endPos);
  }

  /// Encodes [value] into [_currentFrame] for signal [index] (0-based).
  ///
  /// Real values are little-endian f64s. Other values use one character byte
  /// per bit, padding missing trailing bits with `x`.
  void _storeFrameValue(int index, String value) {
    final signal = _signals[index];
    final offset = _frameOffsets[index];
    if (signal.isReal) {
      _currentFrameData.setFloat64(
        offset,
        double.tryParse(value) ?? 0.0,
        Endian.little,
      );
      return;
    }

    final width = signal.width;
    final length = math.min(value.length, width);
    for (var i = 0; i < length; i++) {
      _currentFrame[offset + i] = value.codeUnitAt(i);
    }
    _currentFrame.fillRange(offset + length, offset + width, 0x78); // 'x'
  }

  /// Appends a change of [signal] to [value], [timeDelta] block time indices
  /// after its previous change, to [changes].
  ///
  /// One-bit signals use a varint whose bit 0 is 0 for 0/1 values (bit 1 is
  /// the value, bits 2+ the time delta) or 1 for others (bits 1-3 index
  /// `xzhuwl-?`, bits 4+ the time delta). Multi-bit signals use
  /// `varint(timeDelta << 1 | fourState)` followed by packed bits, MSB first,
  /// or one character per bit. Real signals use `varint(timeDelta << 1 | 1)`
  /// followed by a little-endian f64.
  static void _encodeChange(
    _SignalChanges changes,
    _SignalDecl signal,
    int timeDelta,
    String value,
  ) {
    if (signal.isReal) {
      changes.addVarint((timeDelta << 1) | 1);
      final real = ByteData(8)
        ..setFloat64(0, double.tryParse(value) ?? 0.0, Endian.little);
      for (var i = 0; i < 8; i++) {
        changes.addByte(real.getUint8(i));
      }
      return;
    }

    final width = signal.width;
    if (width == 1) {
      const rcvChars = 'xzhuwl-?';
      final ch = value.isNotEmpty ? value.codeUnitAt(value.length - 1) : 0x78;
      if (ch == 0x30 || ch == 0x31) {
        changes.addVarint((timeDelta << 2) | ((ch - 0x30) << 1));
      } else {
        final rcvIdx = rcvChars.indexOf(String.fromCharCode(ch));
        final index = rcvIdx >= 0 ? rcvIdx : 0;
        changes.addVarint((timeDelta << 4) | (index << 1) | 1);
      }
      return;
    }

    var is2State = true;
    for (var i = 0; i < value.length; i++) {
      final code = value.codeUnitAt(i);
      if (code != 0x30 && code != 0x31) {
        is2State = false;
        break;
      }
    }

    if (is2State) {
      changes.addVarint(timeDelta << 1);
      final byteCount = (width + 7) >> 3;
      changes._reserve(byteCount);
      final bytes = changes.bytes;
      final start = changes.length;
      bytes.fillRange(start, start + byteCount, 0);
      final length = math.min(value.length, width);
      for (var i = 0; i < length; i++) {
        if (value.codeUnitAt(i) == 0x31) {
          bytes[start + (i >> 3)] |= 0x80 >> (i & 7);
        }
      }
      changes.length += byteCount;
    } else {
      changes
        ..addVarint((timeDelta << 1) | 1)
        .._reserve(width);
      final bytes = changes.bytes;
      final start = changes.length;
      final length = math.min(value.length, width);
      for (var i = 0; i < length; i++) {
        bytes[start + i] = value.codeUnitAt(i);
      }
      bytes.fillRange(start + length, start + width, 0x78); // 'x'
      changes.length += width;
    }
  }

  /// Builds the offset chain for DynamicAlias2 format.
  ///
  /// The chain encodes the byte offset and presence of each signal's
  /// packed data within the value change section.
  Uint8List _buildOffsetChain(List<int> packedLengths) {
    final buf = BytesBuilder(copy: false);
    var currentOffset = 0; // byte offset within vc section (after pack_type)
    var prevOffset = 0;
    var consecutiveEmpty = 0;

    // Offset 0 is the pack_type byte itself. Signal data starts at offset 1.
    currentOffset = 1; // skip the pack_type byte

    for (final length in packedLengths) {
      if (length == 0) {
        consecutiveEmpty++;
      } else {
        // Flush any consecutive empty signals
        if (consecutiveEmpty > 0) {
          // Write: varint((count << 1) | 0)  — bit0=0 means "zero block"
          buf.add(encodeVarint(consecutiveEmpty << 1));
          consecutiveEmpty = 0;
        }
        // Write positive offset delta (signed varint with bit0=1)
        // In DynamicAlias2: bit0=1 + signed_varint >> 1 > 0 means
        // new incremental offset delta.
        // Encoding: signed_varint((delta << 1) | 1)
        // Reader does: shval = read_variant_i64() >> 1 = delta
        final offsetDelta = currentOffset - prevOffset;
        buf.add(encodeSignedVarint((offsetDelta << 1) | 1));
        prevOffset = currentOffset;
        currentOffset += length;
      }
    }

    // Flush trailing empty signals
    if (consecutiveEmpty > 0) {
      buf.add(encodeVarint(consecutiveEmpty << 1));
    }

    return buf.toBytes();
  }

  /// Builds the time table section (appended at end of VcData block).
  ///
  /// The time table is: compressed delta-encoded timestamps, followed by
  /// 3 u64s: uncompressed_length, compressed_length, num_entries.
  Uint8List _buildTimeTableBytes(List<int> timeTable) {
    // Delta-encode the time table
    final deltaBuf = BytesBuilder(copy: false);
    var prevTime = 0;
    for (final t in timeTable) {
      deltaBuf.add(encodeVarint(t - prevTime));
      prevTime = t;
    }
    final uncompressed = deltaBuf.toBytes();
    final compressed = _zlibCompress(
      uncompressed,
      config.compressionLevel,
      allowRaw: true,
    );

    // Build the full time section: compressed data + 3 u64s
    final result = BytesBuilder(copy: false)
      ..add(compressed)
      ..add(_encodeU64(uncompressed.length))
      ..add(_encodeU64(compressed.length))
      ..add(_encodeU64(timeTable.length));
    return result.toBytes();
  }

  // ─────────────── Low-level I/O helpers ───────────────

  /// Writes a big-endian u64.
  void _writeU64(int value) {
    final bd = ByteData(8)..setUint64(0, value);
    _file.writeFromSync(bd.buffer.asUint8List());
  }

  /// Encodes a big-endian u64 to bytes.
  Uint8List _encodeU64(int value) {
    final bd = ByteData(8)..setUint64(0, value);
    return bd.buffer.asUint8List();
  }

  /// Writes a little-endian f64 (for double endian test).
  void _writeF64LE(double value) {
    final bd = ByteData(8)..setFloat64(0, value, Endian.little);
    _file.writeFromSync(bd.buffer.asUint8List());
  }

  /// Writes a fixed-length NUL-padded string.
  void _writeFixedString(String value, int maxLen) {
    final bytes = utf8.encode(value);
    final len = bytes.length < maxLen ? bytes.length : maxLen - 1;
    _file
      ..writeFromSync(bytes.sublist(0, len))
      // Pad with zeros
      ..writeFromSync(Uint8List(maxLen - len));
  }

  /// Encodes a NUL-terminated string.
  Uint8List _cString(String value) {
    final bytes = utf8.encode(value);
    final result = Uint8List(bytes.length + 1)
      ..setRange(0, bytes.length, bytes);
    // last byte is already 0
    return result;
  }

  /// Encodes an unsigned integer as LEB128 varint.
  static Uint8List encodeVarint(int value) {
    if (value < 0) {
      throw ArgumentError('Value must be non-negative: $value');
    }
    if (value <= 0x7F) {
      return Uint8List.fromList([value]);
    }
    final bytes = <int>[];
    var v = value;
    while (v != 0) {
      final nextV = v >> 7;
      final mask = nextV == 0 ? 0 : 0x80;
      bytes.add((v & 0x7F) | mask);
      v = nextV;
    }
    return Uint8List.fromList(bytes);
  }

  /// Encodes a signed integer as signed LEB128 varint.
  static Uint8List encodeSignedVarint(int value) {
    if (value >= -64 && value <= 63) {
      return Uint8List.fromList([value & 0x7F]);
    }

    final bytes = <int>[];
    var v = value;
    var more = true;
    while (more) {
      var byte_ = v & 0x7F;
      v >>= 7;
      // Check if we're done
      if ((v == 0 && (byte_ & 0x40) == 0) || (v == -1 && (byte_ & 0x40) != 0)) {
        more = false;
      } else {
        byte_ |= 0x80;
      }
      bytes.add(byte_);
    }
    return Uint8List.fromList(bytes);
  }

  /// Writes gzip-compressed bytes.
  void _writeGzipCompressed(Uint8List data) {
    _file.writeFromSync(
      Uint8List.fromList(
        GZipCodec(level: config.compressionLevel).encode(data),
      ),
    );
  }

  /// Compresses bytes using zlib (with zlib header, for geometry/frame/etc).
  static Uint8List _zlibCompress(
    Uint8List data,
    int level, {
    bool allowRaw = false,
  }) {
    final compressed = ZLibCodec(level: level).encode(data);
    final result = Uint8List.fromList(compressed);
    if (allowRaw && result.length >= data.length) {
      // Compression didn't help, return uncompressed
      return data;
    }
    return result;
  }

  /// Generates a date string for the header.
  String _dateString() {
    final now = DateTime.now();
    const days = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
    const months = [
      'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
      'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec', //
    ];
    final day = days[now.weekday - 1];
    final month = months[now.month - 1];
    final d = now.day.toString().padLeft(2);
    final h = now.hour.toString().padLeft(2, '0');
    final m = now.minute.toString().padLeft(2, '0');
    final s = now.second.toString().padLeft(2, '0');
    return '$day $month $d $h:$m:$s ${now.year}\n';
  }
}
