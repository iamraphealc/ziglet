# Ziglet

A concise and powerful CLI builder for Zig.

## ✨ Features

- Add and organize custom commands with ease
- Execute commands with `parse` built into Ziglet
- Minimal dependencies, maximum speed
- Built in Zig for clarity, performance, and control

## 📚 How to Use

1. Fetch the package:

```bash
zig fetch --save git+https://github.com/Kingrashy12/ziglet
```

2. Add the module to your `build.zig`:

```zig
  // Add the ziglet dependency
  const ziglet = b.dependency("ziglet", .{});

  // Add the ziglet module to the executable
  exe.root_module.addImport("ziglet", ziglet.module("ziglet"));
```

3. Import and use in your code:

### Basic Usage

```zig
const std = @import("std");
const ziglet = @import("ziglet");
const CommandContext = ziglet.BuilderTypes.CommandContext;
const CLIBuilder = ziglet.CLIBuilder;

pub fn main(init: std.process.Init) !void {
    const arena = init.arena;
    const allocator = init.gpa;
    const args = try init.minimal.args.toSlice(arena.allocator());

    var cli = CLIBuilder.init(allocator, init, "my-cli", "0.1.0", "A simple CLI example");
    defer cli.deinit();

    // Add a command with options
    try cli.addCommand(.{
        .name = "greet",
        .description = "Greet someone",
        .action = greet,
        .options = cli.defOptions(&.{.{
            .name = "name",
            .alias = "n",
            .type = .string,
            .required = true,
            .description = "Name to greet",
        }}),
    });

    try cli.parse(args);
}

fn greet(ctx: CommandContext) !void {
    const name = ctx.options.get("name");

    if (name) |n| {
        std.debug.print("Hello, {s}!\n", .{n.string});
    }
}
```

### Global Options

Ziglet supports global options that apply to all commands:

```zig
// ... (same setup as above)

var cli = CLIBuilder.init(allocator, init, "example-cli", "1.0.0", "A CLI with global options");
defer cli.deinit();

// Enable global options (adds --help and --version automatically)
try cli.setGlobalOptions();

// Add a global option
try cli.option(.{
    .alias = "v",
    .name = "verbose",
    .type = .bool,
    .description = "Enable verbose output",
});

// Add commands that can access global options
try cli.addCommand(.{
    .name = "greet",
    .description = "Greet someone",
    .action = greet,
    .options = cli.defOptions(&.{.{
        .name = "name",
        .alias = "n",
        .type = .string,
        .required = true,
        .description = "Name to greet",
    }}),
});

try cli.parse(args);

// In your action function, access both global and command options
fn greet(ctx: CommandContext) !void {
    const verbose = ctx.options.get("verbose");
    const name = ctx.options.get("name");

    if (verbose) |v| if (v.bool) {
        std.debug.print("Verbose mode enabled.\n", .{});
    }

    if (name) |n| {
        std.debug.print("Hello, {s}!\n", .{n.string});
    }
}
```

### Factory Pattern (Fluent API)

For a more fluent and readable way to build commands:

```zig
// ... (same setup as above)

var cli = CLIBuilder.init(allocator, init,"my-cli", "0.1.0", "Factory builder example");
defer cli.deinit();

try cli.setGlobalOptions();

// Global option
try cli.option(.{
    .alias = "v",
    .name = "verbose",
    .type = .bool,
    .description = "Enable verbose output",
});

// Build commands using fluent API
try cli.command("greet", "Greet someone")
    .alias("g")
    .option(.{
        .alias = "n",
        .name = "name",
        .required = true,
        .type = .string,
        .description = "Name to greet",
    })
    .action(greet)
    .finalize();

try cli.command("calc", "Calculate sum of two numbers")
    .option(.{
        .alias = "a",
        .name = "a",
        .required = true,
        .type = .number,
        .description = "First number",
    })
    .option(.{
        .alias = "b",
        .name = "b",
        .required = true,
        .type = .number,
        .description = "Second number",
    })
    .action(calc)
    .finalize();

// Command without options
try cli.command("status", "Show status")
    .action(status)
    .finalize();

try cli.parse(args);

fn greet(ctx: CommandContext) !void {
    const name = ctx.options.get("name");
    std.debug.print("Greeting someone from '{s}'.\n", .{ctx.name});

    if (name) |n| {
        std.debug.print("Hello, {s}!\n", .{n.string});
    }
}

fn calc(ctx: CommandContext) !void {
    const a_opt = ctx.options.get("a");
    const b_opt = ctx.options.get("b");

    if (a_opt) |a| if (b_opt) |b| {
        const sum = a.number + b.number;
        std.debug.print("Sum: {d}\n", .{sum});
    }
}

fn status(ctx: CommandContext) !void {
    _ = ctx;
    std.debug.print("System status: All good!\n", .{});
}
```

### Subcommands, Aliases & Option Choices

Commands can define aliases, nested subcommands, and restricted option choices. Parent command options are automatically merged with subcommand options:

```zig
const std = @import("std");
const ziglet = @import("ziglet");
const CommandContext = ziglet.CommandContext;
const CLICommand = ziglet.CLICommand;
const CLIBuilder = ziglet.CLIBuilder;

pub fn main(init: std.process.Init) !void {
    const arena = init.arena;
    const allocator = init.gpa;
    const args = try init.minimal.args.toSlice(arena.allocator());

    var cli = CLIBuilder.init(allocator, init, "repo-cli", "0.12.0", "Repository helper CLI");
    defer cli.deinit();

    try cli.setGlobalOptions();
    try cli.option(.{
        .alias = "v",
        .name = "verbose",
        .type = .bool,
        .description = "Enable verbose logging",
    });

    const commit_sub = CLICommand{
        .name = "commit",
        .description = "Record changes to the repository",
        .aliases = &.{"ci"},
        .options = &.{
            .{
                .name = "message",
                .alias = "m",
                .type = .string,
                .required = true,
                .description = "Commit message",
            },
            .{
                .name = "stage",
                .type = .string,
                .choices = &.{ "dev", "prod" },
                .default = .{ .string = "dev" },
                .description = "Target stage",
            },
        },
        .action = commitAction,
    };

    try cli.command("repo", "Repository operations")
        .alias("r")
        .option(.{
            .alias = "d",
            .name = "dry-run",
            .type = .bool,
            .description = "Simulate without writing",
        })
        .subcommand(commit_sub)
        .finalize();

    try cli.parse(args);
}

fn commitAction(ctx: CommandContext) !void {
    const msg = ctx.options.get("message").?.string;
    const stage = ctx.options.get("stage").?.string;
    const dry_run = if (ctx.options.get("dry-run")) |d| d.bool else false;
    const verbose = if (ctx.options.get("verbose")) |v| v.bool else false;

    std.debug.print("Committing '{s}' (stage={s}, dry_run={}, verbose={})\n", .{ msg, stage, dry_run, verbose });
    for (ctx.args) |file| {
        std.debug.print("  file: {s}\n", .{file});
    }
}
```

Supported invocation styles:

```bash
# Full command & subcommand names
repo-cli repo commit --message "Initial commit" --stage prod src/main.zig

# Command & subcommand aliases, combined short flags (-vd), and inline =value syntax
repo-cli r ci -vd -m="Initial commit" --stage=prod src/main.zig

# End-of-options separator (`--`) for flag-like positional arguments
repo-cli r ci -m "Add files" -- --weird-filename.txt
```

### Interactive Styled Select Menu (Up/Down Arrow Keys)

Ziglet includes cross-platform (Windows & POSIX) interactive single-select and multi-select menus under `ziglet.utils.interactive`, supporting **Up/Down** arrows, **j/k**, **Space** (multi-select), **Enter** to confirm, and **Esc / Ctrl+C** to cancel:

```zig
const ziglet = @import("ziglet");
const interactive = ziglet.utils.interactive;

// Single-select menu
const modes = &[_][]const u8{ "Debug", "ReleaseSafe", "ReleaseFast" };
const selected = try interactive.select(init.io, modes, .{
    .prompt = "Select a build mode:",
    .pointer = "❯",
    .active_styles = &.{ .bold, .cyan },
});

// Multi-select menu (Space to toggle, Enter to confirm)
const features = &[_][]const u8{ "Logging", "Metrics", "Tracing" };
const indices = try interactive.multiSelect(allocator, init.io, features, .{
    .prompt = "Enable features:",
    .selected_prefix = "●",
    .unselected_prefix = "○",
});
defer allocator.free(indices);
```

## 📖 Examples

For runnable examples, see the [examples/](examples/) directory:

- [`examples/plain.zig`](examples/plain.zig) - Comprehensive example with multiple commands, global options, and different option types
- [`examples/factory.zig`](examples/factory.zig) - Demonstrates the fluent factory pattern, aliases, and subcommands
- [`examples/interactive.zig`](examples/interactive.zig) - Interactive styled single-select and multi-select menus (`zig build run_interactive`)

## 🤝 Contributing

Want to make Ziglet even snappier? Feel free to open issues, suggest features, or submit pull requests. Let’s build something sharp together.

## 📄 License

MIT – free to use, modify, and share.
