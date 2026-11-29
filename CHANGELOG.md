# Changelog

All notable changes to this project will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.0.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [0.13.0] - 2026-11-30

### Added

- **Interactive Styled Select Menus (`utils.interactive`)**:
  - Added `SelectMenu` and `select(io, items, config)` for single-option selection using **Up/Down** arrow keys, **j/k**, **Enter** to submit, and **Esc / Ctrl+C** to cancel (`error.Cancelled`).
  - Added `MultiSelectMenu` and `multiSelect(allocator, io, items, config)` with **Space** to toggle options and **Enter** to confirm.
  - Added `SelectConfig` with customizable pointer/checkbox glyphs, ANSI styles (`prompt_styles`, `active_styles`, `inactive_styles`, `checked_styles`, `hint_styles`), `wrap_around`, and `no_color` mode.
  - Added cross-platform raw terminal handling (Win32 `ReadConsoleInputW` / `SetConsoleMode` on Windows, `termios` on POSIX) with automatic terminal and cursor restoration.
- **Example & Build Step**: Added `examples/interactive.zig` and a `zig build run_interactive` step in `build.zig`, plus documentation in `README.md`.
- **Tests**: Added unit tests covering ANSI key parsing, `SelectMenu` navigation/rendering, and `MultiSelectMenu` toggling/selection (32/32 tests passing).

## [0.12.0] - 2026-11-29

### Added

- **Subcommands & Command Aliases**: Added `aliases` and `subcommands` fields to `CLICommand` along with fluent `.alias()` and `.subcommand()` methods on `CommandBuilder`, with automatic option merging along the command chain.
- **Standard CLI Parsing**: Added support for inline `--opt=value` / `-o=value` syntax, combined short boolean flags (e.g. `-vD`), `--` end-of-options delimiter, negative numeric option values, and `error.UnknownOption` (configurable via `Parser.allow_unknown_options`).
- **Zero-Allocation Styled Output**: Added `Color.Style.code()`, `Color.writeColored()`, `terminal.eprintColored()`, and `terminal.writeColored()`.
- **Help & Embedding Enhancements**: Added `CLIBuilder.renderHelp()`, `CLIBuilder.renderCommandHelp()`, `CLIBuilder.out_writer` (for custom output/testing), `CLIBuilder.no_color` mode, and deterministic insertion-order command listing. Command help now displays aliases, subcommands, option choices, and global options.
- **Stateful `ProgressBar`**: Added reusable `utils.Animation.ProgressBar` (`init`, `update`, `increment`, `render`, `finish`).
- **Formatting**: Added terabyte (`TB`) support to `utils.format.formatBytes`.
- **Test Coverage**: Wired up full submodule test discovery via `std.testing.refAllDecls` in `src/root.zig` and `src/utils/root.zig`, expanding the suite to 28 leak-checked tests.

### Changed

- **Performance**: Replaced double-pass CLI parsing with a zero-allocation `preScan()` + single-pass `Parser.parse()`, eliminated per-call `std.heap.page_allocator` allocations in `terminal.printColored`, and switched help output to single-buffer flushing.
- **Safe `CommandBuilder` Ownership**: Refactored `CommandBuilder` to value-based chaining where `finalize()` transfers ownership of allocated option, alias, and subcommand slices directly to `CLIBuilder` (freed in `CLIBuilder.deinit()`).
- **Terminal I/O**: Switched `terminal.readInput`, `readInputNum`, `select`, and `confirm` prompts to stdout (with errors on stderr), replaced recursion in `confirm` with a loop, and stopped stripping valid characters in `readLine`.
- **Error Handling**: `Parser` now returns typed `ParseError` values instead of calling `std.process.exit(1)`.

### Fixed

- Fixed double-free, dangling cache keys, and null-alias panics in `Parser`.
- Fixed token advancement bugs where long options double-consumed values as positional args, short boolean flags skipped following tokens, adjacent long flags were misparsed, and numeric strings were rejected for `.string` options.
- Fixed out-of-bounds panic in `CLIBuilder.parse` when invoked with flags only (no command).
- Fixed dangling stack pointers in `CommandBuilder` fluent chains.
- Fixed Zig `0.16.0` compatibility in `utils.Spinner` and fixed `CLIUtils.takeNumber` return type (`!f64`).
- Fixed data race and undefined-behavior stop handling in `Animation.spin` using `std.Io.Mutex`.

### Breaking Changes

- `CLIBuilder.parse(argv)` no longer takes the `builder_commands` second parameter; `CommandBuilder.finalize()` now returns `!void`.
- `CLIBuilder.setGlobalOptions()`, `addCommand()`, and `option()` now return `!void` instead of swallowing allocation errors.
- `CLIBuilder.action()` and `setInteractive()` (unused/broken) and stale interface structs in `types.zig` have been removed.
- `utils.Spinner.init(io, message)` now takes `std.Io` and returns `Spinner` directly.
- `CLIUtils.takeNumber` now returns `!f64` instead of `![]const u8`.
- `CommandContext.args` is now `[]const []const u8`.

### [0.10.0] - 2026-05-05

Fix Windows console encoding and improve error handling

- Fix Windows console encoding by using `SetConsoleOutputCP` instead of `SetConsoleCP`
- Update `setWinConsole` function to use `callconv(.winapi)` instead of `callconv(.WinApi)`
- Migrate to zig `0.16.0`
- Bump version to 0.10.0 and minimum Zig version to 0.16.0
- Refactor `CLIBuilder` and `CommandContext` to hold `std.process.Init`
- Update `Parser`, `Animation`, and `Terminal` utilities to use `std.Io`
- Update `CommandContext` to include `arg_count` and `init`
- Update `examples/plain.zig` and `examples/factory.zig` to reflect API changes

### [0.9.0] - 2026-04-04

Modularize color handling and update print API

Extract the `Color` enum into a dedicated `color.zig` module and
update `printColored` to support multiple styles via a slice of
`Color.Style`. This refactor also includes cleaning up error logging
in the terminal utility and centralizing color logic.

- move `Color` enum to `src/utils/color.zig`
- update `printColored` signature to accept `[]const Color.Style`
- refactor `cli_builder.zig` and `parser.zig` to use new style slice API
- implement `printOption` in `cli_builder.zig` to reduce duplication

### [0.8.0] - 2026-01-26

### Changed

- Updated `CommandContext` struct to include `name` and `version` fields, providing access to the cli name and version in the context of command execution.

### Fixed

- Fixed memory leaks in `validateOptions` function, ensuring that any errors returned by the function properly deallocate any allocated memory, preventing potential memory leaks.

## [0.7.0] - 2026-01-04

### Added

- `precision` parameter to `formatNumber` function in `utils/format.zig`.

### Changed

- `formatNumber` function signature updated to include an optional `precision` parameter. The function now accepts a `usize` value for the desired number of decimal places in the formatted output.

### Breaking Changes

- `formatNumber` function signature changed. The function now accepts an additional `precision: usize` parameter.

### Tests

- Added test cases to verify the precision parameter handling in `formatNumber`.

## [0.5.0] - 2025-12-05

### Added

- New **formatting utility function** in `utils/format.zig` to extend available text rendering capabilities.

### Fixed

- **Linux Stability Fix:** Correctly initialize the `value` variable as `.undefined` in `cli-builder.zig` to prevent a runtime error ("calling switch on corrupt data") on certain Linux systems when the variable was left uninitialized.

### Changed

- Improved CLI help output by conditionally rendering the "**Options:**" heading. The heading is now only displayed when the command actually has options defined, leading to cleaner help messages.

## [0.4.0] - 2025-12-01

### Changed

- Renamed the `ActionArg` struct to `CommandContext` for improved clarity and consistency in the CLI builder API. This affects action function signatures, type exports, and example code.  
  **Breaking Change**: Update all instances of `ActionArg` to `CommandContext` in your codebase.

## [0.3.1] - 2025-12-01

### Changed

- Refactored CLI parsing to improve memory management and prevent potential leaks.
- Reorganized `defer` usage in `cli_builder.zig` to ensure consistent resource cleanup.
- Added `errdefer` handling in `parser.zig` for proper deallocation during error scenarios.

## [0.3.0] - 2025-11-04

## Update

- **terminal.zig**:
  - Renamed `read` function to `readLine` for clarity
  - Update input filtering to allow additional characters

## [0.2.3] - 2025-11-01

## Updated

- **terminal.zig**: Added a `toLower` parameter to `read` function to convert strings to lowercase

## [0.2.0] - 2025-10-25

### Added

- **Allocator Field in ActionArg**: Added `allocator` field to `ActionArg` struct for improved memory management in action handlers
- **CLI Utilities Module**: New `cli_utils.zig` module with utility functions (`takeBool`, `takeString`, `takeNumber`) for type-safe value extraction in CLI action functions

### Changed

- **Module Renaming**: Renamed `stdout` module to `terminal` across utils and core files for better naming consistency
- **Parser Improvements**: Enhanced boolean option handling in the parser
- **Project Metadata**: Updated version to 0.2.0 and refreshed project metadata

### Removed

- **Deprecated Install File**: Removed `install.zig` file and associated functionality

## [0.1.4] - 2025-09-25

### Added

- **Global Options Support**: Added `setGlobalOptions()` method to automatically include help (`-h`, `--help`) and version (`-V`, `--version`) flags for all commands
- **Factory Pattern**: Introduced fluent API for building commands using `command().option().action().finalize()` chain
- **Multiple Option Types**: Support for `bool`, `string`, and `number` option types
- **Enhanced Help System**: Command-specific help with `--help` flag, displaying usage and options for individual commands
- **Option Validation**: Automatic validation of required options and type checking
- **Global Option Merging**: Global options are now merged with command-specific options during parsing

### Changed

- **Action Handler Signature**: Updated action handlers to use `fn (ActionArg) anyerror!void` signature with structured `ActionArg` containing `args` and `options`
- **Parse Method**: Modified `parse()` method to accept optional `builder_commands` parameter for factory pattern support

### Breaking Changes

- **Commander Removed**: The previous `Commander` API has been **removed** and replaced with the new **`CLIBuilder`**.
  - Old usage with `ziglet.Commander` has been removed.
  - Use `ziglet.CLIBuilder` for creating and managing commands.
- **API Changes**: The `parse()` function now requires a second parameter `builder_commands: ?[]const *CommandBuilder` when using factory pattern
- **Action Functions**: All command action functions must now accept `ActionArg` struct instead of separate args and options parameters
- **Option Definition**: Options are now defined using `CLIOption` struct with more structured fields

### Examples

- Added comprehensive examples in `examples/` directory demonstrating global options, multiple commands, and factory pattern usage

#### Previous usage (Commander)

```zig
var commander = try ziglet.Commander.init(allocator, "example-cli", "0.1.0", null);
defer commander.deinit();

try commander.addCommand("greet", "Greet someone", greetFn, null);
try commander.checkArgs();
try commander.executeCommand();
```

#### New usage (CLIBuilder)

```zig
var cli = CLIBuilder.init(allocator, "example-cli", "0.1.0", "A simple example CLI using CLIBuilder.");
defer cli.deinit();

cli.setGlobalOptions();

cli.addCommand(.{
    .name = "greet",
    .description = "Greet someone",
    .action = greet,
    .options = cli.defOptions(&.{
        .{
            .name = "name",
            .alias = "n",
            .type = .string,
            .required = true,
            .description = "Name to greet",
        },
    }),
});

try cli.parse(args, null);
```
