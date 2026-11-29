const std = @import("std");
const terminal = @import("terminal.zig");
const Color = terminal.Color;
const printColored = terminal.printColored;

/// Represents an animation, encapsulating its properties and behavior.
/// Use this struct to manage animation state and logic within your application.
pub const Animation = struct {
    stop_animation: *std.atomic.Value(bool),
    status: *std.atomic.Value(i32),
    status_buffer: []const u8,
    mutex: std.Io.Mutex,
    io: std.Io,

    const Self = @This();

    pub fn init(stop_animation: *std.atomic.Value(bool), status: *std.atomic.Value(i32), io: std.Io) Self {
        return Self{
            .stop_animation = stop_animation,
            .status = status,
            .status_buffer = "",
            .mutex = .init,
            .io = io,
        };
    }

    pub const Status = enum(i32) { loading = 0, success = 1, failed = 2 };

    /// Displays a spinning animation alongside the provided message.
    pub fn spin(self: *Self, message: []const u8) void {
        const spinner_chars = [_]u8{ '|', '/', '-', '\\' };
        const success_icon = "✅ ";
        const error_icon = "❌ ";
        var i: usize = 0;

        while (!self.stop_animation.load(.seq_cst)) {
            switch (self.status.load(.seq_cst)) {
                @intFromEnum(Status.loading) => {
                    terminal.print(self.io, "\r{c} {s}...", .{ spinner_chars[i % spinner_chars.len], message });
                    std.Io.sleep(self.io, .fromMilliseconds(100), .awake) catch break;
                    i += 1;
                },
                @intFromEnum(Status.success) => {
                    const msg = self.getStatusMessage(message);
                    terminal.clearLine(self.io);
                    printColored(self.io, &.{.green}, "\r{s} {s}\n", .{ success_icon, msg });
                    return;
                },
                @intFromEnum(Status.failed) => {
                    const msg = self.getStatusMessage(message);
                    terminal.clearLine(self.io);
                    printColored(self.io, &.{.red}, "\r{s} {s}\n", .{ error_icon, msg });
                    return;
                },
                else => return,
            }
        }

        const final_msg = self.getStatusMessage(message);
        if (i > 0) terminal.clearLine(self.io);
        switch (self.status.load(.seq_cst)) {
            @intFromEnum(Status.success) => {
                printColored(self.io, &.{.green}, "\r{s} {s}\n", .{ success_icon, final_msg });
            },
            @intFromEnum(Status.failed) => {
                printColored(self.io, &.{.red}, "\r{s} {s}\n", .{ error_icon, final_msg });
            },
            else => {},
        }
    }

    fn getStatusMessage(self: *Self, fallback: []const u8) []const u8 {
        self.mutex.lockUncancelable(self.io);
        defer self.mutex.unlock(self.io);
        return if (self.status_buffer.len > 0) self.status_buffer else fallback;
    }

    /// Sets the current status and associated message for the animation.
    pub fn setStatus(self: *Self, status: Status, message: []const u8) void {
        self.mutex.lockUncancelable(self.io);
        self.status_buffer = message;
        self.mutex.unlock(self.io);
        self.status.store(@intFromEnum(status), .seq_cst);
    }
};

pub fn write(text: []const u8, delay: i64, io: std.Io) void {
    var i: usize = 0;

    while (i < text.len) {
        terminal.print(io, "\r{s}", .{text[0 .. i + 1]});

        i += 1;

        std.Io.sleep(io, .fromMilliseconds(delay), .awake) catch break;
    }
    terminal.print(io, "\n", .{});
}

/// A reusable, stateful terminal progress bar that callers drive with real work.
pub const ProgressBar = struct {
    total: usize,
    current: usize = 0,
    width: usize = 40,
    message: []const u8,
    io: std.Io,

    pub fn init(io: std.Io, message: []const u8, total: usize) ProgressBar {
        return .{
            .io = io,
            .message = message,
            .total = total,
        };
    }

    pub fn update(self: *ProgressBar, current: usize) void {
        self.current = @min(current, self.total);
        self.draw();
    }

    pub fn increment(self: *ProgressBar, delta: usize) void {
        self.update(self.current +| delta);
    }

    pub fn percent(self: *const ProgressBar) usize {
        if (self.total == 0) return 100;
        return (self.current * 100) / self.total;
    }

    pub fn render(self: *const ProgressBar, writer: *std.Io.Writer) !void {
        const pct = self.percent();
        const filled = if (self.total == 0) self.width else (self.current * self.width) / self.total;
        try writer.print("\r{s}: {d}% [", .{ self.message, pct });
        for (0..self.width) |idx| {
            try writer.writeByte(if (idx < filled) '=' else ' ');
        }
        try writer.writeByte(']');
    }

    pub fn draw(self: *const ProgressBar) void {
        var buf: [512]u8 = undefined;
        var stdout = std.Io.File.stdout();
        var writer = stdout.writer(self.io, &buf);
        self.render(&writer.interface) catch {};
        writer.interface.flush() catch {};
    }

    pub fn finish(self: *ProgressBar) void {
        self.current = self.total;
        self.draw();
        terminal.print(self.io, "\n", .{});
    }
};

pub fn progressBar(delay: i64, message: []const u8, io: std.Io) void {
    var pb = ProgressBar.init(io, message, 100);
    pb.width = 50;
    for (0..101) |i| {
        pb.update(i);
        std.Io.sleep(io, .fromMilliseconds(delay), .awake) catch break;
    }
    terminal.print(io, "\n", .{});
}

test "ProgressBar - renders percentage and bar width accurately" {
    var pb = ProgressBar.init(std.testing.io, "Downloading", 200);
    pb.width = 10;
    pb.current = 100;

    var buf: [128]u8 = undefined;
    var writer = std.Io.Writer.fixed(&buf);
    try pb.render(&writer);
    try std.testing.expectEqualStrings("\rDownloading: 50% [=====     ]", writer.buffered());

    // Zero total should not divide by zero
    var empty_pb = ProgressBar.init(std.testing.io, "Empty", 0);
    empty_pb.width = 4;
    var buf2: [128]u8 = undefined;
    var writer2 = std.Io.Writer.fixed(&buf2);
    try empty_pb.render(&writer2);
    try std.testing.expectEqualStrings("\rEmpty: 100% [====]", writer2.buffered());
}

test "Animation - setStatus and stop without UB when stopped while loading" {
    var stop = std.atomic.Value(bool).init(true);
    var status = std.atomic.Value(i32).init(@intFromEnum(Animation.Status.loading));

    var anim = Animation.init(&stop, &status, std.testing.io);
    // Stopping while still in .loading state should return cleanly, not hit unreachable
    anim.spin("Loading");

    anim.setStatus(.success, "Done!");
    try std.testing.expectEqual(@intFromEnum(Animation.Status.success), status.load(.seq_cst));
    try std.testing.expectEqualStrings("Done!", anim.getStatusMessage("fallback"));
}
