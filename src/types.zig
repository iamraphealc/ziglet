const std = @import("std");

pub const OptionType = enum { number, bool, string };

pub const Value = union(enum) {
    bool: bool,
    string: []const u8,
    number: f64,
    undefined,
};

pub const CLIOption = struct {
    name: []const u8,
    alias: ?[]const u8 = null,
    description: []const u8,
    type: OptionType,
    required: bool = false,
    default: ?Value = null,
    choices: ?[]const []const u8 = null,
};

/// #### Context that is passed to each command action.
///
/// `name`: The name of the CLI application.
///
/// `version`: The version of the CLI application.
///
/// `args`: The arguments passed to the command from the command line. For example, if the command line was "install pk1 pk2", `args` would be `["pk1", "pk2"]`.
///
/// `options`: The options parsed from the command line.
///
/// `allocator`: The allocator to use for memory management.
pub const CommandContext = struct {
    /// The name of the CLI application.
    name: []const u8,
    /// The version of the CLI application.
    version: []const u8,
    /// The arguments passed to the command from the command line. For example, if the command line was "install pk1 pk2", `args` would be `["pk1", "pk2"]`.
    args: []const []const u8,
    /// The number of arguments passed to the command.
    arg_count: usize,
    /// The options parsed from the command line.
    options: std.StringHashMap(Value),
    /// The allocator to use for memory management.
    allocator: std.mem.Allocator,
    /// The command that was executed.
    command: []const u8,
    /// The init object from the main function.
    init: std.process.Init,
};

pub const CLICommand = struct {
    name: []const u8,
    description: []const u8,
    aliases: ?[]const []const u8 = null,
    options: ?[]const CLIOption = null,
    subcommands: ?[]const CLICommand = null,
    action: *const fn (CommandContext) anyerror!void,
};

pub const CLIConfig = struct {
    name: []const u8,
    version: []const u8,
    description: ?[]const u8,
    commands: std.StringHashMap(CLICommand),
    globalOptions: ?[]const CLIOption,
};

pub const ParsedArgs = struct {
    command: []const []const u8,
    args: []const []const u8,
    options: std.StringHashMap(Value),

    pub fn deinit(self: *ParsedArgs, allocator: std.mem.Allocator) void {
        allocator.free(self.command);
        allocator.free(self.args);
        self.options.deinit();
    }
};
