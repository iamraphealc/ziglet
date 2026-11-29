const std = @import("std");
const Allocator = std.mem.Allocator;
const types = @import("types.zig");
const CLIOption = types.CLIOption;
const ParsedArgs = types.ParsedArgs;
const terminal = @import("root.zig").utils.terminal;

pub const ParseError = error{
    MissingOptionValue,
    InvalidBoolValue,
    InvalidNumberValue,
    InvalidChoice,
    MissingRequiredOption,
    UnknownOption,
    OutOfMemory,
};

allocator: Allocator,
io: std.Io,
allow_unknown_options: bool = false,

const Self = @This();

pub fn init(allocator: Allocator, io: std.Io) Self {
    return Self{
        .allocator = allocator,
        .io = io,
        .allow_unknown_options = false,
    };
}

pub fn deinit(self: *Self) void {
    _ = self;
}

fn isOption(token: []const u8) bool {
    return token.len > 2 and std.mem.startsWith(u8, token, "--");
}

fn isAlias(token: []const u8) bool {
    return token.len >= 2 and token[0] == '-' and token[1] != '-';
}

fn findOption(options: []const CLIOption, name: []const u8) ?CLIOption {
    for (options) |opt| {
        if (std.mem.eql(u8, opt.name, name)) {
            return opt;
        }
        if (opt.alias) |alias| {
            if (std.mem.eql(u8, alias, name)) {
                return opt;
            }
        }
    }
    return null;
}

/// Caller should free returned memory using `parsed.deinit(allocator)`
pub fn parse(self: *Self, argv: []const [:0]const u8, options: []const CLIOption) ParseError!ParsedArgs {
    var parsed = ParsedArgs{
        .command = &.{},
        .options = std.StringHashMap(types.Value).init(self.allocator),
        .args = &.{},
    };

    var commands: std.ArrayList([]const u8) = .empty;
    var args: std.ArrayList([]const u8) = .empty;

    errdefer args.deinit(self.allocator);
    errdefer commands.deinit(self.allocator);
    errdefer parsed.options.deinit();

    // Populate defaults first
    for (options) |option| {
        if (option.default) |def| {
            switch (def) {
                .bool => |b| try parsed.options.put(option.name, .{ .bool = b }),
                .string => |chars| try parsed.options.put(option.name, .{ .string = chars }),
                .number => |f| try parsed.options.put(option.name, .{ .number = f }),
                .undefined => {},
            }
        }
    }

    if (argv.len <= 1) {
        parsed.command = try commands.toOwnedSlice(self.allocator);
        parsed.args = try args.toOwnedSlice(self.allocator);
        return parsed;
    }

    const tokens = argv[1..];
    var i: usize = 0;
    var end_of_options = false;

    while (i < tokens.len) {
        const token = tokens[i];

        if (token.len == 0) {
            i += 1;
            continue;
        }

        // `--` marks the end of options; all remaining tokens are positional
        if (!end_of_options and std.mem.eql(u8, token, "--")) {
            end_of_options = true;
            i += 1;
            continue;
        }

        if (!end_of_options and isOption(token)) {
            const raw_flag = token[2..];
            const eq_pos = std.mem.indexOfScalar(u8, raw_flag, '=');
            const flag_name = if (eq_pos) |idx| raw_flag[0..idx] else raw_flag;
            const inline_val: ?[]const u8 = if (eq_pos) |idx| raw_flag[idx + 1 ..] else null;

            if (findOption(options, flag_name)) |opt| {
                if (inline_val) |iv| {
                    try self.parseAndStoreInlineOption(&parsed.options, opt, iv);
                    i += 1;
                } else {
                    const next_token: ?[]const u8 = if (i + 1 < tokens.len) tokens[i + 1] else null;
                    const consumed = try self.parseAndStoreOption(&parsed.options, opt, next_token);
                    i += 1 + consumed;
                }
            } else {
                if (!self.allow_unknown_options) {
                    terminal.eprint(self.io, "Unknown option: --{s}\n", .{flag_name});
                    return error.UnknownOption;
                }
                i += 1;
            }
        } else if (!end_of_options and isAlias(token)) {
            const raw_flag = token[1..];
            const eq_pos = std.mem.indexOfScalar(u8, raw_flag, '=');
            const flag_name = if (eq_pos) |idx| raw_flag[0..idx] else raw_flag;
            const inline_val: ?[]const u8 = if (eq_pos) |idx| raw_flag[idx + 1 ..] else null;

            if (findOption(options, flag_name)) |opt| {
                if (inline_val) |iv| {
                    try self.parseAndStoreInlineOption(&parsed.options, opt, iv);
                    i += 1;
                } else {
                    const next_token: ?[]const u8 = if (i + 1 < tokens.len) tokens[i + 1] else null;
                    const consumed = try self.parseAndStoreOption(&parsed.options, opt, next_token);
                    i += 1 + consumed;
                }
            } else if (inline_val == null and flag_name.len > 1) {
                // Combined short boolean flags, e.g. `-vd`
                for (flag_name) |ch| {
                    const single = &[_]u8{ch};
                    if (findOption(options, single)) |opt| {
                        if (opt.type != .bool) {
                            terminal.eprint(self.io, "Option '-{c}' requires a value and cannot be combined.\n", .{ch});
                            return error.MissingOptionValue;
                        }
                        try parsed.options.put(opt.name, .{ .bool = true });
                    } else {
                        if (!self.allow_unknown_options) {
                            terminal.eprint(self.io, "Unknown option: -{c}\n", .{ch});
                            return error.UnknownOption;
                        }
                    }
                }
                i += 1;
            } else {
                if (!self.allow_unknown_options) {
                    terminal.eprint(self.io, "Unknown option: -{s}\n", .{flag_name});
                    return error.UnknownOption;
                }
                i += 1;
            }
        } else {
            if (commands.items.len == 0) {
                try commands.append(self.allocator, token);
            } else {
                try args.append(self.allocator, token);
            }
            i += 1;
        }
    }

    parsed.command = try commands.toOwnedSlice(self.allocator);
    parsed.args = try args.toOwnedSlice(self.allocator);

    return parsed;
}

/// Parses an inline `=value` option (e.g. `--port=8080`, `--verbose=false`, `-n=Alice`).
fn parseAndStoreInlineOption(
    self: *Self,
    out_options: *std.StringHashMap(types.Value),
    option: CLIOption,
    raw: []const u8,
) ParseError!void {
    switch (option.type) {
        .bool => {
            if (std.mem.eql(u8, raw, "true")) {
                try out_options.put(option.name, .{ .bool = true });
            } else if (std.mem.eql(u8, raw, "false")) {
                try out_options.put(option.name, .{ .bool = false });
            } else {
                terminal.eprint(self.io, "Option '{s}' expects bool ('true' or 'false'), got '{s}'.\n", .{ option.name, raw });
                return error.InvalidBoolValue;
            }
        },
        .number => {
            const num = std.fmt.parseFloat(f64, raw) catch {
                terminal.eprint(self.io, "Option '{s}' expects a number, got '{s}'.\n", .{ option.name, raw });
                return error.InvalidNumberValue;
            };
            try out_options.put(option.name, .{ .number = num });
        },
        .string => {
            try self.validateChoices(option, raw);
            try out_options.put(option.name, .{ .string = raw });
        },
    }
}

fn validateChoices(self: *Self, option: CLIOption, raw: []const u8) ParseError!void {
    if (option.choices) |choices| {
        if (choices.len > 0) {
            for (choices) |choice| {
                if (std.mem.eql(u8, choice, raw)) return;
            }
            terminal.eprint(self.io, "Option '{s}' must be one of: [", .{option.name});
            for (choices, 0..) |choice, idx| {
                if (idx > 0) terminal.eprint(self.io, ", ", .{});
                terminal.eprint(self.io, "{s}", .{choice});
            }
            terminal.eprint(self.io, "]\n", .{});
            return error.InvalidChoice;
        }
    }
}

/// Parses an option value and stores it in `out_options`.
/// Returns how many extra tokens were consumed (0 or 1).
fn parseAndStoreOption(
    self: *Self,
    out_options: *std.StringHashMap(types.Value),
    option: CLIOption,
    next_token: ?[]const u8,
) ParseError!usize {
    switch (option.type) {
        .bool => {
            if (next_token) |nt| {
                if (std.mem.eql(u8, nt, "true")) {
                    try out_options.put(option.name, .{ .bool = true });
                    return 1;
                } else if (std.mem.eql(u8, nt, "false")) {
                    try out_options.put(option.name, .{ .bool = false });
                    return 1;
                }
            }
            try out_options.put(option.name, .{ .bool = true });
            return 0;
        },
        .number => {
            const raw = next_token orelse {
                terminal.eprint(self.io, "Option '{s}' requires a number value.\n", .{option.name});
                return error.MissingOptionValue;
            };
            const num = std.fmt.parseFloat(f64, raw) catch {
                terminal.eprint(self.io, "Option '{s}' expects a number, got '{s}'.\n", .{ option.name, raw });
                return error.InvalidNumberValue;
            };
            try out_options.put(option.name, .{ .number = num });
            return 1;
        },
        .string => {
            const raw = next_token orelse {
                terminal.eprint(self.io, "Option '{s}' requires a string value.\n", .{option.name});
                return error.MissingOptionValue;
            };
            if (isOption(raw) or isAlias(raw)) {
                terminal.eprint(self.io, "Option '{s}' requires a string value.\n", .{option.name});
                return error.MissingOptionValue;
            }

            try self.validateChoices(option, raw);
            try out_options.put(option.name, .{ .string = raw });
            return 1;
        },
    }
}

pub fn validateOptions(self: *Self, parsed: ParsedArgs, options: []const CLIOption) ParseError!ParsedArgs {
    var missing_options: std.ArrayList(CLIOption) = .empty;
    defer missing_options.deinit(self.allocator);

    for (options) |option| {
        if (option.required and parsed.options.get(option.name) == null) {
            try missing_options.append(self.allocator, option);
        }
    }

    if (missing_options.items.len > 0) {
        for (missing_options.items) |missing| {
            if (missing.alias) |a| {
                terminal.eprint(self.io, "Missing required option: --{s} (-{s})\n", .{ missing.name, a });
            } else {
                terminal.eprint(self.io, "Missing required option: --{s}\n", .{missing.name});
            }
        }
        return error.MissingRequiredOption;
    }

    return parsed;
}

fn toSentinel(allocator: std.mem.Allocator, slice: []const u8) ![:0]u8 {
    const result = try allocator.allocSentinel(u8, slice.len, 0);
    @memcpy(result[0..slice.len], slice);
    return result;
}

fn makeArgv(allocator: std.mem.Allocator, items: []const []const u8) ![][:0]u8 {
    const args = try allocator.alloc([:0]u8, items.len);
    var initialized: usize = 0;
    errdefer {
        for (args[0..initialized]) |arg| allocator.free(arg);
        allocator.free(args);
    }
    for (items, 0..) |item, idx| {
        args[idx] = try toSentinel(allocator, item);
        initialized += 1;
    }
    return args;
}

fn freeArgv(allocator: std.mem.Allocator, args: [][:0]u8) void {
    for (args) |arg| allocator.free(arg);
    allocator.free(args);
}

test "parser - basic command with bool option and argument" {
    const allocator = std.testing.allocator;
    var parser = init(allocator, std.testing.io);
    defer parser.deinit();

    const args = try makeArgv(allocator, &.{ "cli", "install", "-D", "true", "pk1" });
    defer freeArgv(allocator, args);

    const options = &[_]CLIOption{.{
        .name = "dev",
        .description = "Install as dev package",
        .alias = "D",
        .type = .bool,
    }};

    var parsed = try parser.parse(args, options);
    defer parsed.deinit(allocator);

    try std.testing.expectEqual(@as(usize, 1), parsed.command.len);
    try std.testing.expectEqualStrings("install", parsed.command[0]);
    try std.testing.expectEqual(true, parsed.options.get("dev").?.bool);
    try std.testing.expectEqual(@as(usize, 1), parsed.args.len);
    try std.testing.expectEqualStrings("pk1", parsed.args[0]);
}

test "parser - long option does not double-consume value as positional arg" {
    const allocator = std.testing.allocator;
    var parser = init(allocator, std.testing.io);
    defer parser.deinit();

    const args = try makeArgv(allocator, &.{ "cli", "greet", "--name", "Alice", "extra" });
    defer freeArgv(allocator, args);

    const options = &[_]CLIOption{.{
        .name = "name",
        .alias = "n",
        .description = "Name to greet",
        .type = .string,
    }};

    var parsed = try parser.parse(args, options);
    defer parsed.deinit(allocator);

    try std.testing.expectEqualStrings("greet", parsed.command[0]);
    try std.testing.expectEqualStrings("Alice", parsed.options.get("name").?.string);
    try std.testing.expectEqual(@as(usize, 1), parsed.args.len);
    try std.testing.expectEqualStrings("extra", parsed.args[0]);
}

test "parser - short bool flag before command does not skip command" {
    const allocator = std.testing.allocator;
    var parser = init(allocator, std.testing.io);
    defer parser.deinit();

    const args = try makeArgv(allocator, &.{ "cli", "-v", "greet", "-n", "Bob" });
    defer freeArgv(allocator, args);

    const options = &[_]CLIOption{
        .{ .name = "verbose", .alias = "v", .description = "Verbose", .type = .bool },
        .{ .name = "name", .alias = "n", .description = "Name", .type = .string },
    };

    var parsed = try parser.parse(args, options);
    defer parsed.deinit(allocator);

    try std.testing.expectEqual(@as(usize, 1), parsed.command.len);
    try std.testing.expectEqualStrings("greet", parsed.command[0]);
    try std.testing.expectEqual(true, parsed.options.get("verbose").?.bool);
    try std.testing.expectEqualStrings("Bob", parsed.options.get("name").?.string);
    try std.testing.expectEqual(@as(usize, 0), parsed.args.len);
}

test "parser - option with null alias does not panic" {
    const allocator = std.testing.allocator;
    var parser = init(allocator, std.testing.io);
    defer parser.deinit();

    const args = try makeArgv(allocator, &.{ "cli", "run", "--target", "x86_64" });
    defer freeArgv(allocator, args);

    const options = &[_]CLIOption{
        .{ .name = "debug", .alias = null, .description = "Debug mode", .type = .bool },
        .{ .name = "target", .alias = null, .description = "Target arch", .type = .string },
    };

    var parsed = try parser.parse(args, options);
    defer parsed.deinit(allocator);

    try std.testing.expectEqualStrings("x86_64", parsed.options.get("target").?.string);
}

test "parser - string option accepts numeric strings and validates choices" {
    const allocator = std.testing.allocator;
    var parser = init(allocator, std.testing.io);
    defer parser.deinit();

    const options = &[_]CLIOption{
        .{ .name = "tag", .description = "Tag", .type = .string },
        .{ .name = "env", .description = "Env", .type = .string, .choices = &.{ "dev", "prod" } },
    };

    {
        const args = try makeArgv(allocator, &.{ "cli", "deploy", "--tag", "12345", "--env", "prod" });
        defer freeArgv(allocator, args);

        var parsed = try parser.parse(args, options);
        defer parsed.deinit(allocator);

        try std.testing.expectEqualStrings("12345", parsed.options.get("tag").?.string);
        try std.testing.expectEqualStrings("prod", parsed.options.get("env").?.string);
    }

    {
        const bad_args = try makeArgv(allocator, &.{ "cli", "deploy", "--env", "staging" });
        defer freeArgv(allocator, bad_args);

        try std.testing.expectError(error.InvalidChoice, parser.parse(bad_args, options));
    }
}

test "parser - number option handles floats, negative numbers, and invalid values" {
    const allocator = std.testing.allocator;
    var parser = init(allocator, std.testing.io);
    defer parser.deinit();

    const options = &[_]CLIOption{
        .{ .name = "a", .alias = "a", .description = "First", .type = .number },
        .{ .name = "b", .alias = "b", .description = "Second", .type = .number },
    };

    {
        const args = try makeArgv(allocator, &.{ "cli", "calc", "-a", "-5.5", "-b", "3" });
        defer freeArgv(allocator, args);

        var parsed = try parser.parse(args, options);
        defer parsed.deinit(allocator);

        try std.testing.expectEqual(@as(f64, -5.5), parsed.options.get("a").?.number);
        try std.testing.expectEqual(@as(f64, 3.0), parsed.options.get("b").?.number);
    }

    {
        const bad_args = try makeArgv(allocator, &.{ "cli", "calc", "-a", "not_a_num" });
        defer freeArgv(allocator, bad_args);

        try std.testing.expectError(error.InvalidNumberValue, parser.parse(bad_args, options));
    }
}

test "parser - missing option value and required option validation" {
    const allocator = std.testing.allocator;
    var parser = init(allocator, std.testing.io);
    defer parser.deinit();

    const options = &[_]CLIOption{
        .{ .name = "name", .alias = "n", .description = "Name", .type = .string, .required = true },
        .{ .name = "verbose", .alias = "v", .description = "Verbose", .type = .bool },
    };

    // Missing value at end of argv
    {
        const args = try makeArgv(allocator, &.{ "cli", "greet", "--name" });
        defer freeArgv(allocator, args);
        try std.testing.expectError(error.MissingOptionValue, parser.parse(args, options));
    }

    // Missing value followed by another flag
    {
        const args = try makeArgv(allocator, &.{ "cli", "greet", "--name", "--verbose" });
        defer freeArgv(allocator, args);
        try std.testing.expectError(error.MissingOptionValue, parser.parse(args, options));
    }

    // Missing required option
    {
        const args = try makeArgv(allocator, &.{ "cli", "greet", "--verbose" });
        defer freeArgv(allocator, args);
        var parsed = try parser.parse(args, options);
        defer parsed.deinit(allocator);
        try std.testing.expectError(error.MissingRequiredOption, parser.validateOptions(parsed, options));
    }
}

test "parser - default values are populated and overridden when provided" {
    const allocator = std.testing.allocator;
    var parser = init(allocator, std.testing.io);
    defer parser.deinit();

    const options = &[_]CLIOption{
        .{ .name = "host", .description = "Host", .type = .string, .default = .{ .string = "localhost" } },
        .{ .name = "port", .description = "Port", .type = .number, .default = .{ .number = 8080 } },
        .{ .name = "tls", .description = "TLS", .type = .bool, .default = .{ .bool = false } },
    };

    const args = try makeArgv(allocator, &.{ "cli", "serve", "--port", "9000", "--tls" });
    defer freeArgv(allocator, args);

    var parsed = try parser.parse(args, options);
    defer parsed.deinit(allocator);

    try std.testing.expectEqualStrings("localhost", parsed.options.get("host").?.string);
    try std.testing.expectEqual(@as(f64, 9000), parsed.options.get("port").?.number);
    try std.testing.expectEqual(true, parsed.options.get("tls").?.bool);
}

test "parser - inline =value syntax for string, number, and bool" {
    const allocator = std.testing.allocator;
    var parser = init(allocator, std.testing.io);
    defer parser.deinit();

    const options = &[_]CLIOption{
        .{ .name = "host", .alias = "h", .description = "Host", .type = .string },
        .{ .name = "port", .alias = "p", .description = "Port", .type = .number },
        .{ .name = "tls", .alias = "t", .description = "TLS", .type = .bool },
    };

    const args = try makeArgv(allocator, &.{ "cli", "serve", "--host=0.0.0.0", "-p=443", "--tls=false" });
    defer freeArgv(allocator, args);

    var parsed = try parser.parse(args, options);
    defer parsed.deinit(allocator);

    try std.testing.expectEqualStrings("0.0.0.0", parsed.options.get("host").?.string);
    try std.testing.expectEqual(@as(f64, 443), parsed.options.get("port").?.number);
    try std.testing.expectEqual(false, parsed.options.get("tls").?.bool);

    const bad_bool = try makeArgv(allocator, &.{ "cli", "serve", "--tls=maybe" });
    defer freeArgv(allocator, bad_bool);
    try std.testing.expectError(error.InvalidBoolValue, parser.parse(bad_bool, options));
}

test "parser - combined short boolean flags and -- end-of-options separator" {
    const allocator = std.testing.allocator;
    var parser = init(allocator, std.testing.io);
    defer parser.deinit();

    const options = &[_]CLIOption{
        .{ .name = "verbose", .alias = "v", .description = "Verbose", .type = .bool },
        .{ .name = "dev", .alias = "d", .description = "Dev", .type = .bool },
        .{ .name = "name", .alias = "n", .description = "Name", .type = .string },
    };

    // Combined short flags + `--` separator passing flag-like positional args
    {
        const args = try makeArgv(allocator, &.{ "cli", "install", "-vd", "--", "--not-a-flag", "-x" });
        defer freeArgv(allocator, args);

        var parsed = try parser.parse(args, options);
        defer parsed.deinit(allocator);

        try std.testing.expectEqual(true, parsed.options.get("verbose").?.bool);
        try std.testing.expectEqual(true, parsed.options.get("dev").?.bool);
        try std.testing.expectEqual(@as(usize, 2), parsed.args.len);
        try std.testing.expectEqualStrings("--not-a-flag", parsed.args[0]);
        try std.testing.expectEqualStrings("-x", parsed.args[1]);
    }

    // Combining a non-boolean short option fails cleanly
    {
        const bad_combo = try makeArgv(allocator, &.{ "cli", "install", "-vn" });
        defer freeArgv(allocator, bad_combo);
        try std.testing.expectError(error.MissingOptionValue, parser.parse(bad_combo, options));
    }
}

test "parser - unknown options return error.UnknownOption by default" {
    const allocator = std.testing.allocator;
    var parser = init(allocator, std.testing.io);
    defer parser.deinit();

    const options = &[_]CLIOption{
        .{ .name = "verbose", .alias = "v", .description = "Verbose", .type = .bool },
    };

    const bad_long = try makeArgv(allocator, &.{ "cli", "run", "--bogus" });
    defer freeArgv(allocator, bad_long);
    try std.testing.expectError(error.UnknownOption, parser.parse(bad_long, options));

    const bad_short = try makeArgv(allocator, &.{ "cli", "run", "-z" });
    defer freeArgv(allocator, bad_short);
    try std.testing.expectError(error.UnknownOption, parser.parse(bad_short, options));

    // When allow_unknown_options is true, unknown options are skipped
    parser.allow_unknown_options = true;
    var parsed = try parser.parse(bad_long, options);
    defer parsed.deinit(allocator);
    try std.testing.expectEqualStrings("run", parsed.command[0]);
}
