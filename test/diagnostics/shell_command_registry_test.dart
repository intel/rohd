// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// 2026 October 16
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:io';

import 'package:rohd/src/diagnostics/shell_command_registry.dart';
import 'package:test/test.dart';

class _TestSignalOccurrence {
  const _TestSignalOccurrence(this.id);

  final String id;
}

void main() {
  test('parses typed occurrence arguments and preserves live lists', () {
    const signalA = _TestSignalOccurrence('top/a');
    const signalB = _TestSignalOccurrence('top/b');
    const signals = {'top/a': signalA, 'top/b': signalB};
    final registry = ShellCommandRegistry(
      argumentParsers: {
        'SignalOccurrence': (value) {
          if (value is _TestSignalOccurrence) {
            return value;
          }
          if (value is String && signals.containsKey(value)) {
            return signals[value]!;
          }
          throw FormatException('Unknown signal occurrence: $value');
        },
      },
      handlers: {
        'identity': (invocation) {
          final selection = invocation.argumentList<_TestSignalOccurrence>(
            'selection',
          );
          return ShellCommandResult(
            value: invocation.argument<List<Object?>>('selection'),
            output: {
              'ids': selection
                  .cast<_TestSignalOccurrence>()
                  .map((signal) => signal.id)
                  .toList(),
            },
          );
        },
      },
    );
    final occurrenceList = <Object?>[signalA, signalB];
    registry
      ..loadManifestText('''
commands:
  - name: inspect
    handler: identity
    help: Inspect a live occurrence wrapper.
    arguments:
      - name: selection
        type: list<SignalOccurrence>
''')
      ..setVariable('selection', occurrenceList);

    final variableResult = registry.execute(r'inspect $selection');
    final literalResult = registry.execute('''inspect '["top/a", "top/b"]' ''');

    expect(identical(variableResult.value, occurrenceList), isTrue);
    expect(literalResult.output, {
      'ids': ['top/a', 'top/b'],
    });
    expect(
      registry.help().any((command) {
        if (command['name'] != 'inspect') {
          return false;
        }
        final arguments = command['arguments']! as List<Object?>;
        final argumentValue = arguments.single;
        if (argumentValue is! Map) {
          return false;
        }
        final argument = Map<String, Object?>.from(argumentValue);
        return argument['name'] == 'selection' &&
            argument['type'] == 'list<SignalOccurrence>';
      }),
      isTrue,
    );
  });

  test('loads JSON bindings and assigns live command results', () {
    final value = Object();
    final registry = ShellCommandRegistry(
      argumentParsers: {'Occurrence': (value) => value},
      handlers: {
        'lookup': (_) =>
            ShellCommandResult(value: value, output: {'id': 'top/a'}),
        'same': (invocation) => ShellCommandResult(
              value: null,
              output: {
                'sameObject': identical(invocation.arguments.single, value)
              },
            ),
      },
    );
    final result = (registry
          ..loadManifestText('''
{"commands":[
  {"name":"lookup","handler":"lookup","help":"Look up a signal.","arguments":[]},
  {"name":"same","handler":"same","help":"Compare a signal.","arguments":[{"name":"signal","type":"Occurrence"}]}
]}
''')
          ..execute('let signal = lookup'))
        .execute(r'same $signal');

    expect(result.output, {'sameObject': true});
  });

  test('loads command bindings from a manifest file', () {
    final manifest = File(
      '${Directory.systemTemp.path}/rohd-shell-${DateTime.now().microsecondsSinceEpoch}.yaml',
    )..writeAsStringSync('''
commands:
  - name: inspect
    handler: status
    help: Inspect target state.
    arguments: []
''');
    addTearDown(manifest.deleteSync);
    final registry = ShellCommandRegistry(
      handlers: {
        'status': (_) =>
            const ShellCommandResult(value: null, output: {'ready': true}),
      },
    );

    final loadResult = registry.execute('load ${manifest.path}');
    final commandResult = registry.execute('inspect');

    expect(loadResult.output['loaded'], ['inspect']);
    expect(commandResult.output, {'ready': true});
  }, testOn: 'vm');

  test('binds a handler registered after registry creation', () {
    final registry = ShellCommandRegistry(
      handlers: const <String, ShellCommandHandler>{},
    );
    final result = (registry
          ..registerHandler(
            'lookup',
            (_) => const ShellCommandResult(
              value: 'occurrence',
              output: {'id': 'top/a'},
            ),
          )
          ..loadManifestText('''
commands:
  - name: signal
    handler: lookup
    help: Look up a signal.
    arguments: []
'''))
        .execute('signal');

    expect(result.output, {'id': 'top/a'});
  });

  test('uses typed defaults for optional manifest arguments', () {
    final registry = ShellCommandRegistry(
      handlers: {
        'search': (invocation) => ShellCommandResult(
              value: null,
              output: {
                'query': invocation.argument<String>('query'),
                'root': invocation.argument<String>('root'),
              },
            ),
      },
    )..loadManifestText('''
commands:
  - name: find
    handler: search
    help: Find occurrences.
    arguments:
      - name: query
        type: String
      - name: root
        type: String
        default: top
''');

    expect(registry.execute('find clock').output, {
      'query': 'clock',
      'root': 'top',
    });
    expect(registry.execute('find clock child').output, {
      'query': 'clock',
      'root': 'child',
    });
    expect(
      () => registry.loadManifestText('''
commands:
  - name: invalid
    handler: search
    help: Invalid optional argument.
    arguments:
      - name: root
        type: String
        required: false
'''),
      throwsFormatException,
    );
  });

  test('validates malformed manifests, variables, and command arguments', () {
    ShellCommandResult echo(ShellCommandInvocation invocation) =>
        ShellCommandResult(
          value: invocation.arguments.firstOrNull,
          output: {'arguments': invocation.arguments},
        );
    final registry = ShellCommandRegistry(handlers: {'echo': echo})
      ..loadManifestText('''
{"commands":[
  {"name":"echo","handler":"echo","help":"Echo text.","arguments":[{"name":"text","type":"String"}]},
  {"name":"list","handler":"echo","help":"Echo a list.","arguments":[{"name":"values","type":"list<String>"}]},
  {"name":"missing-parser","handler":"echo","help":"Use an unknown parser.","arguments":[{"name":"value","type":"Missing"}]}
]}
''')
      ..setVariable('number', 1);

    expect(registry.execute('help').output['commands'], isNotEmpty);
    expect(registry.execute('echo "hello world"').value, 'hello world');
    expect(registry.execute("echo 'hello world'").value, 'hello world');
    for (final action in <void Function()>[
      () => registry.setVariable('bad-name', null),
      () => registry.registerHandler('', echo),
      () => registry.registerArgumentParser(' ', (value) => value),
      () => registry.execute(''),
      () => registry.execute('unknown'),
      () => registry.execute('echo'),
      () => registry.execute('echo one two'),
      () => registry.execute(r'echo $number'),
      () => registry.execute(r'echo $missing'),
      () => registry.execute(r'echo $bad-name'),
      () => registry.execute('list 1'),
      () => registry.execute('missing-parser value'),
    ]) {
      expect(action, throwsFormatException);
    }

    String manifest(String definition) => '{"commands":[$definition]}';
    for (final source in <String>[
      '[]',
      '{}',
      '{"commands":[[]]}',
      manifest('"name":1,"handler":"echo","help":"x","arguments":[]'),
      manifest('"name":"bad","handler":1,"help":"x","arguments":[]'),
      manifest('"name":"bad","handler":"echo","help":1,"arguments":[]'),
      manifest('"name":"bad","handler":"echo","help":"x"'),
      manifest('"name":"bad","handler":"echo","help":"x", '
          '"arguments":{}'),
      manifest('"name":"bad name","handler":"echo","help":"x", '
          '"arguments":[]'),
      manifest('"name":"bad","handler":"unknown","help":"x", '
          '"arguments":[]'),
      manifest('"name":"bad","handler":"echo","help":"x", '
          '"arguments":[[]]'),
      manifest('"name":"bad","handler":"echo","help":"x", '
          '"arguments":[{"name":1,"type":"String"}]'),
      manifest('"name":"bad","handler":"echo","help":"x", '
          '"arguments":[{"name":"arg","type":1}]'),
      manifest('"name":"bad","handler":"echo","help":"x", '
          '"arguments":[{"name":"bad name","type":"String"}]'),
      manifest('"name":"bad","handler":"echo","help":"x", '
          '"arguments":[{"name":"arg","type":" "}]'),
      manifest('"name":"bad","handler":"echo","help":"x", '
          '"arguments":[{"name":"arg","type":"String", '
          '"required":"yes"}]'),
      manifest('"name":"bad","handler":"echo","help":"x", '
          '"arguments":[{"name":"arg","type":"String", '
          '"required":true,"default":"x"}]'),
      manifest('"name":"bad","handler":"echo","help":"x", '
          '"arguments":[{"name":"arg","type":"String", '
          '"required":false}]'),
    ]) {
      expect(() => registry.loadManifestText(source), throwsFormatException,
          reason: source);
    }

    const invocation = ShellCommandInvocation(
      [
        <int>[1, 2],
        <Object?>[1, 'two']
      ],
      {
        'typed': <int>[1, 2],
        'mixed': <Object?>[1, 'two'],
      },
    );
    expect(invocation.argumentList<int>('typed'), [1, 2]);
    expect(() => invocation.argument<String>('typed'), throwsStateError);
    expect(() => invocation.argumentList<int>('mixed'), throwsStateError);
  });
}
