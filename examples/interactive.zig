const std = @import("std");
const ziglet = @import("ziglet");
const interactive = ziglet.utils.interactive;
const terminal = ziglet.utils.terminal;

pub fn main(init: std.process.Init) !void {
    const allocator = init.gpa;
    const io = init.io;

    const build_modes = &[_][]const u8{ "Debug", "ReleaseSafe", "ReleaseFast", "ReleaseSmall" };
    const mode_idx = interactive.select(io, build_modes, .{
        .prompt = "Select a build mode:",
        .pointer = "❯",
        .active_styles = &.{ .bold, .cyan },
        .checked_styles = &.{ .bold, .green },
    }) catch |err| switch (err) {
        error.Cancelled => {
            terminal.printColored(io, &.{.yellow}, "Selection cancelled.\n", .{});
            return;
        },
        else => return err,
    };

    terminal.print(io, "Building with mode: {s}\n\n", .{build_modes[mode_idx]});

    const features = &[_][]const u8{ "Logging", "Metrics", "Tracing", "Hot Reload" };
    const chosen = interactive.multiSelect(allocator, io, features, .{
        .prompt = "Enable optional features:",
        .pointer = "❯",
        .selected_prefix = "●",
        .unselected_prefix = "○",
    }) catch |err| switch (err) {
        error.Cancelled => {
            terminal.printColored(io, &.{.yellow}, "Feature selection cancelled.\n", .{});
            return;
        },
        else => return err,
    };
    defer allocator.free(chosen);

    terminal.printColored(io, &.{ .bold, .green }, "Selected features ({d}):\n", .{chosen.len});
    for (chosen) |idx| {
        terminal.print(io, "  - {s}\n", .{features[idx]});
    }
}
