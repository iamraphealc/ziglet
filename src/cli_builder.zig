const std = @import("std");
const Allocator = std.mem.Allocator;
const Parser = @import("parser.zig");
const types = @import("types.zig");
const terminal = @import("root.zig").utils.terminal;
const CLIOption = types.CLIOption;
const CLICommand = types.CLICommand;
const CommandBuilder = @import("command_builder.zig");
const printColored = terminal.printColored;
const print = terminal.print;
const color = terminal.Color;

const Self = @This();

/// The allocator used for memory management throughout the CLI builder.
allocator: Allocator,
/// An ordered hash map storing all registered commands in insertion order.
commands: std.StringArrayHashMapUnmanaged(CLICommand),
/// Maps command aliases to canonical command names.
command_aliases: std.StringHashMap([]const u8),
/// A list of global options that apply to all commands.
globalOptions: std.ArrayList(CLIOption),
/// Option slices allocated by CommandBuilder and owned by this CLIBuilder.
owned_option_slices: std.ArrayList([]CLIOption),
/// Alias slices allocated by CommandBuilder and owned by this CLIBuilder.
owned_alias_slices: std.ArrayList([][]const u8),
/// Subcommand slices allocated by CommandBuilder and owned by this CLIBuilder.
owned_subcommand_slices: std.ArrayList([]CLICommand),
/// The name of the CLI application.
name: []const u8,
/// The version string of the CLI application.
version: []const u8,
/// A description of the CLI application.
description: []const u8,
/// The init object from the main function.
main_init: std.process.Init,
/// Optional custom output writer (defaults to stdout when null). Useful for testing and embedding.
out_writer: ?*std.Io.Writer = null,
/// Disables ANSI color escape codes in help/error output (e.g. when `NO_COLOR` is set).
no_color: bool = false,

/// Initializes a new CLIBuilder instance.
pub fn init(allocator: Allocator, main_init: std.process.Init, name: []const u8, version: []const u8, description: []const u8) Self {
    return Self{
        .allocator = allocator,
        .name = name,
        .version = version,
        .description = description,
        .commands = .empty,
        .command_aliases = std.StringHashMap([]const u8).init(allocator),
        .globalOptions = .empty,
        .owned_option_slices = .empty,
        .owned_alias_slices = .empty,
        .owned_subcommand_slices = .empty,
        .main_init = main_init,
    };
}

/// Release all allocated memory for commands, owned slices, and global options.
pub fn deinit(self: *Self) void {
    for (self.owned_option_slices.items) |slice| {
        self.allocator.free(slice);
    }
    self.owned_option_slices.deinit(self.allocator);
    for (self.owned_alias_slices.items) |slice| {
        self.allocator.free(slice);
    }
    self.owned_alias_slices.deinit(self.allocator);
    for (self.owned_subcommand_slices.items) |slice| {
        self.allocator.free(slice);
    }
    self.owned_subcommand_slices.deinit(self.allocator);
    self.command_aliases.deinit();
    self.commands.deinit(self.allocator);
    self.globalOptions.deinit(self.allocator);
}

pub fn trackOwnedOptions(self: *Self, slice: []CLIOption) !void {
    try self.owned_option_slices.append(self.allocator, slice);
}

pub fn trackOwnedAliases(self: *Self, slice: [][]const u8) !void {
    try self.owned_alias_slices.append(self.allocator, slice);
}

pub fn trackOwnedSubcommands(self: *Self, slice: []CLICommand) !void {
    try self.owned_subcommand_slices.append(self.allocator, slice);
}

pub fn setGlobalOptions(self: *Self) !void {
    try self.globalOptions.append(self.allocator, .{
        .alias = "h",
        .name = "help",
        .type = .bool,
        .description = "Show help information",
    });

    try self.globalOptions.append(self.allocator, .{
        .alias = "V",
        .type = .bool,
        .name = "version",
        .description = "Show version number",
    });
}

pub fn command(self: *Self, name: []const u8, description: []const u8) CommandBuilder {
    return CommandBuilder.init(self.allocator, self, name, description);
}

pub fn addCommand(self: *Self, command_: CLICommand) !void {
    try self.commands.put(self.allocator, command_.name, command_);
    if (command_.aliases) |aliases| {
        for (aliases) |a| {
            try self.command_aliases.put(a, command_.name);
        }
    }
}

fn resolveCommand(self: *const Self, name_or_alias: []const u8) ?CLICommand {
    if (self.commands.get(name_or_alias)) |cmd| return cmd;
    if (self.command_aliases.get(name_or_alias)) |canonical| {
        return self.commands.get(canonical);
    }
    return null;
}

fn findSubcommand(cmd: CLICommand, name_or_alias: []const u8) ?CLICommand {
    const subs = cmd.subcommands orelse return null;
    for (subs) |sub| {
        if (std.mem.eql(u8, sub.name, name_or_alias)) return sub;
        if (sub.aliases) |aliases| {
            for (aliases) |a| {
                if (std.mem.eql(u8, a, name_or_alias)) return sub;
            }
        }
    }
    return null;
}

/// Global option
pub fn option(self: *Self, config: CLIOption) !void {
    try self.globalOptions.append(self.allocator, config);
}

pub fn defOptions(self: *Self, config: []const CLIOption) []const CLIOption {
    _ = self;
    return config;
}

pub fn defChoices(self: Self, choices: []const []const u8) []const []const u8 {
    _ = self;
    return choices;
}

const PreScan = struct {
    command_name: ?[]const u8 = null,
    wants_help: bool = false,
    wants_version: bool = false,
};

/// Zero-allocation pre-scan to detect `--help`, `--version`, and the target command name
/// so `Parser.parse` only needs to run once with the merged option set.
fn preScan(self: *const Self, argv: []const [:0]const u8) PreScan {
    var scan: PreScan = .{};
    if (argv.len <= 1) return scan;

    const tokens = argv[1..];
    var i: usize = 0;
    while (i < tokens.len) {
        const token = tokens[i];
        if (token.len == 0) {
            i += 1;
            continue;
        }
        if (std.mem.eql(u8, token, "--")) break;

        if (std.mem.eql(u8, token, "--help") or std.mem.eql(u8, token, "-h")) {
            scan.wants_help = true;
            i += 1;
            continue;
        }
        if (std.mem.eql(u8, token, "--version") or std.mem.eql(u8, token, "-V")) {
            scan.wants_version = true;
            i += 1;
            continue;
        }

        if (token[0] == '-' and token.len >= 2) {
            const flag_name = if (token.len > 2 and std.mem.startsWith(u8, token, "--")) token[2..] else token[1..];
            // If this is a global option taking a value (without '='), skip its value token
            if (std.mem.indexOfScalar(u8, flag_name, '=') == null) {
                for (self.globalOptions.items) |gopt| {
                    const matched = std.mem.eql(u8, gopt.name, flag_name) or
                        (if (gopt.alias) |a| std.mem.eql(u8, a, flag_name) else false);
                    if (matched and gopt.type != .bool) {
                        i += 2;
                        break;
                    }
                } else {
                    i += 1;
                }
            } else {
                i += 1;
            }
            continue;
        }

        if (scan.command_name == null) {
            scan.command_name = token;
        }
        i += 1;
    }

    return scan;
}

/// Parse the command line arguments and execute the matched command (single-pass).
pub fn parse(self: *Self, argv: []const [:0]const u8) !void {
    const scan = self.preScan(argv);

    if (scan.wants_help) {
        if (scan.command_name) |cmd_name| {
            self.showCommandHelp(cmd_name);
        } else {
            self.showHelp();
        }
        return;
    }

    if (scan.wants_version and scan.command_name == null) {
        if (self.out_writer) |w| {
            try color.writeColored(w, &.{.white}, "v{s}\n", .{self.version});
        } else {
            printColored(self.main_init.io, &.{.white}, "v{s}\n", .{self.version});
        }
        return;
    }

    const command_name = scan.command_name orelse {
        self.showHelp();
        return;
    };

    const found_root_command = self.resolveCommand(command_name) orelse {
        if (self.out_writer) |w| {
            self.writeStyled(w, &.{.red}, "Unknown command: {s}\n", .{command_name}) catch {};
            self.writeStyled(w, &.{.yellow}, "\nAvailable commands:\n", .{}) catch {};
            self.writeCommands(w) catch {};
        } else {
            terminal.eprintColored(self.main_init.io, if (self.no_color) &.{} else &.{.red}, "Unknown command: {s}\n", .{command_name});
            printColored(self.main_init.io, if (self.no_color) &.{} else &.{.yellow}, "\nAvailable commands:\n", .{});
            self.listCommands();
        }
        return error.UnknownCommand;
    };

    // Walk nested subcommands if present, collecting all options along the command chain
    var active_command = found_root_command;
    var subcommand_depth: usize = 0;

    var merged: std.ArrayList(CLIOption) = .empty;
    defer merged.deinit(self.allocator);
    try merged.appendSlice(self.allocator, self.globalOptions.items);
    if (active_command.options) |opts| {
        try merged.appendSlice(self.allocator, opts);
    }

    // Look ahead for subcommand tokens after the root command name
    if (active_command.subcommands != null) {
        var idx: usize = 1;
        var seen_root = false;
        while (idx < argv.len) : (idx += 1) {
            const tok = argv[idx];
            if (std.mem.eql(u8, tok, "--")) break;
            if (!seen_root) {
                if (std.mem.eql(u8, tok, command_name)) {
                    seen_root = true;
                }
                continue;
            }
            if (tok.len > 0 and tok[0] == '-') continue;
            if (findSubcommand(active_command, tok)) |sub| {
                active_command = sub;
                subcommand_depth += 1;
                if (active_command.options) |opts| {
                    try merged.appendSlice(self.allocator, opts);
                }
                if (active_command.subcommands == null) break;
            } else {
                break;
            }
        }
    }

    var parser = Parser.init(self.allocator, self.main_init.io);
    defer parser.deinit();

    var command_parsed = try parser.parse(argv, merged.items);
    defer command_parsed.deinit(self.allocator);

    const validated_parsed = try parser.validateOptions(command_parsed, merged.items);

    const effective_args = if (subcommand_depth <= validated_parsed.args.len)
        validated_parsed.args[subcommand_depth..]
    else
        validated_parsed.args[0..0];

    try active_command.action(.{
        .name = self.name,
        .version = self.version,
        .args = effective_args,
        .arg_count = effective_args.len,
        .options = validated_parsed.options,
        .allocator = self.allocator,
        .command = active_command.name,
        .init = self.main_init,
    });
}

fn writeStyled(self: *const Self, writer: *std.Io.Writer, styles: []const color.Style, comptime fmt: []const u8, args: anytype) !void {
    if (self.no_color) {
        try writer.print(fmt, args);
    } else {
        try color.writeColored(writer, styles, fmt, args);
    }
}

pub fn showHelp(self: *const Self) void {
    if (self.out_writer) |w| {
        self.renderHelp(w) catch {};
        return;
    }
    var buf: [4096]u8 = undefined;
    var stdout = std.Io.File.stdout();
    var writer = stdout.writer(self.main_init.io, &buf);
    self.renderHelp(&writer.interface) catch {};
    writer.interface.flush() catch {};
}

pub fn renderHelp(self: *const Self, writer: *std.Io.Writer) !void {
    try writer.print("{s}\n\n", .{self.description});
    try self.writeStyled(writer, &.{.bold}, "Usage:", .{});
    try writer.print(" {s} <command> [options]\n\n", .{self.name});

    try self.writeCommands(writer);
    try self.writeGlobalOptions(writer);

    try writer.print("\nRun \"{s} <command> --help\" for more information about a command.\n", .{self.name});
}

fn showCommandHelp(self: *const Self, command_name: []const u8) void {
    if (self.out_writer) |w| {
        self.renderCommandHelp(w, command_name) catch {};
        return;
    }
    var buf: [4096]u8 = undefined;
    var stdout = std.Io.File.stdout();
    var writer = stdout.writer(self.main_init.io, &buf);
    self.renderCommandHelp(&writer.interface, command_name) catch {};
    writer.interface.flush() catch {};
}

pub fn renderCommandHelp(self: *const Self, writer: *std.Io.Writer, command_name: []const u8) !void {
    if (self.resolveCommand(command_name)) |cmd| {
        try self.writeStyled(writer, &.{.bold}, "Usage: ", .{});

        const has_subs = cmd.subcommands != null and cmd.subcommands.?.len > 0;
        const has_opts = cmd.options != null and cmd.options.?.len > 0;

        if (has_subs and has_opts) {
            try writer.print("{s} {s} <subcommand> [options]\n", .{ self.name, cmd.name });
        } else if (has_subs) {
            try writer.print("{s} {s} <subcommand>\n", .{ self.name, cmd.name });
        } else if (has_opts) {
            try writer.print("{s} {s} [options]\n", .{ self.name, cmd.name });
        } else {
            try writer.print("{s} {s}\n", .{ self.name, cmd.name });
        }

        try writer.print("\n  {s}\n", .{cmd.description});

        if (cmd.aliases) |aliases| {
            if (aliases.len > 0) {
                try self.writeStyled(writer, &.{.bold}, "\nAliases: ", .{});
                for (aliases, 0..) |a, idx| {
                    if (idx > 0) try writer.writeAll(", ");
                    try writer.writeAll(a);
                }
                try writer.writeByte('\n');
            }
        }

        if (cmd.subcommands) |subs| {
            if (subs.len > 0) {
                try self.writeStyled(writer, &.{.bold}, "\nSubcommands:\n", .{});
                for (subs) |sub| {
                    try writer.print("  {s:<26} {s}\n", .{ sub.name, sub.description });
                }
            }
        }

        if (cmd.options) |options| {
            if (options.len > 0) {
                try self.writeStyled(writer, &.{.bold}, "\nOptions:\n", .{});
                for (options) |opt| {
                    try self.writeOption(writer, opt);
                }
            }
        }

        try self.writeGlobalOptions(writer);
    } else {
        try self.writeStyled(writer, &.{.red}, "Unknown command: {s}\n", .{command_name});
        try self.writeStyled(writer, &.{.yellow}, "\nAvailable commands:\n", .{});
        try self.writeCommands(writer);
    }
}

fn listCommands(self: *const Self) void {
    var buf: [2048]u8 = undefined;
    var stdout = std.Io.File.stdout();
    var writer = stdout.writer(self.main_init.io, &buf);
    self.writeCommands(&writer.interface) catch {};
    writer.interface.flush() catch {};
}

fn writeCommands(self: *const Self, writer: *std.Io.Writer) !void {
    if (self.commands.count() > 0) {
        try self.writeStyled(writer, &.{.bold}, "Commands:\n", .{});

        for (self.commands.keys(), self.commands.values()) |name, cmd| {
            try writer.print("  {s:<26} {s}\n", .{ name, cmd.description });
        }
    }
}

fn writeGlobalOptions(self: *const Self, writer: *std.Io.Writer) !void {
    if (self.globalOptions.items.len > 0) {
        try self.writeStyled(writer, &.{.bold}, "\nGlobal Options:\n", .{});
        for (self.globalOptions.items) |opt| {
            try self.writeOption(writer, opt);
        }
    }
}

fn writeOption(self: *const Self, writer: *std.Io.Writer, opt: CLIOption) !void {
    var flag_buf: [128]u8 = undefined;
    const flags = if (opt.alias) |a|
        std.fmt.bufPrint(&flag_buf, "-{s}, --{s}", .{ a, opt.name }) catch opt.name
    else
        std.fmt.bufPrint(&flag_buf, "--{s}", .{opt.name}) catch opt.name;

    try writer.print("  {s:<26} {s}", .{ flags, opt.description });

    if (opt.required) {
        try self.writeStyled(writer, &.{.red}, " (required)", .{});
    }

    if (opt.default) |def| {
        switch (def) {
            .string => |s| try self.writeStyled(writer, &.{.gray}, " (default: {s})", .{s}),
            .number => |n| try self.writeStyled(writer, &.{.gray}, " (default: {d})", .{n}),
            .bool => |b| try self.writeStyled(writer, &.{.gray}, " (default: {})", .{b}),
            .undefined => {},
        }
    }

    if (opt.choices) |choices| {
        if (choices.len > 0) {
            try self.writeStyled(writer, &.{.cyan}, " [choices: ", .{});
            for (choices, 0..) |ch, idx| {
                if (idx > 0) try self.writeStyled(writer, &.{.cyan}, ", ", .{});
                try self.writeStyled(writer, &.{.cyan}, "{s}", .{ch});
            }
            try self.writeStyled(writer, &.{.cyan}, "]", .{});
        }
    }

    try writer.writeByte('\n');
}

fn makeTestInit(allocator: Allocator) std.process.Init {
    var init_val: std.process.Init = undefined;
    init_val.io = std.testing.io;
    init_val.gpa = allocator;
    return init_val;
}

fn toTestSentinel(allocator: Allocator, slice: []const u8) ![:0]u8 {
    const result = try allocator.allocSentinel(u8, slice.len, 0);
    @memcpy(result[0..slice.len], slice);
    return result;
}

fn makeTestArgv(allocator: Allocator, items: []const []const u8) ![][:0]u8 {
    const args = try allocator.alloc([:0]u8, items.len);
    var initialized: usize = 0;
    errdefer {
        for (args[0..initialized]) |arg| allocator.free(arg);
        allocator.free(args);
    }
    for (items, 0..) |item, idx| {
        args[idx] = try toTestSentinel(allocator, item);
        initialized += 1;
    }
    return args;
}

fn freeTestArgv(allocator: Allocator, args: [][:0]u8) void {
    for (args) |arg| allocator.free(arg);
    allocator.free(args);
}

const TestActionState = struct {
    var called: bool = false;
    var last_command: []const u8 = "";
    var last_name: []const u8 = "";
    var last_verbose: bool = false;
    var last_arg_count: usize = 0;

    fn reset() void {
        called = false;
        last_command = "";
        last_name = "";
        last_verbose = false;
        last_arg_count = 0;
    }

    fn greetAction(ctx: types.CommandContext) !void {
        called = true;
        last_command = ctx.command;
        last_arg_count = ctx.arg_count;
        if (ctx.options.get("name")) |n| last_name = n.string;
        if (ctx.options.get("verbose")) |v| last_verbose = v.bool;
    }
};

test "CLIBuilder - fluent CommandBuilder chaining and execution with global options" {
    const allocator = std.testing.allocator;
    var cli = Self.init(allocator, makeTestInit(allocator), "test-cli", "1.0.0", "Test CLI");
    defer cli.deinit();

    try cli.setGlobalOptions();
    try cli.option(.{ .name = "verbose", .alias = "v", .type = .bool, .description = "Verbose" });

    // Option before and after action() should both work without leaks or dangling pointers
    try cli.command("greet", "Greet someone")
        .option(.{ .name = "name", .alias = "n", .type = .string, .required = true, .description = "Name" })
        .action(TestActionState.greetAction)
        .option(.{ .name = "loud", .alias = "l", .type = .bool, .description = "Loud" })
        .finalize();

    // Command without options or action
    try cli.command("noop", "No-op").finalize();

    TestActionState.reset();
    const args = try makeTestArgv(allocator, &.{ "test-cli", "-v", "greet", "--name", "Zig", "arg1", "arg2" });
    defer freeTestArgv(allocator, args);

    try cli.parse(args);

    try std.testing.expect(TestActionState.called);
    try std.testing.expectEqualStrings("greet", TestActionState.last_command);
    try std.testing.expectEqualStrings("Zig", TestActionState.last_name);
    try std.testing.expect(TestActionState.last_verbose);
    try std.testing.expectEqual(@as(usize, 2), TestActionState.last_arg_count);
}

test "CLIBuilder - unknown command and flag-only invocation do not panic" {
    const allocator = std.testing.allocator;
    var cli = Self.init(allocator, makeTestInit(allocator), "test-cli", "1.0.0", "Test CLI");
    defer cli.deinit();

    var out_buf: [4096]u8 = undefined;
    var out_writer = std.Io.Writer.fixed(&out_buf);
    cli.out_writer = &out_writer;

    try cli.setGlobalOptions();
    try cli.option(.{ .name = "verbose", .alias = "v", .type = .bool, .description = "Verbose" });

    // Unknown command returns error.UnknownCommand
    {
        const args = try makeTestArgv(allocator, &.{ "test-cli", "does-not-exist" });
        defer freeTestArgv(allocator, args);
        try std.testing.expectError(error.UnknownCommand, cli.parse(args));
        try std.testing.expect(std.mem.indexOf(u8, out_writer.buffered(), "Unknown command: does-not-exist") != null);
    }

    // Flag-only invocation (no command) shows help instead of panicking on command[0]
    {
        out_writer = std.Io.Writer.fixed(&out_buf);
        const args = try makeTestArgv(allocator, &.{ "test-cli", "-v" });
        defer freeTestArgv(allocator, args);
        try cli.parse(args);
        try std.testing.expect(std.mem.indexOf(u8, out_writer.buffered(), "Usage:") != null);
    }

    // Empty invocation (no args) shows help
    {
        out_writer = std.Io.Writer.fixed(&out_buf);
        const args = try makeTestArgv(allocator, &.{"test-cli"});
        defer freeTestArgv(allocator, args);
        try cli.parse(args);
        try std.testing.expect(std.mem.indexOf(u8, out_writer.buffered(), "Usage:") != null);
    }
}

test "CLIBuilder - global value option before command name resolves command cleanly" {
    const allocator = std.testing.allocator;
    var cli = Self.init(allocator, makeTestInit(allocator), "test-cli", "1.0.0", "Test CLI");
    defer cli.deinit();

    try cli.setGlobalOptions();
    try cli.option(.{ .name = "config", .alias = "c", .type = .string, .description = "Config path" });
    try cli.command("greet", "Greet someone")
        .option(.{ .name = "name", .alias = "n", .type = .string, .required = true, .description = "Name" })
        .action(TestActionState.greetAction)
        .finalize();

    TestActionState.reset();
    const args = try makeTestArgv(allocator, &.{ "test-cli", "--config", "app.toml", "greet", "-n", "Alice" });
    defer freeTestArgv(allocator, args);

    try cli.parse(args);
    try std.testing.expect(TestActionState.called);
    try std.testing.expectEqualStrings("greet", TestActionState.last_command);
    try std.testing.expectEqualStrings("Alice", TestActionState.last_name);
}

test "CLIBuilder - renderHelp and renderCommandHelp output cleanly with zero allocations" {
    const allocator = std.testing.allocator;
    var cli = Self.init(allocator, makeTestInit(allocator), "my-cli", "2.0.0", "My test CLI");
    defer cli.deinit();

    try cli.setGlobalOptions();
    try cli.command("greet", "Greet someone")
        .option(.{
            .name = "name",
            .alias = "n",
            .type = .string,
            .required = true,
            .default = .{ .string = "world" },
            .description = "Name to greet",
        })
        .finalize();

    var help_buf: [2048]u8 = undefined;
    var help_writer = std.Io.Writer.fixed(&help_buf);
    try cli.renderHelp(&help_writer);
    const help_text = help_writer.buffered();

    try std.testing.expect(std.mem.indexOf(u8, help_text, "My test CLI") != null);
    try std.testing.expect(std.mem.indexOf(u8, help_text, "greet") != null);
    try std.testing.expect(std.mem.indexOf(u8, help_text, "--help") != null);

    var cmd_buf: [2048]u8 = undefined;
    var cmd_writer = std.Io.Writer.fixed(&cmd_buf);
    try cli.renderCommandHelp(&cmd_writer, "greet");
    const cmd_text = cmd_writer.buffered();

    try std.testing.expect(std.mem.indexOf(u8, cmd_text, "my-cli greet [options]") != null);
    try std.testing.expect(std.mem.indexOf(u8, cmd_text, "-n, --name") != null);
    try std.testing.expect(std.mem.indexOf(u8, cmd_text, "(required)") != null);
    try std.testing.expect(std.mem.indexOf(u8, cmd_text, "(default: world)") != null);
}

test "CLIBuilder - command aliases, subcommands, choices in help, and no_color mode" {
    const allocator = std.testing.allocator;
    var cli = Self.init(allocator, makeTestInit(allocator), "gitx", "1.0.0", "Git helper");
    defer cli.deinit();

    cli.no_color = true;
    try cli.setGlobalOptions();

    const commit_sub = CLICommand{
        .name = "commit",
        .description = "Record changes",
        .aliases = &.{"ci"},
        .options = &.{.{
            .name = "message",
            .alias = "m",
            .type = .string,
            .required = true,
            .description = "Commit message",
        }},
        .action = struct {
            fn run(ctx: types.CommandContext) !void {
                TestActionState.called = true;
                TestActionState.last_command = ctx.command;
                TestActionState.last_arg_count = ctx.arg_count;
                if (ctx.options.get("message")) |m| TestActionState.last_name = m.string;
            }
        }.run,
    };

    try cli.command("repo", "Repository operations")
        .alias("r")
        .subcommand(commit_sub)
        .finalize();

    try cli.command("deploy", "Deploy app")
        .option(.{
            .name = "env",
            .type = .string,
            .choices = &.{ "dev", "prod" },
            .description = "Target env",
        })
        .finalize();

    // Execute via root alias + subcommand alias + inline =value + positional arg
    TestActionState.reset();
    const args = try makeTestArgv(allocator, &.{ "gitx", "r", "ci", "-m=initial", "src/main.zig" });
    defer freeTestArgv(allocator, args);

    try cli.parse(args);
    try std.testing.expect(TestActionState.called);
    try std.testing.expectEqualStrings("commit", TestActionState.last_command);
    try std.testing.expectEqualStrings("initial", TestActionState.last_name);
    try std.testing.expectEqual(@as(usize, 1), TestActionState.last_arg_count);

    // Verify deterministic command order, choices, aliases, subcommands, and no ANSI codes when no_color = true
    var help_buf: [4096]u8 = undefined;
    var help_writer = std.Io.Writer.fixed(&help_buf);
    try cli.renderHelp(&help_writer);
    const help_text = help_writer.buffered();
    try std.testing.expect(std.mem.indexOf(u8, help_text, "\x1b[") == null);
    const repo_pos = std.mem.indexOf(u8, help_text, "repo").?;
    const deploy_pos = std.mem.indexOf(u8, help_text, "deploy").?;
    try std.testing.expect(repo_pos < deploy_pos);

    var cmd_buf: [4096]u8 = undefined;
    var cmd_writer = std.Io.Writer.fixed(&cmd_buf);
    try cli.renderCommandHelp(&cmd_writer, "deploy");
    const deploy_help = cmd_writer.buffered();
    try std.testing.expect(std.mem.indexOf(u8, deploy_help, "[choices: dev, prod]") != null);
    try std.testing.expect(std.mem.indexOf(u8, deploy_help, "Global Options:") != null);

    var repo_buf: [4096]u8 = undefined;
    var repo_writer = std.Io.Writer.fixed(&repo_buf);
    try cli.renderCommandHelp(&repo_writer, "r");
    const repo_help = repo_writer.buffered();
    try std.testing.expect(std.mem.indexOf(u8, repo_help, "Aliases: r") != null);
    try std.testing.expect(std.mem.indexOf(u8, repo_help, "Subcommands:") != null);
    try std.testing.expect(std.mem.indexOf(u8, repo_help, "commit") != null);
}
