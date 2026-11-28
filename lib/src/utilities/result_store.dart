// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// result_store.dart
// A record, kept for each user, of the results of checks that give the same
// result whenever their inputs are the same.
//
// 2026 November 27
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:convert';
import 'dart:io';

/// What a check gave when it was last made.
typedef StoredResult = ({bool passed, String output});

/// A record of the results of one kind of check, such as a proof or a
/// simulation in another tool, so that a check is made again only when
/// something it depends on has changed.
///
/// A check is identified by a text that holds everything its result depends
/// on: the version of the tool, its options, and the full content of its
/// inputs. A result is returned only for exactly that text, so nothing is
/// assumed about a check that differs in any way. Records are kept for each
/// user, not for each project, so that every package and checkout shares
/// them.
class ResultStore {
  /// The kind of check recorded, which names the directory of its records.
  final String kind;

  /// Where the records of this [kind] are kept.
  final Directory directory;

  /// How many lookups in this process found a result, by [kind].
  static final Map<String, int> reused = {};

  /// How many lookups in this process found no result, by [kind].
  static final Map<String, int> missed = {};

  /// The records of checks of [kind], under [root] or else [defaultRoot].
  ResultStore(this.kind, {Directory? root})
      : directory = Directory('${(root ?? defaultRoot).path}/$kind');

  /// If set, where records are kept unless a root is given, whatever the
  /// environment says. For tests of code that keeps results.
  static Directory? rootOverride;

  /// Where records are kept unless a root is given: [rootOverride] if set,
  /// else `ROHD_CACHE`, else `rohd` under `XDG_CACHE_HOME`, else
  /// `~/.cache/rohd`, and, where there is no home directory, under the
  /// system's temporary directory.
  static Directory get defaultRoot {
    final overridden = rootOverride;
    if (overridden != null) {
      return overridden;
    }
    final environment = Platform.environment;
    final override = environment['ROHD_CACHE'];
    if (override != null && override.isNotEmpty) {
      return Directory(override);
    }
    final cache = environment['XDG_CACHE_HOME'];
    if (cache != null && cache.isNotEmpty) {
      return Directory('$cache/rohd');
    }
    final home = environment['HOME'] ?? environment['USERPROFILE'];
    return home != null && home.isNotEmpty
        ? Directory('$home/.cache/rohd')
        : Directory('${Directory.systemTemp.path}/rohd_cache');
  }

  /// Whether recorded results are to be disregarded, so that every check is
  /// made again: `ROHD_IGNORE_CACHE=1`. Results are still recorded.
  static bool get ignored => Platform.environment['ROHD_IGNORE_CACHE'] == '1';

  static final _generationTime =
      RegExp(r'^.*Generation time:.*$', multiLine: true);

  /// [source] without the line in which ROHD says when it was generated,
  /// which differs on every run and changes nothing a tool does.
  static String timeless(String source) =>
      source.replaceAll(_generationTime, '');

  /// A 64-bit hash of [text], as 16 hexadecimal digits. It names a record's
  /// file; the record holds the text itself, which is what is compared.
  static String hash(String text) {
    // Two 32-bit FNV-1a hashes, so that the arithmetic is the same where
    // integers are 64 bits and where they are doubles.
    int mul(int a, int b) =>
        ((a & 0xffff) * b + ((((a >>> 16) * b) & 0xffff) << 16)) & 0xffffffff;
    const prime = 0x01000193;
    var low = 0x811c9dc5;
    var high = 0x9747b28c;
    final units = text.codeUnits;
    for (var i = 0; i < units.length; i++) {
      final unit = units[i];
      low = mul(low ^ (unit & 0xff), prime);
      low = mul(low ^ (unit >>> 8), prime);
      high = mul(high ^ ((unit + i) & 0xff), prime);
      high = mul(high ^ ((unit >>> 8) ^ ((i >>> 8) & 0xff)), prime);
    }
    return high.toRadixString(16).padLeft(8, '0') +
        low.toRadixString(16).padLeft(8, '0');
  }

  File _file(String text) => File('${directory.path}/${hash(text)}.gz');

  static ({String text, StoredResult result})? _read(File file) {
    try {
      final Object? decoded =
          jsonDecode(utf8.decode(gzip.decode(file.readAsBytesSync())));
      if (decoded
          case {
            'text': final String text,
            'passed': final bool passed,
            'output': final String output
          }) {
        return (text: text, result: (passed: passed, output: output));
      }
    } on Exception {
      // Not a record this version wrote, or one cut short: no result.
    }
    return null;
  }

  /// The result recorded for exactly [text], or null if there is none or
  /// records are [ignored].
  StoredResult? lookup(String text) {
    final file = _file(text);
    final record = ignored || !file.existsSync() ? null : _read(file);
    if (record == null || record.text != text) {
      missed[kind] = (missed[kind] ?? 0) + 1;
      return null;
    }
    reused[kind] = (reused[kind] ?? 0) + 1;
    try {
      // Marks the record as still in use; see [prune].
      file.setLastModifiedSync(DateTime.now());
    } on FileSystemException {
      // Another process may have replaced it; the result read still holds.
    }
    return record.result;
  }

  /// Records that the check [text] [passed], with what it printed.
  void record(String text, {bool passed = true, String output = ''}) {
    directory.createSync(recursive: true);
    final file = _file(text);
    // Renaming is atomic, so tests running at once never read a part.
    File('${file.path}.$pid.tmp')
      ..writeAsBytesSync(gzip.encode(utf8.encode(
          jsonEncode({'text': text, 'passed': passed, 'output': output}))))
      ..renameSync(file.path);
    _pruneOccasionally();
  }

  /// Every record of this [kind]: its text and its result.
  Iterable<({String text, StoredResult result})> get records sync* {
    if (!directory.existsSync()) {
      return;
    }
    for (final file in directory.listSync().whereType<File>()) {
      if (file.path.endsWith('.gz')) {
        final record = _read(file);
        if (record != null) {
          yield record;
        }
      }
    }
  }

  /// Removes records that no lookup has found for longer than [unused].
  void prune({Duration unused = const Duration(days: 30)}) {
    if (!directory.existsSync()) {
      return;
    }
    final oldest = DateTime.now().subtract(unused);
    for (final file in directory.listSync().whereType<File>()) {
      try {
        if (file.path.endsWith('.gz') &&
            file.lastModifiedSync().isBefore(oldest)) {
          file.deleteSync();
        }
      } on FileSystemException {
        // Removed by another process meanwhile.
      }
    }
  }

  static final Set<String> _prunedThisRun = {};

  /// Prunes at most once a day, and at most once in a process.
  void _pruneOccasionally() {
    if (!_prunedThisRun.add(directory.path)) {
      return;
    }
    final marker = File('${directory.path}/.pruned');
    try {
      if (marker.existsSync() &&
          DateTime.now().difference(marker.lastModifiedSync()) <
              const Duration(days: 1)) {
        return;
      }
      marker.writeAsStringSync('');
      prune();
    } on FileSystemException {
      // Pruning is housekeeping; a failure is no reason to fail a check.
    }
  }
}
