# rohd_analyzer_plugin

The ROHD analyzer plugin provides the same stable rule identities used by the
ROHD VS Code extension. It is supported by Dart 3.10 and later and reports
diagnostics through both the Dart Analysis Server and `dart analyze`.

Enable it from an application's top-level `analysis_options.yaml`:

```yaml
plugins:
  rohd_analyzer_plugin:
    path: ../rohd_analyzer_plugin
```

Rules:

- `non_port_public_hardware` (`ROHD-H001`) checks public
  hardware members for current-module port ownership. A Quick Fix is offered
  for a `late final Logic` field with exactly one constructor assignment when
  it can be safely converted into a registered output getter. For a field
  proven to be internal to a private class, the fix can instead add a
  `@protected` annotation and import. A conservatively recognized
  `List<Logic>` output-building pattern can be converted to a registered
  `LogicArray` using `addOutputArray`, or to individual output ports when
  consumed by `rconcat` or the legacy `rswizzle`.
- `avoid_mutating_const` (`ROHD-S001`) reports `inject` and `put`
  calls whose receiver is proven to be a ROHD `Const`. Its intraprocedural
  analysis follows straight-line local aliases and const-only list provenance,
  including lists populated with `add(Const(...))`. Unknown or mixed writes
  discard proof to avoid false positives.
- `ssa_read_before_write` (`ROHD-S002`) reports direct reads of
  `s(signal)` before an earlier `s(signal) < value` assignment in an inline
  `Combinational.ssa` callback. The check is intentionally conservative: it
  follows direct SSA calls in callback statement order and does not attempt to
  prove arbitrary helper-method or control-flow behavior.

Diagnostic names are unqualified identifiers; the analyzer prefixes them with
the plugin name in ignore comments, for example
`// ignore: rohd_analyzer_plugin/avoid_mutating_const`. Older names containing
`rohd_hierarchy/` or `rohd_signals/` must be updated in analyzer configurations
and ignore comments. The stable `ROHD-H001` and `ROHD-S001`/`ROHD-S002` IDs
are unchanged.

`ROHD-S002` is specific to `Combinational.ssa`. It does not replace ROHD's
runtime `WriteAfterReadException` check for ordinary `Combinational` blocks,
and the plugin does not register a separate regular-combinational
write-after-read lint.

## Real ROHD analyzer fixtures

The independently analyzable files in `test/fixtures/rohd_app/lib` exercise
the plugin through `dart analyze` against the real ROHD package. Comments of
the form `// expect: diagnostic_name` immediately before code identify the
expected diagnostic and line. Unannotated code must produce no diagnostics. The
registered-port examples include an unregistered control so that a singleton
run cannot pass just because the plugin failed to load. There are no ignore
directives except in `ignored_diagnostics.dart`, so the same files can be
opened in VS Code to inspect diagnostics and try Quick Fixes; undo any edits
before running the batch checker again.
Open the fixture project as a VS Code workspace folder and run **Dart: Restart
Analysis Server** after resolving its dependencies or changing plugin settings.
The cyclic-alias example is for static analysis and is not safe to construct.

From `test/fixtures/rohd_app`, resolve dependencies once and run either all
fixtures or a single fixture:

```bash
dart pub get
dart run bin/check.dart
dart run bin/check.dart unregistered_input
```

The checker starts a real `dart analyze` process for each selected file and
compares all diagnostics against the annotations. It reports elapsed time per
file, including analyzer startup; record the Dart SDK version and whether its
analyzer caches are warm when comparing runs. Select the SDK through your
shell's `PATH`; to use that SDK for VS Code too, configure the Dart extension's
SDK setting and restart its analysis server.

### Testing with a locally patched SDK

The analyzer server builds a separate plugin host using Pub packages. A local
SDK alone does not replace the host's framework packages. For a patched SDK,
temporarily add matching local package overrides to the fixture project's
`analysis_options.yaml` (replace `/path/to/sdk-build` with your build area):

```yaml
plugins:
  rohd_analyzer_plugin:
    path: ../../..
  dependency_overrides:
    analysis_server_plugin:
      path: /path/to/sdk-build/plugin-packages/analysis_server_plugin
    analyzer:
      path: /path/to/sdk-build/plugin-packages/analyzer
    analyzer_plugin:
      path: /path/to/sdk-build/plugin-packages/analyzer_plugin
    _fe_analyzer_shared:
      path: /path/to/sdk-build/plugin-packages/_fe_analyzer_shared
```

Keep these machine-specific overrides local. Select the corresponding `dart-sdk`
directory using `dart.sdkPath` in VS Code, restart the analysis server, and open
the fixture project as a workspace folder. For batch runs, use that SDK's
`bin/dart` for both `pub get` and `run bin/check.dart`.

The plugin opts into diagnostic caching on hosts that support it; older hosts
ignore the opt-in. The patched SDK requires an AOT plugin host for persistent
replay, and all enabled plugins must opt in. Opening a file or requesting a
Quick Fix may still require resolved analysis and execute rules. Compare cold
and warm runs separately; startup timings alone do not prove a cache hit.

The hierarchy and const-mutation unit tests also resolve these same files
against the real ROHD API. Run `dart pub get` in the fixture project before
running `dart test` in `packages/rohd_analyzer_plugin`. Individual unit tests
can also be selected:

```bash
dart test test/non_port_public_hardware_rule_test.dart --name "offers a registered output for an initialized Logic field"
```

The SSA rule currently handles a fake static method in its unit tests rather
than ROHD's real `Combinational.ssa` factory. Its interactive examples are in
`benchmark/quickfix_combinational_examples.dart`; they are not yet included
in the passing fixture suite.

## Adding a rule

1. Add the canonical ID, slug, analyzer name, severity, summary, and any shared
   metadata to `analyzer/rules/rohd_rules.yaml`.
2. From the repository root, regenerate the Dart registry:

   ```bash
   dart run tool/generate_rohd_rule_registry.dart
   dart format tool/generate_rohd_rule_registry.dart \
     packages/rohd_analyzer_plugin/lib
   ```

3. Implement an `AnalysisRule` under `lib/src/`, use resolved package, type,
   constructor, and method elements for semantic decisions, and add its factory
   to `rohdWarningRules()` in `lib/main.dart`.
4. Add real ROHD fixtures under `test/fixtures/rohd_app/lib` and corresponding
   positive/negative tests under `test/`. Use synthetic APIs only for cases
   that cannot be represented by real ROHD code.
5. Validate from the repository root:

   ```bash
   dart run tool/generate_rohd_rule_registry.dart
   cd packages/rohd_analyzer_plugin/test/fixtures/rohd_app
   dart pub get
   dart run bin/check.dart
   cd ../../..
   dart test
   dart analyze
   ```
