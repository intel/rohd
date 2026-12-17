# Repository Tools

This directory contains developer, CI, and release utilities. Run commands
from the repository root unless a tool's documentation says otherwise.

| Directory | Purpose |
| --- | --- |
| [catalog/](./catalog) | Generates the gate-catalog netlist used to exercise cell mapping. |
| [coverage/](./coverage/README.md) | Collects and serves root or package coverage reports. |
| [diagnostics/](./diagnostics) | Regenerates checked-in diagnostic fixture assets. |
| [release/](./release) | Prepares and validates package and VS Code extension releases. |
| [devtools/](./devtools) | Starts and supports local ROHD DevTools development. |
| [gh_actions/](./gh_actions) | Implements GitHub Actions setup, validation, and test steps. |
| [gh_codespaces/](./gh_codespaces) | Configures GitHub Codespaces and development containers. |
| [test/](./test) | Contains hermetic regression tests for shell, workflow, and release helpers. |

The root runners work on Windows, Linux, and macOS without Bash or Make:

```shell
dart tool/run_tests.dart vm
dart tool/run_tests.dart node
dart tool/run_checks.dart --skip-tests
```

The VM tests do not require Node.js or external HDL simulators. Node tests
require Node.js; omitting the test runner's argument runs both platforms.
Missing optional backends reduce simulator coverage locally; CI requires them.

`run_checks.dart` assumes the full Flutter setup whenever the root
`pubspec_overrides.yaml` exists, including for a Dart-only workspace list.
For Dart-only development, use the direct analysis and VM-test commands in the
[contributor setup guide](../CONTRIBUTING.md#dart-only-checkout).

Debugger web builds and DevTools packaging use
`dart rohd_devtools_extension/tool/devtools_web.dart` with Flutter >=3.44;
see the [debugger guide](../rohd_devtools_extension/README.md#cross-platform-web-builds-javascript-and-wasm).
The shell entry points remain available for existing Unix workflows. Native
app builds and some coverage/release utilities still have additional
platform-specific requirements.
