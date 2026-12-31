## Unreleased

## 0.7.8

- Add `tool/gh_actions/install_icsc.sh`, which builds and installs the Intel Compiler for SystemC into `ICSC_HOME` (default `~/sc_tools`). The ICSC tests are now skipped unless `ICSC_HOME` names an installed compiler, rather than failing when it names a missing one; set `ROHD_REQUIRE_ICSC=1` to require it.
- Generated SystemC evaluates combinational logic in levelized `SC_METHOD`s: logic connected through the signals it writes and reads shares a method, which evaluates it once in dependency order into C++ locals and writes each signal at its end; generated intermediate signals read nowhere else stay locals. An array whose elements one `SC_CTHREAD` writes is held, as in SystemVerilog, in one packed register updated a part per element, instead of separate element signals assembled by another method. Simulation is up to 7 times faster than with grouped methods on the benchmark designs.
- Fixed generated SystemC writing a signal from two methods when it combines a local partial assignment with a child's one-bit output, which SystemC rejects with error E115.
- Fixed generated SystemC for a dynamic bit select of a one-bit signal, which did not compile, and for an index past the selected width, which is now `false` instead of a SystemC range error.
- Fixed `sc_biguint` constants in generated SystemC, and wide values in the SystemC test harness and FFI co-simulation, being sign-extended when their leading hex digit had its top bit set.
- `SimCompare` checks in Icarus Verilog, Verilator and SystemC are now made again only when something they depend on has changed: a check that passed is recorded for each user against the tool's version, its options and the full generated source and vectors, under `ROHD_CACHE` (default `~/.cache/rohd`), and what it printed is printed again when it is reused. A failing check, and one asked for waves or to keep its files, is always made. Set `ROHD_IGNORE_CACHE=1` to make every check again.
- Add `RecordedProcesses` (in `src/utilities`), a stand-in for `Process.run` on generated files in a scratch directory for tests that write, compile and run a harness by hand: a command that succeeded is run again only when the files, the commands before it or the tool have changed.
- Fix generated SystemC differing from one run to the next for a module with more than one array put together from its elements: the methods that assemble them were written in an arbitrary order.

### Waveform capture

- Speed up waveform capture by formatting valid signal values without allocating a value per bit.
- Speed up waveform capture of wide signals, whose binary values are now built from hexadecimal digits instead of a binary `BigInt` conversion, including typed array values, which were formatted bit by bit.
- Waveform capture declares signals that share one value, such as those joined by connections, once and names the others as aliases, reducing capture time and file size; aliases are found automatically from the built design. Writers opt in by implementing the new `AliasingWaveformWriter` interface.
- Waveform capture follows the fields of structures and arrays instead of their packed values, which were rebuilt on every field glitch, and is notified of changes without creating `changed` events.
- Fix DevTools waveform data for submodules that share a name, such as several `sequential` blocks in one module: without a netlist their signals shared IDs, so the debugger showed the changes of several signals merged, or another instance's signal.
- DevTools waveform data includes the values of signals that are not written to the waveform, such as constants and ports of inline gates, which showed `x` or stale values, or none for FST captures.

### VCD output

- VCD output omits redundant leading zeros of multi-bit values.
- Signals that share one value are declared with the same VCD identifier, so their changes are written once.
- Accept Windows-style line endings when parsing VCD files and avoid open waveform files in registry tests.

### FST output

- Speed up FST capture by updating block frame snapshots in place and, when `FstWriterConfig.maxChangesPerBlock` is omitted, scaling the block size with the number of signals; set it explicitly to keep a fixed block size.
- `FstWriter` encodes each value change into its signal's block data as it is emitted instead of buffering, sorting and grouping every change when the block is written. Times passed to `FstWriter.emitValueChange` must no longer decrease, as in other FST writers; an earlier time throws an `ArgumentError`.
- `FstWriter.declareAlias` declares a signal as an FST alias of one already declared, which waveform capture uses for signals that share one value; waveform queries still list every declared name.
- DevTools snapshots of an FST-backed capture read every signal's value from the one block containing the requested time, instead of searching the file separately for each signal; a snapshot of a design with tens of thousands of signals takes milliseconds instead of minutes. The new `FstWaveformQuery.valuesAt` returns every signal's value at a time.
- Add a macOS path to `tool/gh_actions/install_gtkwave.sh` that builds GTKWave's `fst2vcd` converter from pinned sources, and document installing it for FST tests.

### Simulation performance

- After build, eligible `Combinational` blocks wait until changes have propagated before executing, combining input changes into fewer evaluations and potentially exposing fewer intermediate glitches. Blocks in detected combinational loops still execute immediately; an oscillating loop not visible at build can throw `CombinationalLoopException`.
- Share simulator-event listeners among pending `Sequential` blocks instead of creating a separate future for each block.
- Reduce signal-update overhead by storing listeners compactly and avoiding event allocation when there are no listeners. A listener cancelling itself no longer prevents later listeners from receiving the same event.
- Reuse the slice when the same range of a signal is requested again with `slice`, `getRange`, or `[]`, avoiding duplicate `BusSubset` modules and their per-change evaluation; output, inOut, and net slices are not reused, nor is a slice that has become a structure element. A reused slice drives the signals connected to it by value, so a receiver's constraints, such as an enum's, do not affect its other users.
- Speed up slice simulation: a slice skips evaluation when none of its bits changed, single-bit slices read the bit directly, and range extraction avoids intermediate allocations.
- Speed up concatenation simulation by updating only the bits of the input that changed, and speed up `LogicValue.withSet` for values that fit in an `int` or `BigInt`.
- A mux whose select is unknown computes its output on whole words instead of comparing its inputs bit by bit, which was costly in designs where many mux selects are `x`, such as those driven by uninitialized state.
- `If`, `Case` and conditional assignments resolve the input port of each driver, and any value their `Sequential` sampled before the clock edge, once instead of looking both up in maps on every evaluation.
- `Combinational` detects a write after read by stamping each signal it reads with the current execution, instead of subscribing to and cancelling a glitch listener for every read signal on every execution.
- Reduce the cost of each signal update: a `put` of a `LogicValue` of the right width is used as is, checks that rarely apply are skipped, values of the same representation are compared directly, and one-bit filled values are not reallocated.
- At the end of each tick, the simulator compares only signals that changed during the tick to emit `changed` events, instead of every signal with a `changed` listener, which made waveform capture of large designs slow. Events keep the order in which signals were first listened to.
- `Combinational` keeps its storage for tracking driven signals between executions, instead of releasing and regrowing a `HashSet` on every execution.
- A signal with a `changed` listener, such as a pending `nextPosedge`, is kept alive until the listener is cancelled or `Simulator.reset`, so the listener still fires when nothing else references the signal; previously garbage collection could drop it and hang the awaiting code.
- Once a design is built, the values of its signals and what its gates, flops, and `Combinational` and `Sequential` blocks do are held in arrays, one set for each built design, and a change propagates through those arrays, in the order its listeners were added, without reaching the signal and gate objects unless something else listens to them. Bitwise gates, inverters, equality comparisons, muxes, adders, slices, concatenations and connections by value compute there on signals of up to 64 bits; wider signals are held as 64-bit words for slices, concatenations, muxes, connections by value, flop inputs and assignments in blocks. Other gates are evaluated on the values behind their ports, as are all gates when compiled to JavaScript, where the arrays are not used.
- A built `Combinational` or `Sequential` executes a flat plan compiled from its conditionals, including `If`, `Case`, `CaseZ` and unique cases, instead of walking the conditional objects and looking up each signal it reads or drives. A `Combinational` that drives every one of its signals whichever way it executes no longer tracks which it drove.
- A `Sequential` is not scheduled to execute for a change of a trigger that is not the edge it responds to, such as the falling edge of the clock of a positive-edge flop, and for a block with a single trigger, sampling its inputs and deciding whether it executes are done in those arrays.
- A signal of up to 64 bits holds its value as bits and creates a `LogicValue` only when something asks for it, and `LogicValue`s of up to 64 bits whose bits are all `0`, `1`, `x` or `z` are shared instead of allocated by each operation that produces one.
- The design of a built `Module` is fixed, since simulation holds on to what was built: adding a port to it, or connecting a new driver to a signal within it, throws the new `ModuleAlreadyBuiltException`. Logic defined after `build`, such as a testbench, can still read its signals, and can drive the signals outside of it that were passed to it for its inputs.
- `Simulator.reset` during a tick no longer leaves `Sequential` blocks waiting for the end of that tick: they take the input samples they were waiting to take and forget what occurred within the tick.

### Construction and build performance

- Connecting signals no longer formats both signals, including their full values, to record why the receiver cannot be assigned; the message is built only if it is reported. Connecting each element of a wide structure or array was quadratic in its width.
- Speed up signal naming during construction by reusing the patterns that sanitize names and skipping them for names that are already valid identifiers.
- Avoid copying the driver-to-input map for each `Conditional` that needs its own input port for a shared driver, which made construction quadratic when one signal was assigned to many receivers.

### SystemVerilog output

- Generated SystemVerilog writes a reused slice inline at each use instead of declaring an intermediate signal, and connects array ports of several submodules fed by the same slices directly to the sliced signal.
- Fix generated SystemVerilog chaining a select onto a part-select, such as `state[1:0][0]` for a bit of a rank-zero array's element, which Icarus and Verilator reject.
- Fix generated SystemVerilog selecting a field of a one-bit array element, such as an array of single-bit structures, with an extra index that Icarus and Verilator reject.

## 0.7.7

- Generated SystemC computes a one-bit sum modulo two. It added one-bit values as C++ `bool`s, so `1 + 1` produced 1 instead of 0, disagreeing with simulation and SystemVerilog.
- Update the VS Code extension's `minimatch` and `ws` dependencies to patched versions.
- Keep optional-tool skip output quiet and run Dart subprocesses correctly under Flutter tests.
- Add macOS Homebrew installers and SystemC toolchain discovery for optional simulator checks.
- Fix generated vector testbenches for output-only net structures and avoid interrupting compact test progress when optional simulators are skipped.
- Reduce repeated Verilator and SystemC setup messages while retaining skipped-test counts and failure diagnostics.
- Support installing Node.js 24 on macOS with Homebrew and document Node-platform setup.
- Make Icarus Verilog optional for local tests, allow disabling an incompatible installation, and document quieter runs without Verilator-tagged tests.
- The simulator no longer visits every signal in the program at the start of each tick to take its `previousValue`: only signals that are new or have changed since it was last taken are visited. A tick in a long clocked simulation cost time in proportion to every signal that had been built, including those of earlier tests in the same file.

## 0.7.6

- Reject width-changing typed clones and allow typed output generators to be checked against an expected payload schema.
- Add opt-in parent-renamed payload compatibility, driveable scalar interface schema clones, and schema-aware grouped interface ports.
- Fix `LogicValue.xor()` never returning for a 64-bit value with its top bit set (<https://github.com/intel/rohd/issues/776>).
- Fix `<<` by a constant too large for the width of the value shifted, which shifted by the low bits of the amount instead of clearing the result, in simulation and in generated SystemVerilog (<https://github.com/intel/rohd/issues/778>).
- Fix a `SignalRedrivenException` when `allowMultipleAssignments` is `false` and a reset or `If` condition is unknown, for a signal assigned once in each branch (<https://github.com/intel/rohd/issues/779>).
- Fix SystemVerilog generation for a `LogicStructure` input port with a zero-width element, and `LogicStructure.put` when such an element is tied to a constant (<https://github.com/intel/rohd/issues/781>).
- Fix generated SystemVerilog that selected part of a structure field in an array element with a second select after a part-select, which Icarus Verilog rejects (<https://github.com/intel/rohd/issues/768>).

## 0.7.5

- Require rohd_hierarchy 0.1.2 for correct occurrence lookup when older netlists contain same-named signals and synthetic cells.
- Allocate netlist-only names through Namer without renaming shared signals; distinguish constant driver paths from their wire paths and preserve computed constant values.
- Allow omitting ROHD type, synthetic-cell, and source-trace metadata from netlist JSON without changing connectivity; include required unsigned parameters for Yosys unary and binary cells.
- Preserve shared procedural outputs and constants, and avoid overwriting structure-pack cells, in generated netlists.
- Fix reversed `BusSubset` bit ordering and invalid slice offsets in generated netlists.
- Preserve canonical array-reference names in netlists and FLC output locations for SystemVerilog and SystemC.
- Preserve component construction frames when stack trimming would discard them, and retain FLC entries with generated output locations even when no Dart source frame exists.
- Correct FLC line and column positions for output connections following multiline SystemVerilog instance inputs.
- Preserve input-array connectivity when synthetic array slices feed a concat of the same array, avoiding a disconnected cycle in the netlist.
- Preserve array-slice connections to structure output fields and avoid duplicate structure-field slice drivers in generated netlists.
- Add `LogicValue.log2Ceil` as a same-width, four-state alias for `clog2()`.
- Add opt-in schema-aware flat interface port registration with explicit packed-bridge policy.
- Add `rohdPayloadsCompatible` for opt-in pairwise payload checks with packed bridges.

## 0.7.4

- Preserve drivers of locally assembled array elements consumed by concatenations during SystemVerilog synthesis.
- Fix an import-name collision with ROHD-HCL 0.3.0 and 0.3.1 by replacing the root export `sameDeclaredPayloadShape` with `sameRohdPayloadShape`; users of the ROHD 0.7.3 helper should migrate to the new name.

## 0.7.3

- Recognize WebAssembly as a web target while retaining its 64-bit integer behavior.
- Isolate source-trace package configuration file I/O behind a native platform boundary.
- Allow typed clones and ports to rename structure fields derived from their parent name without rejecting their shape.
- **Breaking:** `cloneTyped`, `addTypedInput`, and `addTypedInOut` reject clones that change declared signal types, including nested types, or recursive shape, including `PayloadShapeMetadata` formats, enum mappings, and typed-array codecs.
- **Breaking:** `Module.addTypedInput` now preserves constant-containing structures passed as `Logic` by default, requiring driveable structured clones. Set `preserveStructuredConstants: false` to retain the previous flattened input.
- Fix structured `FlipFlop<Logic>` outputs supplied by `outputGenerator` to use structure-preserving logic, including unpacked arrays and packed input bridges.
- Fix SystemVerilog generation for unnamed local typed arrays containing structures with live fields (<https://github.com/intel/rohd/issues/763>).

## 0.7.2

- Move the DevTools extension to the opt-in `rohd_live_debugger` package.

## 0.7.1

- Exclude independently published package sources and the DevTools and VS Code application sources from the ROHD pub.dev archive, while retaining the built DevTools extension and checkout-only workspace configuration.
- Avoid quadratic memory growth during SystemVerilog synthesis by sharing inline-expression lookup tables and remapping them only once during enum-port lowering, while preserving instance-specific net connections.
- Avoid repeated synthesis alias-list copies by reusing immutable snapshots and reading signal metadata without materializing aliases, including during array merges.
- Avoid quadratic SystemVerilog concat driver checks by indexing driver ownership once per optimization pass.

## 0.7.0

### Breaking Changes

- `FiniteStateMachine` and `State` now require Dart enum state identifiers. Replace integer, string, or custom-object identifiers with enum members; update reset and transition targets accordingly. `currentState` and `nextState` are now `LogicEnum` signals (<https://github.com/intel/rohd/pull/599>).
- Removed long-deprecated and obsolete APIs: `StateMachine`, `FF`, `IfBlock`, `ExternalModule`, `LogicValues`, `Logic.bit`, `valueInt`, `valueBigInt`, `hasValidValue`, `isFloating`, `LogicValue.length`, `LogicValue.bit`, the `LogicValue.from...` constructors and `LogicValue.from(iterable)`, global concatenation helpers, gate `y` output aliases including `Add.out`, `getReceivers`, `getDrivers`, `getConditionals`, `FiniteStateMachine.clk`, `Pipeline.clk`, `Port`, `PairInterface.modify`, the `PairInterface.clone` constructor, `LogicStructure.bit`, `Module.unpreferredName`, `Module.isUnpreferred`, `Dumper`, `WaveDumper`, `SynthBuilder.top`, `SynthBuilder.getFileContents()`, `SynthesisResult.toFileContents()` and backend overrides, `CustomSystemVerilog`, `SystemVerilogSynthesizer.instantiationVerilogWithParameters`, `Module.generateSynth`, `ModuleTree.hierarchyJSON`, `NetlistSynthesisResult.toFileContents()`, and `SystemVerilogService.contentsByName`. See the [0.7.0 migration guide](doc/releases.md#core-api-migration-for-070) for replacements. The legacy `Swizzle` module and `List` concatenation aliases remain available but are deprecated in favor of `Concat`, `concat`, and `rconcat`.

### Major Features

- Added opt-in `exactMatch` to `Case` and `cases` for SystemVerilog-style four-state matching in functional simulation, including exact X/Z matches in expressions and dynamic case items. Existing pessimistic behavior remains the default; generated SystemVerilog is unchanged.
- Added type-safe [PairInterface] provider/consumer endpoints and role-specific module connection helpers, while preserving the existing untyped API (<https://github.com/intel/rohd/issues/613>).
- Added `TypedLogicArray<TLogic, TValue>` for multidimensional arrays with fixed typed hardware elements and associated semantic values, including typed snapshots and ports, traversal, cloning, net support, and synthesis. Added shaped `LogicValueArray` and codec-backed `TypedLogicValueArray<TValue>` values with nested construction, packed `LogicValue` interoperability, and hardware-array assignment. Existing `LogicArray`, `LogicValueArray`, and concrete array port APIs remain available as specializations (<https://github.com/intel/rohd/pull/686>).
- Added `LogicEnum<T>` hardware signals with explicit enum encodings, mapped member assignments, driveable cloning, and SystemVerilog enum generation (<https://github.com/intel/rohd/pull/599>).
- Added compact FST waveform capture alongside VCD, with block-based reading and waveform query APIs for incremental access (<https://github.com/intel/rohd/pull/671>).
- Added SystemC generation, runtime support, and `SystemCService` for generating and writing module artifacts. Generated SystemC uses a two-state representation and does not preserve X/Z semantics (<https://github.com/intel/rohd/pull/662>).
- Added source tracing and FLC (File-Line-Column) sidecars for cross-probing signals and module instances between Dart source and generated SystemVerilog or SystemC, with an optional standalone HTML report (<https://github.com/intel/rohd/pull/707>).
- Added `rohd_hierarchy` 0.1.1 hierarchy query and netlist adapter APIs, and design-shell APIs using `SignalOccurrence` and `HierarchyOccurrence` handles for hierarchy search and connectivity traversal (<https://github.com/intel/rohd/pull/707>, <https://github.com/intel/rohd/pull/716>).
- Added the standalone ROHD Live Debugger with hierarchy browsing, signal inspection, connectivity traversal, source navigation, waveform access, and cross-probing over DTD and VM-service transports (<https://github.com/intel/rohd/pull/736>).
- Added `rohd-shell`, a DTD-attached terminal client for hierarchy, port, signal, and fan-in/fan-out queries, JSON output, and cross-probe selections (<https://github.com/intel/rohd/pull/736>).
- Added the `ModuleService` API, the `ModuleServices` registry, `ArtifactProducingService`, `ModuleServiceArtifact`, `SystemVerilogService`, and `WaveformService` for module-scoped generation, capture, and inspection.
- Added `Module.dumpSystemVerilog` and `Module.dumpWaves` convenience methods. `dumpSystemVerilog()` returns in-memory SystemVerilog; `dumpWaves()` provides standard VCD capture and replaces the removed `generateSynth` and `WaveDumper` APIs.

### Improvements

- Fixed SystemVerilog addition with carry to preserve the original width of inline operands, including bitwise complements and modulo expressions, and to emit a zero carry for zero-width operands.
- Added `name` parameters to the `flop` and `mux` convenience helpers; `cases` already supports naming its generated result (<https://github.com/intel/rohd/issues/517>).
- Added `concat` and `rconcat` as the preferred concatenation APIs; the legacy aliases are deprecated (<https://github.com/intel/rohd/issues/597>).
- Include current signal value and built hierarchy in `Logic.toString()` diagnostic output (<https://github.com/intel/rohd/issues/96>).
- Added LSB-first `Logic.split` and `LogicValue.split` helpers for exact arbitrary-width chunking (<https://github.com/intel/rohd/issues/236>).
- Warn on accidental non-negative integer truncation in `Const` and `LogicValue.of`, with `allowTruncation` for intentional narrowing (<https://github.com/intel/rohd/issues/142>).
- Added arbitrary-rank `TypedLogicArray.transpose`, including concrete `LogicArray` and net-array views with live reordered element connections (<https://github.com/intel/rohd/issues/427>).
- Added exact `int` and `BigInt` base-two logarithm and power-of-two helpers, and migrated FSM state sizing away from floating-point logarithms. ROHD-HCL migration follows its next major-version change (<https://github.com/intel/rohd/issues/508>).
- Warn when `Simulator.run()` completes without registered or injected events (<https://github.com/intel/rohd/issues/595>).
- Expanded zero-width `Logic` and `LogicValue` coverage across functional simulation, SystemVerilog/Icarus, SystemC, and Node; added `isEmpty` convenience getters while preserving empty-value composition (<https://github.com/intel/rohd/issues/111>).
- Added X/Z optimism and pessimism regression coverage for combinational and sequential conditional controls (<https://github.com/intel/rohd/issues/103>).
- Expanded the SystemVerilog module-instantiation guide with external, inline, and custom non-inline `SystemVerilog` examples (<https://github.com/intel/rohd/issues/430>).
- Name `Logic.abs()` two's-complement intermediates and final values descriptively in generated output (<https://github.com/intel/rohd/issues/608>).
- Allow concatenation and subset views to resolve as assignment receivers when safe, including nested partial writes without claiming unselected bits, and merge legal full packed-array/scalar assignments in generated SystemVerilog (<https://github.com/intel/rohd/issues/530>, <https://github.com/intel/rohd/issues/553>, and <https://github.com/intel/rohd/issues/619>).
- Fixed zero-width SystemC ports and constant bindings to use bindable placeholder types while preserving empty-value reads as zero, including address ports in single-register CSR blocks.
- Fixed `SimCompare.checkSystemCVector` to honor explicit clock vectors instead of silently replacing them with a free-running clock. Reusable SystemC executables accept `drivenClockNames`, and compiled cache keys distinguish clock modes. Automatic clocks remain available when vectors omit clock inputs.
- Emit child-driven unpacked arrays as nets to avoid unknown values in Icarus 12.0, while retaining variable declarations for procedurally written arrays. Child-driven unpacked outputs use `output wire logic` by default; explicit object-type configuration remains honored.
- Fixed procedural reads of enum leaves in typed arrays to convert packed array selections back into the destination enum type.
- Added rank-zero `TypedLogicArray<T, V>` construction with shape `[]`, a checked `scalar` getter, and `fromScalar` connected views that preserve source ownership. Typed value arrays also support rank-zero snapshots, indexing, and reshaping. Typed ports and synthesis preserve the leaf width without introducing a phantom array index.
- Added experimental `Module.addStructuredInterface` and `Module.addStructuredPairInterface` for directional interface grouping. Multi-field input and output directions become typed `LogicStructure` ports, singleton directions become direct prefixed ports, and inOuts remain individual ports. Read-only structured-interface bindings retain the source interface, internal clone, and actual directional ports. `addInterfaceFrom` and `addPairInterfaceFrom` continue to register a provided target, while `addInterfacePorts` and `addPairInterfacePorts` retain flat individual-port behavior.
- Improved generated synthesis wiring across module boundaries and driver-name selection (<https://github.com/intel/rohd/pull/726>).
- Retain whole child-output buses when their slices feed temporary consumer wires, and connect order-preserving packed destinations as a whole rather than as a concatenation of their elements. Explicit split-output names and structure-aware wiring remain preserved. Independently declared, named structure fields can receive child outputs directly, avoiding redundant packed buses and field-slicing assignments in CSR hierarchies.
- Same-width `Logic.zeroExtend` now returns the original signal instead of creating a redundant extension (<https://github.com/intel/rohd/pull/729>).
- Migrated `rohd_source_navigator` into its package in preparation for independent publication (<https://github.com/intel/rohd/pull/718>).
- Netlist JSON format is now `0.1.0`, preserving enum types and encodings on retained netnames using Yosys-style attributes, including constant-driven enum uses (<https://github.com/intel/rohd/pull/599>).
- Refined the typed-array hierarchy so `LogicArray` directly specializes `TypedLogicArray<Logic, LogicValue>`, and strengthened custom `TypedLogicArray` cloning to preserve runtime types, codecs, unpacked dimensions, and constructor-only naming prefixes without exposing them as public axis metadata (<https://github.com/intel/rohd/pull/686>).
- Expanded `TypedLogicArray` support for recursively nested typed and ordinary arrays, structures containing array fields, mixed packed/unpacked dimensions, structured net and inout ports, and recursive netlist type metadata. Fixed generated SystemVerilog for array-valued elements to use packed offsets consistent with declarations and module-port connections, avoiding invalid chained selections in Icarus and Verilator (<https://github.com/intel/rohd/pull/686>).
- Preserved configured SystemVerilog output object types for nested arrays and added the opt-in `iverilogWorkaroundForUnpackedArrayVariables` setting for child-driven unpacked array variables that remain unknown in Icarus Verilog 12.0 (<https://github.com/intel/rohd/pull/686>).
- `LogicArray` remains source-compatible for construction and operations. Its `value` and `previousValue` now return shape-carrying `LogicValueArray` instances, which remain `LogicValue` subtypes; code relying on their exact concrete runtime types may observe this behavior change (<https://github.com/intel/rohd/pull/686>).
- Added support for structures with constant leaves when their `clone()` implementation produces driveable fields, preserving domain-specific constant structures through generic operations.
- Integrated `LogicEnum` with generic operations. Enum mappings are preserved through typed operation results, enum members can be used as `cases` keys, and incompatible enum mappings are rejected.
- Fixed generic operations to reject incompatible `LogicEnum` mappings inside structures and typed arrays, and to preserve mapped enum constant reset values in netlist register cells.
- `Pipeline.get`, `PipelineStageInfo.get`, and `PipelineStageInfo.getAbs` now preserve each identifier's concrete type through stage reconstruction and SSA, allowing structures, typed arrays, enums, and scalar signals in one pipeline. `ReadyValidPipeline` retains its established multi-signal API and gains the same per-identifier typed access without separate payload pipeline classes.
- Preserved aggregate structure assignment metadata through synthesis and netlist generation.
- Fixed SystemVerilog synthesis of internally computed packed logic assigned to packed-array outputs, retaining required intermediate declarations.
- Upgraded `Mux`, `FlipFlop`, `Passthrough`, `mux`, `flop`, `cases`, `selectIndex`, and `selectFrom` to preserve compatible concrete `Logic` subtypes, including nested `LogicArray` and `TypedLogicArray` boundaries. Removed the parallel structure-only operation APIs.
- **Migration:** plain `Const` and `LogicNet` sources no longer infer driveable outputs for operations that construct hardware. Normalize the source once with `Logic.from(...)`, for example `flop(clk, Logic.from(Const(1)))` or `mux(sel, Logic.from(Const(1)), Logic.from(Const(0)))`. Use an operation `outputGenerator` when an explicit output representation is required, including mixed packed and structured `cases` branches.
- **Migration:** type-preserving operations on `TypedLogicArray` operands now require the identical `valueCodec` instance. Reuse a shared codec or cross an explicit `packed` boundary to reinterpret compatible bits.
- **Migration:** type-preserving operations reject structure operands with different `runtimeType`s, because the output takes the static type of the first operand. Clone the result with `clone(name: ...)` to keep a subclass type, for example in a `negate()` that returns the receiver's type, rather than returning a base class.
- Added public `cloneTyped()` and `namedTyped()` conveniences for retaining a receiver's static type. `Const.cloneTyped()` remains a literal clone; `Const.namedTyped()` is rejected because a named alias must be driveable.
- Added configurable waveform timescales, recording windows, and output overwrite policies (<https://github.com/intel/rohd/pull/671>).
- Added opt-in `DebugSession` setup for source tracing, netlist and FLC services, and live waveform recording (<https://github.com/intel/rohd/pull/707>).
- Expanded reusable `rohd_devtools_widgets` components for hierarchy browsing, signal formatting, bit expansion, overlays, help, capture, and cross-probing (<https://github.com/intel/rohd/pull/736>).
- Added `rohd_waveform` 0.1.1 client APIs for hierarchy normalization, repository-backed waveform access, caching, readiness, streaming, computed signals, and sub-field/bit-slice waveforms (<https://github.com/intel/rohd/pull/736>).

### Bug Fixes

- Avoid a circular-assignment assertion when merging connected net aliases makes a net-to-net connection redundant during synthesis.
- Made file-free, retained VCD waveform capture available on web platforms for DartPad and other browser workflows (<https://github.com/intel/rohd/issues/273>).
- Preserve four-state `z` values through procedural assignments and muxes, including SystemVerilog’s bitwise merge behavior for unknown mux controls (<https://github.com/intel/rohd/issues/570>).
- Replaced per-wire simulator lifecycle subscriptions with a shared weak wire registry, so discarded elaborations no longer retain callbacks or degrade future simulation ticks (<https://github.com/intel/rohd/issues/708>).
- Prevent truncation diagnostics from throwing on non-finite arithmetic intermediates in Node.
- Fixed default [Case] and [CaseZ] handling of invalid item values: dynamic `x` and `z` patterns now drive `x`, while only literal constant `z` patterns remain CaseZ wildcards (<https://github.com/intel/rohd/issues/102>). Opt-in `Case.exactMatch` instead compares all four states exactly.
- Fixed downstream [Sequential] blocks to capture edges from upstream [Sequential] outputs during the same simulation tick after their producer completes all assignments, restoring clock-divider behavior and correct jointly driven async-reset release (<https://github.com/intel/rohd/issues/191>).
- Omit zero-width ports and their connections from generated SystemVerilog definitions and instantiations, including conditional assignments nested in reset and branch bodies. SystemVerilog vector testbenches also omit scalar zero-width endpoint declarations, connections, stimulus, and checks (<https://github.com/intel/rohd/issues/57>).
- Warn when [Sequential] combines `asyncReset` with a non-constant `resetValues` driver, which can infer independently timed async set and clear pins in synthesis (<https://github.com/intel/rohd/issues/728>).
- Fixed `LogicValue` arithmetic and comparisons with direct `BigInt` operands at widths up to the native integer width, preserving unsigned sign-boundary semantics (<https://github.com/intel/rohd/pull/319>).
- SystemC implementation matching now includes internal signal declarations and child-module types, preventing distinct hierarchical implementations from being incorrectly merged.

- Structured `Mux` output generators now select leaf-by-leaf even when the operands have been widened to `Logic`, preserving typed layouts and avoiding raw-value writes through domain-specific `put` overrides.
- SystemC generation now emits structured mux hierarchies instead of incorrectly treating them as inline scalar gates and omitting their drivers.

- Fixed a netlist pass that could drop connections to module output ports (<https://github.com/intel/rohd/pull/731>).
- Fixed `LogicValue.ofRadixString` round trips with empty separators and separators containing regular-expression metacharacters (<https://github.com/intel/rohd/issues/722>).

### Issue Housekeeping

- Transferred fixed-point support and DSP ergonomics to <https://github.com/intel/rohd-hcl/issues/321> (<https://github.com/intel/rohd/issues/470>).
- Verified that clock/data interface-port registration order does not affect sequential capture (<https://github.com/intel/rohd/issues/318>).
- Superseded the legacy hierarchy-viewer refresh workflow with the Live Debugger's automatic waveform updates, resume backfill, and video snapshots (<https://github.com/intel/rohd/issues/462>).
- Closed stale issue reports whose requested behavior is already implemented, documented, or covered by regression tests:
  - Conditional, simulator, and waveform behavior: <https://github.com/intel/rohd/issues/10>, <https://github.com/intel/rohd/issues/161>, <https://github.com/intel/rohd/issues/162>, <https://github.com/intel/rohd/issues/167>, <https://github.com/intel/rohd/issues/191>, <https://github.com/intel/rohd/issues/313>, <https://github.com/intel/rohd/issues/396>, <https://github.com/intel/rohd/issues/446>, and <https://github.com/intel/rohd/issues/728>.
  - Synthesis, generated output, and navigation: <https://github.com/intel/rohd/issues/57>, <https://github.com/intel/rohd/issues/102>, <https://github.com/intel/rohd/issues/239>, <https://github.com/intel/rohd/issues/424>, <https://github.com/intel/rohd/issues/464>, <https://github.com/intel/rohd/issues/488>, <https://github.com/intel/rohd/issues/523>, <https://github.com/intel/rohd/issues/524>, <https://github.com/intel/rohd/issues/530>, <https://github.com/intel/rohd/issues/544>, <https://github.com/intel/rohd/issues/547>, <https://github.com/intel/rohd/issues/549>, <https://github.com/intel/rohd/issues/553>, <https://github.com/intel/rohd/issues/577>, <https://github.com/intel/rohd/issues/591>, <https://github.com/intel/rohd/issues/596>, <https://github.com/intel/rohd/issues/610>, <https://github.com/intel/rohd/issues/613>, <https://github.com/intel/rohd/issues/619>, and <https://github.com/intel/rohd/issues/734>.
  - Project tooling and hierarchy: <https://github.com/intel/rohd/issues/270>, <https://github.com/intel/rohd/issues/275>, and <https://github.com/intel/rohd/issues/647>.

## 0.6.11

- Added `NetlistSynthesizer` for generating JSON netlists, with configurable synthesis passes, validation, and hierarchy support (<https://github.com/intel/rohd/pull/675>).
- Fixed naming of nested arrays in typed structure ports during synthesis (<https://github.com/intel/rohd/pull/698>).
- Added `DuplicatePortNameException` for duplicate `Interface` port names in all build modes, replacing an assertion that was disabled in release mode (<https://github.com/intel/rohd/pull/694>).
- Added shared waveform data models and service APIs in the independently versioned `rohd_waveform` package (<https://github.com/intel/rohd/pull/681>).
- Added a shared signal value format registry for consistent formatting across DevTools views and snapshots (<https://github.com/intel/rohd/pull/701>).
- Fixed DevTools popup menu styling and interactions with Material UI (<https://github.com/intel/rohd/pull/702>).
- Prepared initial independent pub.dev releases of `rohd_hierarchy`, `rohd_waveform`, and `rohd_devtools_widgets`, each at 0.1.0. See the [release guide](https://github.com/intel/rohd/blob/main/doc/releases.md) for package-specific release and tagging conventions.
- Allowed connected, equivalent `reserved` and `renameable` signals with matching generated base names to share a declaration, including internal signals and port aliases, in generated outputs. Separate aliases may disappear and connected same-name reserved signals no longer cause naming errors; unrelated reserved-name collisions still fail (<https://github.com/intel/rohd/pull/712>).
- Fixed illegal scalar connections to singleton unpacked-array inputs when inlining constants or live signals into generated SystemVerilog (<https://github.com/intel/rohd/pull/714>).
- Added targeted Verilator compilation and two-state vector simulation checks, including a `buildOnly` mode, required in native CI and explicitly skipped locally when Verilator is unavailable (<https://github.com/intel/rohd/pull/714>).
- Improved generated SystemVerilog to inline packed `Logic.assignSubset` connections into submodule inputs (<https://github.com/intel/rohd/pull/711>).
- Fixed a bug where isolated bit drivers could be lost beside collapsed ranges (<https://github.com/intel/rohd/pull/711>).

## 0.6.10

- Improved `Logic.replicate(1)` and same-width `signExtend` to return the original signal, eliminating redundant replication modules and generated SystemVerilog (<https://github.com/intel/rohd/pull/689>).
- Improved simulation performance and generated outputs by avoiding module creation for four-state-safe operations involving `Const`s, zero shifts, and muxes with constant controls (<https://github.com/intel/rohd/issues/429>).
- Enforced that `Const` values cannot be changed through `put` or `inject`, including through another `Logic` driven by a `Const` (<https://github.com/intel/rohd/issues/486>).
- Added per-`Const` preferred radix control for generated literals, normalized `Const` names to reflect their displayed radix, and enhanced `LogicValue.toRadixString` to omit its width and radix decorator or digit separators (<https://github.com/intel/rohd/issues/601>).
- Fixed a bug to prevent stack overflows when synthesizing designs with combinational loops (<https://github.com/intel/rohd/pull/680>).
- Improved generated SystemVerilog to collapse contiguous partial array and range assignments into packed slice assignments when safe (<https://github.com/intel/rohd/pull/676>).
- Added per-direction configuration of explicit or implicit object and data types for generated SystemVerilog ports. Defaults preserve the existing `input logic`, `output logic`, and `inout wire` declarations (<https://github.com/intel/rohd/pull/678>, <https://github.com/intel/rohd/pull/687>).
- Significantly enhanced ROHD DevTools with embedded and standalone VM connections, live hierarchy and signal inspection, filtering, snapshots and export, and cross-probe integration (<https://github.com/intel/rohd/pull/665>).
- Added the `rohd_hierarchy` package for compact hierarchy dictionaries, canonical occurrence addresses, hierarchy search, and netlist adapters (<https://github.com/intel/rohd/pull/653>).
- Added the ROHD VS Code extension with context-aware snippets, Dart Tooling Daemon integration, and source navigation for cross-probing from ROHD viewers (<https://github.com/intel/rohd/pull/670>).
- Improved `Logic.getRange` and `slice` on filled `Const`s to return direct constants instead of constructing `BusSubset` modules (<https://github.com/intel/rohd/pull/677>).
- Improved generated SystemVerilog for concatenations to compact adjacent bit selections into legal slice expressions (<https://github.com/intel/rohd/pull/674>).
- Improved generated SystemVerilog to collapse a variety of intermediate `LogicArray`s and net buses (e.g. from bit-blasting, aggregate connections, `assignSubset`) into inline concatenations on their consuming connections, eliminating unnecessary intermediate declarations, `assign`s, and `net_connect`s when it is safe to do so (<https://github.com/intel/rohd/pull/663>).
- Centralized synthesizer naming so output names in different contexts are more consistent. Generated SystemVerilog signal and instance names may change in designs with name collisions, repeated constants, or mergeable intermediate signals, so tests or downstream scripts that match exact generated identifiers may need updates (<https://github.com/intel/rohd/pull/652>).

## 0.6.9

- Fixed a bug where unnamed or mergeable inOut loop-back connections on a single module could be incorrectly omitted from the generated SystemVerilog (<https://github.com/intel/rohd/pull/655>).
- Improved generated SystemVerilog to avoid duplicate constant declarations and preserve more naming context for `LogicStructure` elements (<https://github.com/intel/rohd/pull/650>).

## 0.6.8

- Fixed a bug where constant assignments or tie-offs could be lost in certain rare scenarios in generated outputs (<https://github.com/intel/rohd/pull/643>).
- Fixed a bug where an unnamed connection between an output and inOut could be incorrectly pruned during SystemVerilog generation, causing confusing error messages (<https://github.com/intel/rohd/pull/644>).
- Fixed typos in various documentation, comments, tutorials, etc. (<https://github.com/intel/rohd/pull/642>).

## 0.6.7

- Significantly improved and simplified generated outputs (including SystemVerilog) by reducing unnecessary signal slicing and concatenation operations and leaving unconnected ports on module instantiations empty (<https://github.com/intel/rohd/pull/638>).
- Enhanced generated SystemVerilog to include annotated bit ranges in comments for concatenations, improving readability and debugability (<https://github.com/intel/rohd/pull/627>).
- Fixed a bug where, in some rare scenarios, partial array assignments could cause missing assignments in generated outputs (<https://github.com/intel/rohd/pull/637>).
- Fixed a bug where non-port `LogicStructure`s that contain elements which are ports could cause incorrect name selection in generated outputs (<https://github.com/intel/rohd/pull/630>).
- Fixed a bug where `packed` on output port `LogicStructure`s being accessed both inside and outside of its parent module could cause build trace failures (<https://github.com/intel/rohd/pull/631>).
- Fixed a bug where one-bit `LogicStructure` ports could generate illegal SystemVerilog with slicing (<https://github.com/intel/rohd/pull/629>).
- Fixed a bug where `LogicValue.ofRadixString` could return incorrect values for invalid inputs instead of throwing an exception (<https://github.com/intel/rohd/issues/616>).
- Fixed behavior of `PairInterface`s so that `driveOther`, `receiveOther`, etc. properly apply recursively to sub-interfaces as well (<https://github.com/intel/rohd/pull/628>).  Note that any code that relied on or expected this missing capability may need to be updated.
- Deprecated `PairInterface.modify` in favor of using `uniquify` on `PairInterface.addSubInterface` (<https://github.com/intel/rohd/pull/620>).
- Optimized simulation performance for some designs that have many glitchy `Conditional`s (<https://github.com/intel/rohd/pull/623>).
- Fixed an error message for SSA checks to be more helpful when illegal signal reuse occurs (<https://github.com/intel/rohd/pull/625>).
- Improved SSA error messages and debugability with additional hierarchy context (<https://github.com/intel/rohd/pull/635>).
- Added the `hierarchicalName` API to `Module` to make it easier to get the full hierarchical name of a module instance (<https://github.com/intel/rohd/pull/635>).
- Improved error messages for `WriteAfterReadException`s to include a trace of conditional assignments involved in the execution (<https://github.com/intel/rohd/pull/624>).

## 0.6.6

- Added `clone`ing for `Interface`s and `Logic`s and APIs that leverage the new capabilities (<https://github.com/intel/rohd/pull/614>).
  - Added a new expectation for `Interface`s and `Logic`s (and derivative classes) to implement a `clone` function, to enable better APIs and reuse in various scenarios.
  - Deprecated `PairInterface.clone` constructor in favor of new `clone` method on `PairInterface` instances.
  - Added new `addTyped*` functions on `Module` which will create a `clone` of original source for ports.  This also supports `LogicStructure`s as ports.
  - Added new `addInterfacePorts` and `addPairInterfacePorts` functions on `Module` which wrap `connectIO` and `pairConnectIO`, respectively, to make adding interfaces on `Module`s easier and more consistent with creation of other ports.
- Updated naming of generated SystemVerilog signals (without `reserved` names) that were part of `LogicStructure`s to include the name of the parent structure as a prefix.
- Added `packed` to base `Logic`, which just returns itself, so that it can safely be called on any `Logic` without first checking the type.
- Fixed a bug related to module selection in the ROHD DevTools Extension (<https://github.com/intel/rohd/pull/612>).

## 0.6.5

- Fixed a bug where zero-value `LogicValue`s could result in `toRadixString()` returning output an empty `String` instead of "0" (<https://github.com/intel/rohd/pull/606>).

## 0.6.4

- Added `setupActions` to `FiniteStateMachine` so that "common" or "default" actions can be grouped in one place instead of repeated in each `State` (<https://github.com/intel/rohd/pull/593>).
- Fixed a bug where `LogicStructure.previousValue` would actually return the *current* `value` instead of the previous one (<https://github.com/intel/rohd/pull/565>).
- Fixed a bug in `Pipeline` where cross-stage references could be incorrectly resolved (<https://github.com/intel/rohd/pull/588>).
- Added `SynthBuilder.multi` to generate outputs (e.g. SystemVerilog) for multiple top-level modules simultaneously, with shared uniquification across them. Deprecated `getFileContents` in favor of `getSynthFileContents` which provides `SynthFileContents` objects with more context than just the `String` contents.  Also, improved modularity and organization of the "synth" infrastructure to make extension to additional generated outputs easier (<https://github.com/intel/rohd/pull/598>).
- Fixed a bug where simulation memory usage could grow unboundedly when `Combinational`s are used (<https://github.com/intel/rohd/pull/602>).
- Enhanced `LogicValue.toRadixString` with more options to make usage easier and more flexible (<https://github.com/intel/rohd/pull/583>).
- Deprecated `Port` in favor of `Logic.port`, making the APIs more consistent (<https://github.com/intel/rohd/pull/575>).

## 0.6.3

- Fixed a bug where `withSet` on `LogicStructure`s could sometimes attempt to access the wrong range, causing unexpected exceptions (<https://github.com/intel/rohd/pull/561>).
- Fixed a bug where `flop` and `FlipFlop` would generate SystemVerilog with an asynchronous reset even if `asyncReset` was set to `false` (<https://github.com/intel/rohd/pull/564>).

## 0.6.2

- Changed addition syntax for generated SystemVerilog to be prettier, while remaining lint-clean (<https://github.com/intel/rohd/issues/444>).
- Fixed a problem where end-of-simulation actions were not executed if an exception occurred during simulation (<https://github.com/intel/rohd/pull/558>).
- Fixed a bug where end-of-simulation actions were not cleared by `Simulator.reset` (<https://github.com/intel/rohd/issues/556>).

## 0.6.1

- Added `Logic.named` and broadened API for `clone` to make duplicating and naming signals more convenient and succinct (<https://github.com/intel/rohd/pull/550>).
- Updated `LogicValue.toRadixString` to gracefully handle invalid values (`x` and `z`) for radix-10 strings, rather than throwing an exception (<https://github.com/intel/rohd/pull/543>).
- Greatly improved error messaging when `Module.build` fails due to a `PortRulesViolationException` (<https://github.com/intel/rohd/pull/541>).
- Fixed a bug where `Module.build` could sometimes fail to properly trace hierarchy through `LogicStructure`s, cause false build failures (<https://github.com/intel/rohd/pull/541>).
- Fixed a bug where `Combinational.ssa` could sometimes fail to properly identify driver logic when `LogicStructure`s were used (<https://github.com/intel/rohd/pull/540>).

## 0.6.0

- Added `LogicNet`, `inOut`s, and `TriStateBuffer` to enable multi-directional wires, ports, and drivers. Includes support for "wire-only" operations supporting multiple drivers.
- Deprecated `CustomSystemVerilog` in favor of `SystemVerilog`, which has similar functionality but supports `inOut` ports, and collapses all ports into a single `ports` argument, as well as some other new features like custom definitions and parameter passthroughs.
- Breaking: `ExternalSystemVerilogModule` and `InlineSystemVerilog` now extend `SystemVerilog` instead of `CustomSystemVerilog`, meaning the `instantiationVerilog` API arguments have been modified.
- Breaking: Increased minimum Dart SDK version to 3.0.0.
- Breaking: `Interface.connectIO` has an additional optional named argument for `inOutTags`.  Implementations of `Interface` which override `connectIO` will need to be updated.
- Fixed a bug where `expressionlessInputs` may not have been honored in non-inline custom SystemVerilog modules.
- Fixed a bug where in some cases an `xor` between two `LogicValue`s could cause an exception due to a false width mismatch.
- Added better checking, error handling, and message when module hierarchy cannot be properly resolved (e.g. self-containing modules, modules within multiple hierarchies).
- Breaking: Updated APIs for `Synthesizer.synthesize` and down the stack to use a `Function` to calculate the instance type of a module instead of a `Map` look-up table.
- Added `srcConnections` API to `Logic` to make it easier to trace drivers of subtypes of `Logic` which contain multiple drivers.
- Improved SystemVerilog generation to be more succinct for array to array assignments.
- Breaking: `Const` constructor updated so that specified `width` takes precedence over the inherent width of a provided `LogicValue` `val`.
- Added flags to support an `asyncReset` option in places where sequential reset automation was already present.
- Breaking: `Sequential` has new added strictness checking when triggers and non-triggers change simultaneously (in the same `Simulator` tick) when it may be unpredictable how the hardware would synthesize or sample the inputs. In these scenarios, `Sequential` will interpret affected inputs as `X`, thus driving `X`s on affected outputs instead of just picking an order. Descriptions that properly imply asynchronous resets are predictable and therefore unaffected.
- Breaking: injected actions in the `Simulator` now occur in the `mainTick` phase. This API will generally continue to work as expected and as it always has, but in some scenarios could slightly change the behavior of existing testbenches.
- Added a new API `Simulator.injectEndOfTickAction` which behaves similarly to `Simulator.injectAction`, except it registers the event to occur at the end of the tick rather than in the main phase. This is useful for some specific simulation situations like cosimulation, but not generally expected to be used for "normal" testbench development.
- Breaking: `Simulator.run` now yields execution of the Dart event loop prior to beginning the simulation. This makes actions taken before starting the simulation more predictable, but may slightly change behavior in existing testbenches that relied on a potential delay.
- Improved error and exception messages.
- Various performance enhancements.
- Fixed a bug where asynchronous events could sometimes show up late in generated waveforms from `WaveDumper`.
- Added support for negative edge triggers to `Sequential.multi` for cases where synthesis may interpret an inverted `posedge` as different from a `negedge`.
- Fixed a bug where `resetValues` would not take effect in `Pipeline`s.
- Fixed a bug where a multi-triggered `Sequential` may not generate X's if one trigger is valid and another trigger is invalid.
- Fixed bugs related to array signal discovery during the build process that, while they do not affect functionality or generated SystemVerilog, could provide incomplete information related to the contents of Modules from an API perspective.
- Fixed bugs where generated SystemVerilog could have parameter declaration or assignment sections that were empty, which is illegal SystemVerilog and would cause build errors (<https://github.com/intel/rohd/pull/498>).
- Fixed a bug where sometimes `getRange` on `LogicStructure`s and `LogicArray`s could access the wrong set of signals (<https://github.com/intel/rohd/pull/499>).
- Add the `assignSubset` API to `Logic` and `LogicStructure` which behave similarly to the already-present API in `LogicArray` (<https://github.com/intel/rohd/pull/502>).
- Added convenience APIs for accessing the original sources external to a `Module` for `input`s and `inOut`s (<https://github.com/intel/rohd/pull/503>).
- Added functionality to `LogicValue` to enable conversion to and from various different radix strings.
- Fixed bugs related to the handling of errors which cause the `Simulator` to halt (<https://github.com/intel/rohd/pull/515>).

## 0.5.3

- Added beta version of the ROHD DevTools Extension to aid in ROHD hardware debug by displaying module hierarchy and signal information visually and interactively (<https://github.com/intel/rohd/pull/435>).
- Added absolute value (`abs()`) to both `Logic` and `LogicValue` (<https://github.com/intel/rohd/pull/442>).
- Added `assignSubset` for performing an assignment on a subset of a `LogicArray` (<https://github.com/intel/rohd/pull/456>).
- Made conditional assignments more optimistic with partially invalid values (<https://github.com/intel/rohd/pull/459>).
- Upgraded the simulator to support cancelling actions and registering actions at the current time (<https://github.com/intel/rohd/pull/468>).
- Fixed a bug where SystemVerilog generation could mishandle naming collisions between `Logic`s and `LogicArray`s (<https://github.com/intel/rohd/pull/473>).
- Added new checks to help catch SystemVerilog generation issues in cases where built-in functionality is overridden.

## 0.5.2

- Added APIs for accessing indices of a `List<Logic>` using another `Logic`: `Logic.selectFrom` and `List<Logic>.selectIndex` (<https://github.com/intel/rohd/pull/438>).
- Added/fixed support for compiling ROHD to JavaScript via bug fixes, compile-time arithmetic precision consideration, and testing (<https://github.com/intel/rohd/pull/445>).
- Added `isZero` to `LogicValue`.
- Improved `Pipeline` abstraction via bug fixes, better error checking, improved documentation, and new APIs (<https://github.com/intel/rohd/pull/447>).
- Improved performance of construction of `Combinational.ssa` (<https://github.com/intel/rohd/pull/443>).
- Updated `Simulator.endSimulation` API to return a `Future` which completes once the simulation has ended (<https://github.com/intel/rohd/pull/455>).
- Fixed bugs where certain non-synthesizable function calls on `LogicStructure`s (e.g. for verification) could add additional hardware (which did not affect functionality) and also cause unexpected behavior on `previousValue` (<https://github.com/intel/rohd/issues/457>).
- Fixed bugs where certain APIs on `Logic` (e.g. `changed`, `previousValue`) could have incorrect behavior after a `Simulator.reset` (<https://github.com/intel/rohd/pull/458>).
- Fixed a bug where `LogicValue.clog2` was inaccurate in rare scenarios.
- Fixed a bug that caused a crash when comparing certain `LogicValue`s.
- Fixed a bug where conversions between `BigInt`s and `LogicValue`s could result in incorrect arithmetic operations.
- Fixed a bug where `FiniteStateMachine`-generated mermaid diagrams were missing "default next state" cases (<https://github.com/intel/rohd/pull/454>).
- Allowed generated SystemVerilog to contain assignments to `z` (floating) if explicitly connected to a constant `z` (<https://github.com/intel/rohd/pull/441>).

## 0.5.1

- Fixed bugs and improved controllability around naming of internal signals and collapsing of inlineable functionality, leading to significantly more readable generated SystemVerilog (<https://github.com/intel/rohd/pull/439>).
- Fixed a bug where identical module definitions with different reserved definition names would merge incorrectly in generated outputs(<https://github.com/intel/rohd/issues/345>).
- Improved organization of port and internal signal declarations in generated outputs.
- Fixed bugs where generated SystemVerilog could flag lint issues due to unsafe truncation of signals in cases like `+` and `<<` (<https://github.com/intel/rohd/pull/423>).

## 0.5.0

- Added `LogicArray` for N-dimensional packed and unpacked (and mixed) arrays. Added `LogicStructure` for grouping sets of related signals together in a convenient way (<https://github.com/intel/rohd/pull/375>).
- Added a `ConditionalGroup` which can group a collection of other `Conditional`s into one `Conditional` object.
- Breaking: some APIs which previously returned `ConditionalAssign` now return a `Conditional`, such as the `<` operator for `Logic`.
- Updated `LogicValue.of` which now accepts a `dynamic` input and tries its best to build what you're looking for. Added `LogicValue.ofIterable` to replace the old `LogicValue.of`.
- Added `previousValue` to `Logic` to make testbench and modelling easier for things like clock edge sampling.
- Breaking: Modified the way `Combinational` sensitivities are implemented to improve performance and prevent some types of simulation/synthesis mismatch bugs. Added `Combinational.ssa` as a method to safely build procedural logic. `Combinational` will now throw fatal exceptions in cases of "write after read" violations. (<https://github.com/intel/rohd/pull/344>)
- Deprecated `getReceivers`, `getDrivers`, and `getConditionals` in always blocks like `Combinational` and `Sequential` in favor of simpler and more efficient APIs `receivers`, `drivers`, and `conditionals`.
- Breaking: shorthand notation APIs for `incr`, `decr`, `mulAssign`, and `divAssign` have been modified.
- Replaced `IfBlock` with `If.block` (deprecated `IfBlock`).
- Replaced `StateMachine` with `FiniteStateMachine` (deprecated `StateMachine`).
- Added support for multi-trigger (e.g. async reset) to abstractions like `FiniteStateMachine` and `Pipeline`. Deprecated `clk` on `FiniteStateMachine` and `Pipeline`.
- Added ability to generate an FSM diagram in mermaid from a `FiniteStateMachine`.
- Added `PairInterface` to make it easier to build and use simple `Interface`s.
- Breaking: `connectIO` in `Interface` now accepts `Iterable`s instead of only `Set`s.
- Improved numerous `Exception`s throughout to provide more specific information about errors and make them easier to catch and handle.
- Upgraded some operations to avoid generating unnecessary hardware and SystemVerilog when configured to leave a signal unchanged (e.g. `getRange`, `concat`, `slice`, etc.).
- Added extension to generate randomized `LogicValue`s from a `Random`.
- Added replication operations to `LogicValue` and `Logic`.
- Added `equalsWithDontCare` to `LogicValue` for comparisons where invalid bits are "don't-care".
- Improved timestamps in generated outputs to make timezones apparent.
- Added the `flop` function to construct `FlipFlop`s in an easier way.
- Added the `cases` function to construct simple `Case` statements in an easier way.
- Added APIs for configuring reset and reset values in `Sequential` and flip flops.
- Added APIs for adding an enable to flip flops.
- Implemented a variety of performance enhancements for both build and simulation.
- Added `tryInput` and `tryOutput` to `Module` and `tryPort` to `Interface` to more easily handle conditionally present ports by leveraging Dart's `null` safety by returning `null` if the port does not exist (instead of an exception).
- Added `gt` and `gte` to `Logic` to make APIs more consistent.
- Added `clog2` to `LogicValue`.
- Added `neq` and `pow` to both `Logic` and `LogicValue`.
- Made `LogicValue` implement `Comparable`, enabling things like sorting.
- Enabled `WaveDumper` to recursively create necessary directories for specified output paths.
- Fixed a bug where ports could be created with an empty string as the name (<https://github.com/intel/rohd/issues/281>).
- Fixed a bug where generated SystemVerilog for arithmetic shift-right operations would sometimes be incorrect (<https://github.com/intel/rohd/issues/295>).
- Fixed a bug where `SynthBuilder` would not flag an error when run on a `Module` that hadn't yet been built (<https://github.com/intel/rohd/issues/246>).
- Disallowed signals from being connected directly to themselves in a combinational loop.
- Fixed a bug where non-synthesizable deposits on undriven signals could affect the generated output SystemVerilog by inserting a non-floating constant (<https://github.com/intel/rohd/issues/254>).
- Reinstated an accidentally removed exception for when signal width mismatch occurs (<https://github.com/intel/rohd/issues/311>).
- Fixed a bug where indexing a constant value could generate invalid SystemVerilog.
- Fixed a bug where constants and values that could be interpreted as negative 64-bit values would sometimes generate a `-` sign in output SystemVerilog.
- Fixed bugs so `If`s that are illegally constructed throw an `Exception` (<https://github.com/intel/rohd/issues/382>).
- Fixed a bug where `FiniteStateMachine` could create an inferred latch (<https://github.com/intel/rohd/pull/390>).
- Fixed an issue where `Case` statements with multiple matches would throw an `Exception` instead of driving `x` on the output, which could cause spurious crashes during glitch simulation (<https://github.com/intel/rohd/issues/107>).
- Fixed a number of bugs related to logical, shift, math, and comparison operations related to width and sign interpretation.
- Fixed a bug where `Case` and `CaseZ` would not use the properly edge-sampled value in `Sequential` blocks (<https://github.com/intel/rohd/issues/348>).
- Fixed bugs where logic that is driven by floating signals would sometimes drive `z` instead of `x` on outputs (<https://github.com/intel/rohd/issues/235>).

## 0.4.2

- Added a GitHub Codespace to the repository as a quick way to experiment with ROHD without any environment setup.
- Added `Conditional` operations similar to `++x` (`incr`), `--x` (`decr`), `x *=` (`mulAssign`), and `x /=` (`divAssign`) to `Logic` (<https://github.com/intel/rohd/issues/141>).
- Fixed a bug where generated SystemVerilog could perform index accesses on single-bit signals (<https://github.com/intel/rohd/issues/204>).
- Expanded capability to construct single-`Conditional` more succinctly via `Else.s` (<https://github.com/intel/rohd/issues/225>).
- Fixed a bug where sensitivities for `Combinational`s were excessively pessimistic (<https://github.com/intel/rohd/issues/233>).
- Improved exceptions raised by `Logic.put` to include context on which signal was affected to help with debug (<https://github.com/intel/rohd/pull/243>).
- Optimized `WaveDumper` to only periodically write data to the VCD file to improve performance (<https://github.com/intel/rohd/pull/242>).
- Made `endIndex` in `getRange` an optional positional argument with a default value of `width`, enabling a more convenient method for collecting all bits from some index until the end (<https://github.com/intel/rohd/issues/228>).
- Added an exception in cases where names of interface ports are invalid/unsanitary (<https://github.com/intel/rohd/issues/234>).
- Upgraded the `Simulator` so that it would `await` asynchronous registered actions (<https://github.com/intel/rohd/pull/252>).
- Deprecated `Logic.hasValidValue` and `Logic.isFloating` in favor of similar operations on `Logic.value` (<https://github.com/intel/rohd/issues/198>).
- Added `Logic.isIn`, which generates logic computing whether the signal is equal to any values in a (optionally mixed) list of constants or other signals (<https://github.com/intel/rohd/issues/7>).

## 0.4.1

- Fixed a bug where `Module`s could have invalid names in generated SystemVerilog (<https://github.com/intel/rohd/issues/138>).
- Fixed a bug where `Logic`s could have invalid names in generated SystemVerilog.
- Added a feature allowing access of an index of a `Logic` via another `Logic` (<https://github.com/intel/rohd/issues/153>).
- Fixed a bug where multiple sequential driver issues might not be caught during ROHD simulation (<https://github.com/intel/rohd/issues/114>).
- Improved `Exception`s in ROHD with better error messages and more granular exception types to make handling easier.
- Improved generated SystemVerilog for sign extension and added capability for replication (<https://github.com/intel/rohd/issues/157>).
- Fixed a bug where signal names and module instance names could collide in generated SystemVerilog (<https://github.com/intel/rohd/issues/205>).
- Fixed a bug where in some cases modules might not be properly detected as sub-modules, leading to erroneous omission in generated outputs.
- Added capability to perform modulo and shift operations on `Logic` via a constant values (<https://github.com/intel/rohd/pull/208>).
- Completed a fix for a bug where shifting a `Logic` by a constant would throw an exception (<https://github.com/intel/rohd/issues/170>).
- Modified the mechanism by which signal propagation occurs between `Logic`s so that connected `Logic`s share an underlying value-holding entity (<https://github.com/intel/rohd/pull/199>).  One significant implication is that modifying a value of a `Logic` (e.g. via `put` or `inject`) will now affect the value of both downstream *and* upstream connected `Logic`s instead of only downstream.  This change also can significantly improve simulation performance in connection-heavy designs.  Additionally, this change helps mitigate an issue where very long combinational chains of logic can hit the stack size limit (<https://github.com/intel/rohd/issues/194>).
- Fixed a bug where large unsigned values on `LogicValue`s would convert to incorrect `int` values (<https://github.com/intel/rohd/issues/212>).
- Added an extension on `BigInt` to perform unsigned conversion to an `int`.
- Added a capability to construct some `Conditional` types (e.g. `If`) which have only a single `Conditional` more succinctly (<https://github.com/intel/rohd/issues/12>).
- Optimized some operations in `LogicValue` for performance (<https://github.com/intel/rohd/pull/215>).
- Added a shortcut to create a 0-width `LogicValue` called `LogicValue.empty` (<https://github.com/intel/rohd/issues/202>).
- Fixed a bug where equal `LogicValue`s could have unequal hash codes (<https://github.com/intel/rohd/issues/206>).  The fix also improved internal representation consistency for `LogicValue`s, which could provide a significant performance improvement when wide values are used often.

## 0.4.0

- Fixed a bug where generated SystemVerilog could apply bit slicing to an expression (<https://github.com/intel/rohd/issues/163>).
- Fixed a bug where constant collapsing in SystemVerilog could erroneously remove constant assignments (<https://github.com/intel/rohd/issues/159>).
- Fixed a bug where `Combinational` could have an incomplete sensitivity list causing incorrect simulation behavior (<https://github.com/intel/rohd/issues/158>).
- Significantly improved simulation performance of `Combinational` (<https://github.com/intel/rohd/issues/106>).
- Upgraded and made lints more strict within ROHD, leading to some quality and documentation improvements.
- Added a feature allowing negative indexing to access relative to the end of a `Logic` or `LogicValue` (<https://github.com/intel/rohd/issues/99>).
- Breaking: Increased minimum Dart SDK version to 2.18.0.
- Fixed a bug when parsing unsigned large binary integers (<https://github.com/intel/rohd/issues/183>).
- Exposed `SynthesisResult`s from the `SynthBuilder`, making it easier to generate SystemVerilog modules into independent files (<https://github.com/intel/rohd/issues/172>).
- Breaking: Renamed `topModuleName` to `definitionName` in `ExternalSystemVerilogModule` (<https://github.com/intel/rohd/issues/169>).
- Added the `mux` function as a shortcut for building a `Mux` and returning the output of it (<https://github.com/intel/rohd/issues/13>).
- Deprecation: Improved naming of ports on basic gates, old port names remain accessible but deprecated for now (<https://github.com/intel/rohd/issues/135>).
- Fixed list of reserved SystemVerilog keywords for sanitization (<https://github.com/intel/rohd/issues/168>).

## 0.3.2

- Added the `StateMachine` abstraction for finite state machines.
- Added support for the modulo `%` operator.
- Added ability to register actions to be executed at the end of the simulation.
- Modified the `WaveDumper` to write to the `.vcd` file asynchronously to improve simulation performance while waveform dumping is enabled (<https://github.com/intel/rohd/issues/3>)

## 0.3.1

- Fixed a bug (introduced in v0.3.0) where `WaveDumper` doesn't properly dump multi-bit values to VCD (<https://github.com/intel/rohd/issues/129>).

## 0.3.0

- Breaking: Merged `LogicValue` and `LogicValues` into one type called `LogicValue`.
- Deprecation: Aligned `LogicValue` to `Logic` by renaming `length` to `width`.
- Breaking: `Logic.put` no longer accepts `List<LogicValue>`; concatenate it together instead.
- Deprecated `Logic.valueInt` and `Logic.valueBigInt`; instead use equivalent functions on `Logic.value`.
- Deprecated `bit` on both `LogicValue` and `Logic`; instead just check `width`.
- Added ability in `LogicValue.toString` to decide whether or not to include the width annotation through `includeWidth` argument.
- Fixed a bug related to zero-width construction of `LogicValue`s (<https://github.com/intel/rohd/issues/90>).
- Fixed a bug where generated constants in SystemVerilog had no width, which can cause issues in some cases (e.g. concatenations) (<https://github.com/intel/rohd/issues/89>)
- Added capability to convert binary strings to ints with underscore separators using `bin` (<https://github.com/intel/rohd/issues/56>).
- Added `getRange` and `reversed` on `Logic` and `slice` on `LogicValue` to improve consistency.
- Using `slice` in reverse-index order now reverses the order.
- Added the ability to extend signals (e.g. `zeroExtend` and `signExtend`) on both `Logic` and `LogicValue` (<https://github.com/intel/rohd/issues/101>).
- Improved flexibility of `IfBlock`.
- Added `withSet` on `LogicValue` and `Logic` to make it easier to assign subsets of signals and values (<https://github.com/intel/rohd/issues/101>).
- Fixed a bug where 0-bit signals would sometimes improperly generate 0-bit constants in generated SystemVerilog (<https://github.com/intel/rohd/issues/122>).
- Added capability to reserve instance names, as well as provide and reserve definition names, for `Module`s and their corresponding generated outputs.

## 0.2.0

- Updated implementation to avoid `Iterable.forEach` to make debug easier.
- Added `ofBool` to `LogicValue` and `LogicValues` (<https://github.com/intel/rohd/issues/34>).
- Breaking: updated `Interface` API so that `getPorts` returns a `Map` from port names to `Logic` signals instead of just a list, which makes it easier to work with when names are uniquified.
- Breaking: removed `setPort` from `Interface`.  Use `setPorts` instead.
- Deprecated legacy global concatenation functions and replaced them with extensions on `List`s of certain types including `Logic`, `LogicValue`, and `LogicValues` (<https://github.com/intel/rohd/issues/70>).
- Breaking: renamed `ExternalModule` to `ExternalSystemVerilogModule` since it is specifically for SystemVerilog.
- Breaking: made `topModuleName` a required named parameter in `ExternalSystemVerilogModule` to reduce confusion.
- Added `simulationHasEnded` bool to `Simulator`.
- Updated `Simulator` to allow for injected actions to return `Future`s which will be `await`ed.
- Fixed bug where `Simulator` warns about maximum simulation time when not appropriate.
- Fixed a bug where `ExternalSystemVerilogModule` could enter infinite recursion.
- Some improvements to `SimCompare` to properly check values at the end of a tick and support a wider variety of values in `Vector`s.
- Fixed a bug related to `Sequential` signal sampling where under certain scenarios, signals would pass through instead of being flopped (<https://github.com/intel/rohd/issues/79>).
- Deprecated a number of `from` functions and replaced them with `of` to more closely follow Dart conventions (<https://github.com/intel/rohd/issues/72>).

## 0.1.2

- Optimized construction of `LogicValues` to improve performance
- Renamed `FF` to `Sequential` (marked `FF` as deprecated) (breaking: removed `clk` signal)
- Added `Sequential.multi` for multi-edge-triggered blocks (<https://github.com/intel/rohd/issues/42>)
- Improved exception and error messages (<https://github.com/intel/rohd/issues/64>)

## 0.1.1

- Fix `Interface.connectIO` bug when no tags specified (<https://github.com/intel/rohd/issues/38>)
- Fix uniquified `Interface.getPorts` bug (<https://github.com/intel/rohd/issues/59>)

## 0.1.0

- The first formally versioned release of ROHD.
