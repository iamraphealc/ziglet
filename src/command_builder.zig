const std = @import("std");
const Allocator = std.mem.Allocator;
const types = @import("types.zig");
const CLICommand = types.CLICommand;
const CLIBuilder = @import("cli_builder.zig");
const CLIOption = types.CLIOption;

const Self = @This();

cmd: CLICommand,
parent: *CLIBuilder,
allocator: Allocator,
options: std.ArrayList(CLIOption),
aliases_list: std.ArrayList([]const u8),
subcommands_list: std.ArrayList(CLICommand),
err: ?Allocator.Error = null,

fn defaultAction(args: types.CommandContext) anyerror!void {
    _ = args;
}

pub fn init(allocator: Allocator, parent: *CLIBuilder, name: []const u8, description: []const u8) Self {
    return Self{
        .parent = parent,
        .options = .empty,
        .aliases_list = .empty,
        .subcommands_list = .empty,
        .cmd = .{
            .name = name,
            .description = description,
            .action = defaultAction,
        },
        .allocator = allocator,
        .err = null,
    };
}

pub fn deinit(self: *Self) void {
    self.options.deinit(self.allocator);
    self.aliases_list.deinit(self.allocator);
    self.subcommands_list.deinit(self.allocator);
}

pub fn alias(self: Self, name: []const u8) Self {
    var next = self;
    if (next.err == null) {
        next.aliases_list.append(next.allocator, name) catch |e| {
            next.err = e;
        };
    }
    return next;
}

pub fn subcommand(self: Self, sub: CLICommand) Self {
    var next = self;
    if (next.err == null) {
        next.subcommands_list.append(next.allocator, sub) catch |e| {
            next.err = e;
        };
    }
    return next;
}

pub fn option(self: Self, config: CLIOption) Self {
    var next = self;
    if (next.err == null) {
        next.options.append(next.allocator, config) catch |e| {
            next.err = e;
        };
    }
    return next;
}

pub fn action(
    self: Self,
    handler: *const fn (types.CommandContext) anyerror!void,
) Self {
    var next = self;
    next.cmd.action = handler;
    return next;
}

pub fn showHelp(self: Self) !void {
    try self.finalize();
    self.parent.showHelp();
}

pub fn finalize(self: Self) !void {
    var mutable = self;
    errdefer mutable.options.deinit(mutable.allocator);
    errdefer mutable.aliases_list.deinit(mutable.allocator);
    errdefer mutable.subcommands_list.deinit(mutable.allocator);

    if (mutable.err) |e| return e;

    if (mutable.options.items.len > 0) {
        const owned = try mutable.options.toOwnedSlice(mutable.allocator);
        errdefer mutable.allocator.free(owned);
        try mutable.parent.trackOwnedOptions(owned);
        mutable.cmd.options = owned;
    } else {
        mutable.options.deinit(mutable.allocator);
    }

    if (mutable.aliases_list.items.len > 0) {
        const owned = try mutable.aliases_list.toOwnedSlice(mutable.allocator);
        errdefer mutable.allocator.free(owned);
        try mutable.parent.trackOwnedAliases(owned);
        mutable.cmd.aliases = owned;
    } else {
        mutable.aliases_list.deinit(mutable.allocator);
    }

    if (mutable.subcommands_list.items.len > 0) {
        const owned = try mutable.subcommands_list.toOwnedSlice(mutable.allocator);
        errdefer mutable.allocator.free(owned);
        try mutable.parent.trackOwnedSubcommands(owned);
        mutable.cmd.subcommands = owned;
    } else {
        mutable.subcommands_list.deinit(mutable.allocator);
    }

    try mutable.parent.addCommand(mutable.cmd);
}
