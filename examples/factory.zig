const std = @import("std");
const ziglet = @import("ziglet");
const CommandContext = ziglet.BuilderTypes.CommandContext;
const CLIBuilder = ziglet.CLIBuilder;

pub fn main(init: std.process.Init) !void {
    const arena = init.arena;
    const allocator = init.gpa;
    const args = try init.minimal.args.toSlice(arena.allocator());

    var cli = CLIBuilder.init(allocator, init, "my-cli", "0.1.0", "Factory builder example");
    defer cli.deinit();

    try cli.setGlobalOptions();

    // Global option
    try cli.option(.{
        .alias = "l",
        .name = "list",
        .description = "List lib directories",
        .type = .string,
    });

    try cli.command("greet", "Greet someone").option(.{
        .alias = "n",
        .name = "name",
        .required = true,
        .type = .string,
        .description = "Name to greet",
    }).action(greet).finalize();

    try cli.command("calc", "Calculate sum of two numbers").option(.{
        .alias = "a",
        .name = "a",
        .required = true,
        .type = .number,
        .description = "First number",
    }).option(.{
        .alias = "b",
        .name = "b",
        .required = true,
        .type = .number,
        .description = "Second number",
    }).action(calc).finalize();

    // Command without options
    try cli.command("status", "Show status").action(status).finalize();

    // Command with alias, parent option, and nested subcommand
    const commit_sub = ziglet.CLICommand{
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
        .action = commit,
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

    std.debug.print("Calculating sum.\n", .{});

    if (a_opt) |a| if (b_opt) |b| {
        const sum = a.number + b.number;
        std.debug.print("Sum: {d}\n", .{sum});
    };
}

fn status(ctx: CommandContext) !void {
    _ = ctx;
    std.debug.print("System status: All good!\n", .{});
}

fn commit(ctx: CommandContext) !void {
    const msg = ctx.options.get("message").?.string;
    const dry_run = if (ctx.options.get("dry-run")) |d| d.bool else false;
    std.debug.print("Committing '{s}' (dry_run={})\n", .{ msg, dry_run });
    for (ctx.args) |file| {
        std.debug.print("  file: {s}\n", .{file});
    }
}
