const std = @import("std");
const terminal = @import("terminal.zig");

pub const Spinner = struct {
    frames: []const []const u8,
    current: usize = 0,
    message: []const u8,
    io: std.Io,

    pub fn init(io: std.Io, message: []const u8) Spinner {
        terminal.setWinConsole();
        return Spinner{
            .frames = &[_][]const u8{ "⠋", "⠙", "⠹", "⠸", "⠼", "⠴", "⠦", "⠧", "⠇", "⠏" },
            .message = message,
            .io = io,
            .current = 0,
        };
    }

    pub fn tick(self: *Spinner) void {
        terminal.print(self.io, "\r{s} {s}", .{ self.frames[self.current], self.message });
        self.current = (self.current + 1) % self.frames.len;

        std.Io.sleep(self.io, .fromMilliseconds(100), .awake) catch {};
    }

    pub fn stop(self: *Spinner, message: []const u8) void {
        terminal.clearLine(self.io);
        terminal.print(self.io, "\r{s}\n", .{message});
    }

    pub fn failed(self: *Spinner, message: []const u8) void {
        terminal.clearLine(self.io);
        terminal.printColored(self.io, &.{.red}, "\r❌ {s}\n", .{message});
    }

    pub fn success(self: *Spinner, message: []const u8) void {
        terminal.clearLine(self.io);
        terminal.printColored(self.io, &.{.green}, "\r✅ {s}\n", .{message});
    }
};
