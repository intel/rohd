// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// recorded_processes.dart
// Running tools on generated files in a scratch directory, and running them
// again only when the files or the commands have changed.
//
// 2026 November 27
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:io';

import 'package:rohd/src/utilities/result_store.dart';

/// Commands run in order on the files of a scratch directory, such as a
/// compiler and then the program it built, each of which is run again only
/// when something it depends on has changed.
///
/// Use [run] or [runSync] in place of `Process.run` or `Process.runSync`
/// for every command given the files of [directory]. A command that exited
/// with zero is recorded with what it printed, against:
///
/// - the files in [directory] that the test wrote, by name and content,
///   leaving out the line in which ROHD says when it generated a file;
/// - every command run before it here, and the command itself;
/// - the tool: the file its name resolves to, with its size and time of
///   modification;
/// - [identity], for anything else the commands depend on.
///
/// When the same command is asked for again in the same circumstances, it
/// is not run and what it returned before is returned. The files it would
/// have written are then missing, so if a later command is not recorded,
/// the commands that were not run are run first, except those whose input
/// files the test has since rewritten: what they wrote is out of date.
///
/// Only a command that succeeded is recorded, so a failure is always shown
/// again. Paths within [directory] and the current directory are left out
/// of what identifies a command, so a result is shared between checkouts.
class RecordedProcesses {
  /// The scratch directory holding the files the commands are given.
  final Directory directory;

  /// Anything the commands depend on that is neither a file in [directory]
  /// nor a tool they name, such as the version of a library linked.
  final List<String> identity;

  final ResultStore _store;

  /// The commands so far, as they are written into what identifies the next.
  final List<String> _history = [];

  /// Commands whose recorded results were returned without running them,
  /// each with the input files it would have read, by content.
  final List<
      ({
        String executable,
        List<String> arguments,
        _Options options,
        Map<String, String> inputs
      })> _notRun = [];

  /// Files that commands wrote, relative to [directory]: not inputs.
  final Set<String> _outputs = {};

  /// Commands on the files of [directory], recorded as checks of [kind].
  RecordedProcesses(this.directory,
      {this.identity = const [], String kind = 'process', Directory? root})
      : _store = ResultStore(kind, root: root);

  String get _directoryPath => directory.absolute.path;

  /// [text] with the scratch directory and the current directory named
  /// the same wherever they are.
  String _placeless(String text) => text
      .replaceAll(_directoryPath, '<scratch>')
      .replaceAll(directory.path, '<scratch>')
      .replaceAll(Directory.current.absolute.path, '<current>');

  /// The file that [executable] names, with its size and when it was
  /// changed, or the name alone if it cannot be found or is built here.
  String _tool(String executable) {
    if (executable.contains(Platform.pathSeparator)) {
      final file = File(executable);
      if (file.absolute.path.startsWith(_directoryPath) || !file.existsSync()) {
        // Built by an earlier command, which the history accounts for.
        return _placeless(executable);
      }
      final stat = file.statSync();
      return '${file.absolute.path} ${stat.size} ${stat.modified}';
    }
    for (final path in (Platform.environment['PATH'] ?? '')
        .split(Platform.isWindows ? ';' : ':')) {
      final file = File('$path${Platform.pathSeparator}$executable');
      if (file.existsSync()) {
        final resolved = File(file.resolveSymbolicLinksSync());
        final stat = resolved.statSync();
        return '${resolved.path} ${stat.size} ${stat.modified}';
      }
    }
    return executable;
  }

  /// The files of [directory] that no command wrote, by relative path.
  Map<String, File> _inputs() {
    if (!directory.existsSync()) {
      return const {};
    }
    final root = _directoryPath;
    final inputs = <String, File>{};
    for (final file
        in directory.listSync(recursive: true).whereType<File>().toList()) {
      final relative = file.absolute.path.substring(root.length);
      if (!_outputs.contains(relative)) {
        inputs[relative] = file;
      }
    }
    return inputs;
  }

  /// What identifies running [executable] with [arguments] now.
  String _key(String executable, List<String> arguments, _Options options) {
    final inputs = _inputs();
    final names = inputs.keys.toList()..sort();
    final buffer = StringBuffer()
      ..writeln(identity.join('\n'))
      ..writeln('--- history')
      ..writeln(_history.join('\n'))
      ..writeln('--- command')
      ..writeln(_tool(executable))
      ..writeln(_command(executable, arguments, options));
    for (final name in names) {
      buffer.writeln('--- file $name');
      try {
        buffer.writeln(ResultStore.timeless(inputs[name]!.readAsStringSync()));
      } on FileSystemException {
        // Not text: its bytes identify it.
        buffer.writeln(inputs[name]!.readAsBytesSync().join(','));
      }
    }
    return buffer.toString();
  }

  String _command(String executable, List<String> arguments, _Options options) {
    final environment = options.environment;
    return _placeless([
      executable,
      ...arguments,
      if (options.workingDirectory != null) 'in ${options.workingDirectory}',
      if (environment != null)
        for (final name in environment.keys.toList()..sort())
          '$name=${environment[name]}',
    ].join('\x00'));
  }

  /// Notes which files a command that has just run wrote.
  void _noteOutputs(Map<String, DateTime> before) {
    final root = _directoryPath;
    if (!directory.existsSync()) {
      return;
    }
    for (final file in directory.listSync(recursive: true).whereType<File>()) {
      final relative = file.absolute.path.substring(root.length);
      final was = before[relative];
      if (was == null || file.lastModifiedSync() != was) {
        _outputs.add(relative);
      }
    }
  }

  Map<String, DateTime> _modified() => {
        for (final entry in _inputs().entries)
          entry.key: entry.value.lastModifiedSync()
      };

  /// The input files now, each by a hash of its content.
  Map<String, String> _contents() => {
        for (final entry in _inputs().entries)
          entry.key: ResultStore.hash(ResultStore.timeless(
              String.fromCharCodes(entry.value.readAsBytesSync())))
      };

  /// Runs the commands that were returned from the record, so that the
  /// files they write exist for a command that is not recorded.
  void _catchUp() {
    final now = _contents();
    for (final command in _notRun.toList()) {
      // A command whose inputs the test has rewritten since would not write
      // what it wrote then, and what it wrote then is no longer wanted.
      if (command.inputs.entries.any((file) => now[file.key] != file.value)) {
        continue;
      }
      final before = _modified();
      final result = Process.runSync(command.executable, command.arguments,
          workingDirectory: command.options.workingDirectory,
          environment: command.options.environment);
      _noteOutputs(before);
      if (result.exitCode != 0) {
        throw StateError('A command recorded as having succeeded failed '
            'when run again: ${command.executable} '
            '${command.arguments.join(' ')}\n'
            '${result.stdout}\n${result.stderr}');
      }
    }
    _notRun.clear();
  }

  ProcessResult? _recorded(
      String key, String executable, List<String> arguments, _Options options) {
    final result = _store.lookup(key);
    if (result == null || !result.passed) {
      return null;
    }
    _notRun.add((
      executable: executable,
      arguments: arguments,
      options: options,
      inputs: _contents()
    ));
    _history.add(_command(executable, arguments, options));
    // Standard output and standard error, kept apart by a line that no
    // tool prints.
    final at = result.output.indexOf(_separator);
    return ProcessResult(
        0,
        0,
        at < 0 ? result.output : result.output.substring(0, at),
        at < 0 ? '' : result.output.substring(at + _separator.length));
  }

  static const _separator = '\x00--- standard error ---\x00';

  void _finish(String key, String executable, List<String> arguments,
      _Options options, Map<String, DateTime> before, ProcessResult result) {
    _noteOutputs(before);
    _history.add(_command(executable, arguments, options));
    if (result.exitCode == 0) {
      _store.record(key, output: '${result.stdout}$_separator${result.stderr}');
    }
  }

  /// Runs [executable] with [arguments] as `Process.runSync` does, or
  /// returns what it returned when it was last run in these circumstances.
  ProcessResult runSync(String executable, List<String> arguments,
      {String? workingDirectory, Map<String, String>? environment}) {
    final options =
        (workingDirectory: workingDirectory, environment: environment);
    final key = _key(executable, arguments, options);
    final recorded = _recorded(key, executable, arguments, options);
    if (recorded != null) {
      return recorded;
    }
    _catchUp();
    final before = _modified();
    final result = Process.runSync(executable, arguments,
        workingDirectory: workingDirectory, environment: environment);
    _finish(key, executable, arguments, options, before, result);
    return result;
  }

  /// Runs [executable] with [arguments] as `Process.run` does, or returns
  /// what it returned when it was last run in these circumstances.
  Future<ProcessResult> run(String executable, List<String> arguments,
      {String? workingDirectory, Map<String, String>? environment}) async {
    final options =
        (workingDirectory: workingDirectory, environment: environment);
    final key = _key(executable, arguments, options);
    final recorded = _recorded(key, executable, arguments, options);
    if (recorded != null) {
      return recorded;
    }
    _catchUp();
    final before = _modified();
    final result = await Process.run(executable, arguments,
        workingDirectory: workingDirectory, environment: environment);
    _finish(key, executable, arguments, options, before, result);
    return result;
  }
}

typedef _Options = ({
  String? workingDirectory,
  Map<String, String>? environment
});
