// Copyright (C) 2021-2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// sanitizer.dart
// Sanitizes strings so they don't collide with generated code in other
// languages (e.g. SystemVerilog)
//
// 2021 May 7
// Author: Max Korbel <max.korbel@intel.com>

/// A utility for ensuring generated code is "sanitary".
///
/// "Sanitary" means it doesn't have any characters illegal in generated
/// languages, doesn't collide with keywords in generated languages, and has a
/// valid variable name in generated languages.
abstract class Sanitizer {
  /// Returns true iff [name] needs no renaming to be "sanitary".
  static bool isSanitary(String name) => name == sanitizeSV(name);

  /// Returns a modified version of [initialName] which is guaranteed to be
  /// "sanitary".
  static String sanitizeSV(String initialName) {
    var newName = _sanitizeCharacters(initialName);

    // add `_` to the end if the name is a SystemVerilog keyword
    while (_reservedSVKeywords.contains(newName)) {
      // ignore: use_string_buffers - no SV modifier ends with `_`, runs once
      newName += '_';
    }

    return newName;
  }

  /// Returns a valid C++ identifier that also avoids SystemVerilog keywords.
  ///
  /// Keyword names and already-suffixed forms receive one additional
  /// underscore. This keeps mappings injective for names such as `auto`,
  /// `auto_`, and `auto__`.
  static String sanitizeCpp(String initialName) {
    var newName = _sanitizeCharacters(initialName);
    final keywordBase = newName.replaceFirst(_trailingUnderscores, '');
    if (_reservedCppKeywords.contains(keywordBase) ||
        _reservedSVKeywords.contains(keywordBase)) {
      newName += '_';
    }
    return newName;
  }

  static String _sanitizeCharacters(String initialName) {
    if (initialName.isEmpty) {
      return 'empty_';
    }
    var newName = _hasOnlyIdentifierCharacters(initialName)
        ? initialName
        : initialName.replaceAll(_nonIdentifierCharacter, '_');
    final first = newName.codeUnitAt(0);
    if (first >= 0x30 && first <= 0x39) {
      newName = 's$newName';
    }
    return newName;
  }

  static final RegExp _trailingUnderscores = RegExp(r'_+$');

  static final RegExp _nonIdentifierCharacter = RegExp('[^a-zA-Z0-9_]');

  /// Whether [name] contains only ASCII letters, digits and underscores.
  static bool _hasOnlyIdentifierCharacters(String name) {
    for (var i = 0; i < name.length; i++) {
      final code = name.codeUnitAt(i);
      if (!((code >= 0x61 && code <= 0x7a) ||
          (code >= 0x41 && code <= 0x5a) ||
          (code >= 0x30 && code <= 0x39) ||
          code == 0x5f)) {
        return false;
      }
    }
    return true;
  }

  static const Set<String> _reservedCppKeywords = {
    'alignas',
    'alignof',
    'and',
    'and_eq',
    'asm',
    'atomic_cancel',
    'atomic_commit',
    'atomic_noexcept',
    'auto',
    'bitand',
    'bitor',
    'bool',
    'break',
    'case',
    'catch',
    'char',
    'char8_t',
    'char16_t',
    'char32_t',
    'class',
    'compl',
    'concept',
    'const',
    'consteval',
    'constexpr',
    'constinit',
    'const_cast',
    'continue',
    'co_await',
    'co_return',
    'co_yield',
    'decltype',
    'default',
    'delete',
    'do',
    'double',
    'dynamic_cast',
    'else',
    'enum',
    'explicit',
    'export',
    'extern',
    'false',
    'float',
    'for',
    'friend',
    'goto',
    'if',
    'inline',
    'int',
    'long',
    'mutable',
    'namespace',
    'new',
    'noexcept',
    'not',
    'not_eq',
    'nullptr',
    'operator',
    'or',
    'or_eq',
    'private',
    'protected',
    'public',
    'reflexpr',
    'register',
    'reinterpret_cast',
    'requires',
    'return',
    'short',
    'signed',
    'sizeof',
    'static',
    'static_assert',
    'static_cast',
    'struct',
    'switch',
    'synchronized',
    'template',
    'this',
    'thread_local',
    'throw',
    'true',
    'try',
    'typedef',
    'typeid',
    'typename',
    'union',
    'unsigned',
    'using',
    'virtual',
    'void',
    'volatile',
    'wchar_t',
    'while',
    'xor',
    'xor_eq',
  };

  /// A set of all the reserved keywords in SystemVerilog.
  static const Set<String> _reservedSVKeywords = {
    'alias',
    'always',
    'always_comb',
    'always_ff',
    'always_latch',
    'and',
    'assert',
    'assign',
    'assume',
    'automatic',
    'before',
    'begin',
    'bind',
    'bins',
    'binsof',
    'bit',
    'break',
    'buf',
    'bufif0',
    'bufif1',
    'byte',
    'case',
    'casex',
    'casez',
    'cell',
    'chandle',
    'class ',
    'clocking',
    'cmos',
    'config',
    'const',
    'constraint',
    'context',
    'continue',
    'cover ',
    'covergroup',
    'coverpoint',
    'cross',
    'deassign',
    'default',
    'defparam',
    'design',
    'disable',
    'dist',
    'do',
    'edge',
    'else',
    'end',
    'endcase',
    'endclass',
    'endclocking',
    'endconfig',
    'endfunction',
    'endgenerate',
    'endgroup',
    'endinterface',
    'endmodule',
    'endpackage',
    'endprimitive',
    'endprogram',
    'endproperty',
    'endspecify',
    'endsequence',
    'endtable',
    'endtask',
    'enum',
    'event',
    'expect',
    'export',
    'extends',
    'extern',
    'final',
    'first_match',
    'for',
    'force',
    'foreach',
    'forever',
    'fork',
    'forkjoin',
    'function',
    'generate',
    'genvar',
    'highz0',
    'highz1',
    'if',
    'iff',
    'ifnone',
    'ignore_bins',
    'illegal_bins',
    'import',
    'incdir',
    'include',
    'initial',
    'inout',
    'input',
    'inside',
    'instance',
    'int',
    'integer',
    'interface',
    'intersect',
    'join',
    'join_any',
    'join_none',
    'large',
    'liblist',
    'library',
    'local',
    'localparam',
    'logic',
    'longint',
    'macromodule',
    'matches',
    'medium',
    'modport',
    'module',
    'nand',
    'negedge',
    'new',
    'nmos',
    'nor',
    'noshowcancelled',
    'not',
    'notif0',
    'notif1',
    'null',
    'or',
    'output',
    'package',
    'packed',
    'parameter',
    'pmos',
    'posedge',
    'primitive',
    'priority',
    'program',
    'property',
    'protected',
    'pull0',
    'pull1',
    'pulldown',
    'pullup',
    'pulsestyle_onevent',
    'pulsestyle_ondetect',
    'pure',
    'rand',
    'randc',
    'randcase',
    'randsequence',
    'rcmos',
    'real',
    'realtime',
    'ref',
    'reg',
    'release',
    'repeat',
    'return',
    'rnmos',
    'rpmos',
    'rtran',
    'rtranif0',
    'rtranif1',
    'scalared',
    'sequence',
    'shortint',
    'shortreal',
    'showcancelled',
    'signed',
    'small',
    'solve',
    'specify',
    'specparam',
    'static',
    'string',
    'strong0',
    'strong1',
    'struct',
    'super',
    'supply0',
    'supply1',
    'table',
    'tagged',
    'task',
    'this',
    'throughout',
    'time',
    'timeprecision',
    'timeunit',
    'tran',
    'tranif0',
    'tranif1',
    'tri',
    'tri0',
    'tri1',
    'triand',
    'trior',
    'trireg',
    'type',
    'typedef',
    'union',
    'unique',
    'unsigned',
    'use',
    'var',
    'vectored',
    'virtual',
    'void',
    'wait',
    'wait_order',
    'wand',
    'weak0',
    'weak1',
    'while',
    'wildcard',
    'wire',
    'with',
    'within',
    'wor',
    'xnor',
    'xor',
  };
}
