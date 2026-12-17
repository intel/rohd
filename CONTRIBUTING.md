# Contributing to ROHD

Thank you for considering contributing to ROHD! Contributions from the community are vital to making this a successful project.

Anyone interested in participating in ROHD is more than welcome to help!

## Code of Conduct

ROHD adopts the [Contributor Covenant](https://www.contributor-covenant.org/) v2.1 for the  [Code of Conduct](CODE_OF_CONDUCT.md).

## Getting Help

### Chat on Discord

[Discord](https://discord.com/) is a free online instant messaging app which you can use directly in your web browser or install to your device. Feel free to join to look around at the conversations and have a real-time discussion with the ROHD community. This a great place to ask questions, get help, engage with the rest of the community, and discuss new ideas.

Join the Discord server here: <https://discord.com/invite/jubxF84yGw>

### GitHub Discussions

GitHub Discussions is a place where you can find announcements, ask questions, share ideas, show new things you're working on, or just discuss in general with the community! If you have a question or need some help, this is a great place to go.

You can access the discussions area here: <https://github.com/intel/rohd/discussions>

### GitHub Issues

If something doesn't seem right, you're stuck, there's a critical feature/enhancement missing, you find a bug, etc. then filing an issue on the GitHub repository is a great option. Please try to provide as much detail as possible. Complete, stand-alone reproduction instructions are extremely helpful for bugs!

You can file an issue here: <https://github.com/intel/rohd/issues/new/choose>

### Stack Overflow

[Stack Overflow](https://stackoverflow.com/) is a great tool to ask questions and get answers from the community. Use the `rohd` tag when asking your question so that others in the community who subscribe to that tag can find and answer your question more quickly!

### Meetings in the ROHD Forum

The [ROHD Forum](https://intel.github.io/rohd-website/forum/rohd-forum/) is a periodic virtual meeting for developers and users of ROHD that anyone can join. Feel free to join the call!

## Getting Started

### Requirements

You must have [Dart](https://dart.dev/) installed on your system to use ROHD. You can find detailed instructions for how to install Dart here: <https://dart.dev/get-dart>

[Icarus Verilog](https://steveicarus.github.io/iverilog/),
[Verilator](https://verilator.org/guide/latest/install.html), and SystemC are
optional for local development. They provide additional generated-code and
simulation coverage; CI requires them, and the Codespaces setup installs them.
Icarus installation instructions are available at
<https://iverilog.fandom.com/wiki/Installation_Guide>.

On macOS, install the optional Verilator and SystemC tools with
[Homebrew](https://brew.sh/):

```shell
bash tool/gh_actions/install_verilator.sh
bash tool/gh_actions/install_systemc.sh
```

SystemC discovery checks the standard Apple Silicon and Intel Homebrew
prefixes. Xcode Command Line Tools are needed for C++ compilation. For a
custom SystemC installation, the comparison APIs accept `systemcHome` (the
header directory) and `systemcLib` (the library directory).

General CI runs the direct VM and Node project test suites on Linux and
Apple Silicon macOS. The dev-container tests and coverage workflow run only
on Linux.

To require both tools when validating a local installation, run:

```shell
ROHD_REQUIRE_SYSTEMC=1 ROHD_REQUIRE_VERILATOR=1 dart test test/systemc_simcompare_test.dart test/systemc_ffi_cosim_test.dart test/verilator_compilation_test.dart
```

Node.js 24 is optional for running tests on the Node platform. On macOS with
[Homebrew](https://brew.sh/) or on Debian/Ubuntu, install it with:

```shell
bash tool/gh_actions/install_node.sh
```

On macOS, the installer prints a command to add Node.js to the current
shell's `PATH`. Add that command to your shell configuration to use it in
future shells. Then run Node-platform tests with `dart test --platform node`.

### Setup Recommendations

#### On your own system

[Visual Studio Code (VSCode)](https://code.visualstudio.com/) is a great IDE for development. You can find installation instructions for VSCode here: <https://code.visualstudio.com/download>

The Dart extension extends VSCode with support for the Dart programming language and provides tools for effectively editing, refactoring and running. Check out the detailed information: <https://dartcode.org/>

If you're developing on a remote host, VSCode has a Remote SSH extension that can help: <https://code.visualstudio.com/docs/remote/ssh>

If you're on Microsoft Windows, you may want to consider developing with Ubuntu WSL for a Linux environment: <https://learn.microsoft.com/windows/wsl/install>

#### In GitHub Codespaces

[GitHub Codespaces](https://github.com/features/codespaces) are a great feature provided by GitHub allowing you to get into a development environment based on a pre-configured container very quickly! You can use them for a limited number of hours per month for free. ROHD has set up GitHub Codespaces so that you can immediately start running examples and developing.

The below button will allow you to create a GitHub Codespace with ROHD already cloned and ready to roll:

[![Open in GitHub Codespaces](https://github.com/codespaces/badge.svg)](https://github.com/codespaces/new?hide_repo_select=true&ref=main&repo=409325108)

### Cloning and Running the Tests

Once requirements are installed, you can clone and run the test suite:

```shell
git clone https://github.com/intel/rohd.git
cd rohd
flutter pub get
dart test
```

Missing Icarus and Verilator tools skip their checks locally. To bypass an
installed but incompatible Icarus, set `ROHD_SKIP_IVERILOG=1`. For a quieter
run without tests tagged for Verilator, use:

```shell
ROHD_SKIP_IVERILOG=1 dart test --exclude-tags verilator
```

Omit the environment variable to use an installed Icarus. The Verilator tag
excludes tagged tests, but some tests also contain untagged Verilator checks;
those checks are skipped when Verilator is missing. Tests that combine native
ROHD checks with optional simulator checks still run their ROHD assertions,
although the test may be reported as skipped when a backend is unavailable.
Missing Icarus, Verilator and SystemC checks contribute to the skipped-test count
without repeatedly printing installation instructions; their skip reasons are
included in diagnostics if the test fails.
Tests requiring `fst2vcd` or Yosys are also counted as skipped when those tools
are absent, without printing a reason for each test. A known array-collapsing
test is skipped independently of tool availability.
Shared vector checks expose each backend's status in their result and report
skipped backends when a comparison fails. These options reduce
external-simulator coverage. Set
`ROHD_REQUIRE_IVERILOG=1` to make missing or explicitly disabled Icarus tools
a failure.

Import `package:rohd/rohd_test.dart` for `SimCompare` and `Vector`. Icarus
vector comparisons probe enum support and use packed SystemVerilog when the
compiler cannot handle enum casts or assignments. An explicit
`synthesizerConfiguration` overrides this selection. Tests that invoke Icarus
directly can use `SimCompare.canRunIcarus`, including `buildOnly: true` when
`vvp` is not needed.

The repository is a Pub workspace that includes a Flutter app in
`rohd_devtools_extension/` and Flutter packages. Run `flutter pub get` from
the repository root to resolve all in-repository packages together.

For Dart-only ROHD work, you can instead temporarily move the root
`pubspec_overrides.yaml` aside and resolve the root package with Dart:

```shell
mv pubspec_overrides.yaml pubspec_overrides.yaml.bak
dart pub get
```

This removes the workspace membership, so dependencies resolve normally
instead of using the local workspace packages. Analyze Dart directories
individually rather than running `dart analyze` at the repository root, which
also includes the Flutter app and other workspace packages:

```shell
dart analyze lib
dart analyze test
dart analyze tool
```

Analyze other Dart directories as needed. Restore the workspace configuration
with `mv pubspec_overrides.yaml.bak pubspec_overrides.yaml`, then run
`flutter pub get` from the root to use the full workspace again.

On Windows, move the override aside with PowerShell instead:

```powershell
Move-Item pubspec_overrides.yaml pubspec_overrides.yaml.bak
dart pub get
```

Restore it with `Move-Item pubspec_overrides.yaml.bak pubspec_overrides.yaml`.
The Dart-only setup does not require Flutter.

The root test runner works on Windows, macOS, and Linux:

```shell
dart tool/run_tests.dart vm
```

Use `node` for Node tests, or omit the argument to run both VM and Node tests.
The portable local check runner is `dart tool/run_checks.dart`; use
`--skip-tests` to omit tests. It resolves either the full Flutter workspace or
the Dart-only root package according to whether the root override is present.
The default test run also needs Node.js. The runners do not install optional
simulators; missing tools reduce backend coverage.

For AI-assisted hardware modeling, the repository includes a
[ROHD hardware skill](.github/skills/rohd-hardware/SKILL.md). The user guide
and API documentation remain authoritative.

For WebAssembly status, browser tests, and remaining publication work, see the
[WASM development notes](doc/wasm_development.md).

## How to Contribute

### Reporting Vulnerabilities

Please report any vulnerabilities according to the information provided in the [SECURITY.md](SECURITY.md) file.

### Reporting Bugs

Please report any bugs you find as a GitHub issue. Please try to provide as much detail as possible. Complete, stand-alone reproduction instructions are extremely helpful for bugs!

Some helpful information you can include:

* Output of `dart --version`
* Your dependencies from `pubspec.yaml`
* The version of ROHD you're using
* Command you ran and output
* Reproduction code and steps

### Suggesting Enhancements

If you have an idea for a feature or enhancement that would make ROHD better, feel free to submit a GitHub issue! Discussion on the ticket about pros & cons, strategy, etc. is encouraged.

### Discussing Issues

If you have an opinion or helpful information on any open issue, feel free to comment! Even if you don't have the time to implement a change, providing valuable input is great too!

### Fix or implement an Issue

Take a look around the issues on the repo and see if there's any you'd like to take ownership of. For your first contributions, look for issues tagged with `good first issue`, which are intended to be easier to get started with. Feel free to ask for help or guidance!

### Pull Requests

If you have a change that you have implemented and would like to contribute, you can open a pull request. Please try to make sure you have implemented tests covering the changes, if applicable. Smaller, simpler pull requests are easier to review.

Be sure to run the test suite (`dart test`) before asking for your code to be merged. You may also locally generate API documentation (`dart doc`) to make sure it looks right and doesn't have any errors. You should use the dart formatter on all code (`dart format .`), and may prefer to have it automatically format on every file save. If you are using VSCode with the Dart extension, then consider using the recommended settings: <https://dartcode.org/docs/recommended-settings/>

**Tests must pass, documentation must generate, and the formatter must be run on every pull request or the automated GitHub Actions flow will fail.**

Maintainers of the project and other community members will provide feedback and help iterate as necessary until the contribution is ready to be merged.

Please include the SPDX tag near the top of any new files you create:

```dart
// SPDX-License-Identifier: BSD-3-Clause
```

Here is an example of a recommended file header template:

```dart
// Copyright (C) 2021-2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// example.dart
// A very basic example of a counter module.
//
// 2021 September 17
// Author: Max Korbel <max.korbel@intel.com>
```

You may find that reading the [Architecture](doc/architecture.md) document will be helpful to becoming familiar with the design of the ROHD framework.

### Creating a New Package

Not every new contribution has to go directly into the ROHD framework! If you have an idea for a reusable piece of hardware, tooling, verification collateral, or anything else that helps the ROHD ecosystem but is somewhat standalone, you can make your own package that depends on ROHD. Building an ecosystem of reusable components is important to the success of ROHD. Reach out if you want some help or guidance deciding if or how you should create a new package.

## Style

For package versions, changelogs, publication checks, and GitHub tags and releases,
see the [release guide](doc/releases.md).

ROHD follows the official Dart recommended style guides and lints. The analyzer will help ensure that your code is written consistently with the rest of ROHD.

Here are some links to help guide you on style as recommended by Dart:

* Effective Dart: <https://dart.dev/guides/language/effective-dart>
* Style: <https://dart.dev/guides/language/effective-dart/style>
* Documentation: <https://dart.dev/guides/language/effective-dart/documentation>
* Usage: <https://dart.dev/guides/language/effective-dart/usage>
* Design: <https://dart.dev/guides/language/effective-dart/design>

We recommend following these same guidelines for any of your own packages you may create for the ecosystem, as well.
