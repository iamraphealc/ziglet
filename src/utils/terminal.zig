const std = @import("std");
const Allocator = std.mem.Allocator;
pub const Color = @import("color.zig");

pub fn print(io: std.Io, comptime fmt: []const u8, args: anytype) void {
    var buffer: [1024]u8 = undefined;

    var stdout = std.Io.File.stdout();
    var writer = stdout.writer(io, &buffer);
    var writer_interface = &writer.interface;

    writer_interface.print(fmt, args) catch |err| {
        std.log.err("Failed to write to stdout: {s}\n", .{@errorName(err)});
    };

    defer writer_interface.flush() catch |err| {
        std.log.err("Failed to flush: {s}\n", .{@errorName(err)});
    };
}

pub fn eprint(io: std.Io, comptime fmt: []const u8, args: anytype) void {
    var buffer: [1024]u8 = undefined;

    var stderr = std.Io.File.stderr();
    var writer = stderr.writer(io, &buffer);
    var writer_interface = &writer.interface;

    writer_interface.print(fmt, args) catch |err| {
        std.log.err("Failed to write to stderr: {s}\n", .{@errorName(err)});
    };

    defer writer_interface.flush() catch |err| {
        std.log.err("Failed to flush: {s}\n", .{@errorName(err)});
    };
}

pub fn writerPrint(writer: *std.Io.Writer, comptime fmt: []const u8, args: anytype) void {
    writer.print(fmt, args) catch |err| {
        std.log.err("Failed to write: {s}\n", .{@errorName(err)});
    };

    defer writer.flush() catch |err| {
        std.log.err("Failed to flush: {s}\n", .{@errorName(err)});
    };
}

/// Prints colored text to stdout with zero heap allocations.
pub fn printColored(io: std.Io, styles: []const Color.Style, comptime fmt: []const u8, args: anytype) void {
    var buffer: [1024]u8 = undefined;
    var stdout = std.Io.File.stdout();
    var writer = stdout.writer(io, &buffer);
    var writer_interface = &writer.interface;

    Color.writeColored(writer_interface, styles, fmt, args) catch |err| {
        std.log.err("Failed to write colored text to stdout: {s}\n", .{@errorName(err)});
    };

    defer writer_interface.flush() catch |err| {
        std.log.err("Failed to flush: {s}\n", .{@errorName(err)});
    };
}

/// Prints colored text to stderr with zero heap allocations.
pub fn eprintColored(io: std.Io, styles: []const Color.Style, comptime fmt: []const u8, args: anytype) void {
    var buffer: [1024]u8 = undefined;
    var stderr = std.Io.File.stderr();
    var writer = stderr.writer(io, &buffer);
    var writer_interface = &writer.interface;

    Color.writeColored(writer_interface, styles, fmt, args) catch |err| {
        std.log.err("Failed to write colored text to stderr: {s}\n", .{@errorName(err)});
    };

    defer writer_interface.flush() catch |err| {
        std.log.err("Failed to flush: {s}\n", .{@errorName(err)});
    };
}

/// Writes colored text into an existing `std.Io.Writer` without flushing.
pub fn writeColored(writer: *std.Io.Writer, styles: []const Color.Style, comptime fmt: []const u8, args: anytype) void {
    Color.writeColored(writer, styles, fmt, args) catch |err| {
        std.log.err("Failed to write colored text: {s}\n", .{@errorName(err)});
    };
}

pub fn clearConsole(io: std.Io) void {
    print(io, "\x1B[2J\x1B[3J\x1B[H", .{});
}

pub fn hideCursor(io: std.Io) void {
    print(io, "\x1b[?25l", .{});
}

pub fn showCursor(io: std.Io) void {
    print(io, "\x1b[?25h", .{});
}

pub fn clearLine(io: std.Io) void {
    print(io, "\x1b[2K\r", .{});
}

// Declare the function that is missing from the std.os.windows.kernel32 bindings
pub extern "kernel32" fn SetConsoleOutputCP(
    wCodePageID: std.os.windows.UINT,
) callconv(.winapi) std.os.windows.BOOL;

/// Set console to UTF-8 on Windows
pub fn setWinConsole() void {
    // Define CP_UTF8 constant for Windows
    const CP_UTF8 = 65001;

    // Set console to UTF-8 on Windows
    if (@import("builtin").os.tag == .windows) {
        _ = SetConsoleOutputCP(CP_UTF8);
    }
}

/// Reads a line of input from the terminal, optionally displaying a prompt.
/// Allocates memory for the input using the provided allocator.
///
/// - `allocator`: The allocator to use for memory allocation.
/// - `prompt`: An optional prompt to display before reading input.
///
/// Returns the input as a slice of constant bytes, or an error if reading fails.
/// Caller owns the returned memory
pub fn readInput(allocator: std.mem.Allocator, io: std.Io, prompt: ?[]const u8) ![]const u8 {
    if (prompt) |p| {
        print(io, "{s}", .{p});
    }

    return try readLine(allocator, io, 4096, false);
}

/// Reads a numeric input from the terminal, optionally displaying a prompt message.
pub fn readInputNum(allocator: Allocator, io: std.Io, prompt: ?[]const u8) !u8 {
    if (prompt) |p| {
        print(io, "{s}", .{p});
    }

    const slice = try readLine(allocator, io, 256, false);
    defer allocator.free(slice);

    return try std.fmt.parseInt(u8, slice, 10);
}

/// Presents a selection menu to the user with the given options and message.
pub fn select(allocator: Allocator, io: std.Io, options: []const []const u8, message: []const u8) !usize {
    print(io, "{s}\n", .{message});

    for (options, 0..) |option, i| {
        print(io, "{d}. {s}\n", .{ i + 1, option });
    }

    while (true) {
        print(io, "> ", .{});

        const slice = try readLine(allocator, io, 256, false);
        defer allocator.free(slice);

        const index = std.fmt.parseInt(usize, slice, 10) catch {
            eprint(io, "Invalid index. Please enter a number.\n", .{});
            continue;
        };

        if (index > 0 and index <= options.len) {
            return index - 1;
        } else {
            eprint(io, "Invalid option. Please try again.\n", .{});
        }
    }
}

/// Prompts the user with the given `message` and waits for a confirmation input.
/// Returns `true` if the user confirms, `false` otherwise.
pub fn confirm(allocator: Allocator, io: std.Io, message: []const u8) !bool {
    while (true) {
        print(io, "{s} (y/n): ", .{message});

        const slice = try readLine(allocator, io, 256, true);
        defer allocator.free(slice);

        if (std.mem.eql(u8, slice, "y") or std.mem.eql(u8, slice, "yes")) {
            return true;
        } else if (std.mem.eql(u8, slice, "n") or std.mem.eql(u8, slice, "no")) {
            return false;
        } else {
            eprint(io, "Invalid input. Please enter y or n.\n", .{});
        }
    }
}

/// Reads a line of input from stdin, trimming trailing CR/LF characters.
/// Caller owns the returned memory.
pub fn readLine(allocator: std.mem.Allocator, io: std.Io, comptime max_size: usize, to_lower: bool) ![]const u8 {
    var stdin_buffer: [max_size]u8 = undefined;
    var stdin_reader = std.Io.File.stdin().reader(io, &stdin_buffer);
    const stdin = &stdin_reader.interface;

    const raw_line = try stdin.takeDelimiterExclusive('\n');
    const trimmed = std.mem.trimEnd(u8, raw_line, "\r\n");

    const out = try allocator.alloc(u8, trimmed.len);
    if (to_lower) {
        for (trimmed, 0..) |c, i| {
            out[i] = std.ascii.toLower(c);
        }
    } else {
        @memcpy(out, trimmed);
    }

    return out;
}

pub fn stripAnsi(allocator: std.mem.Allocator, input: []const u8) ![]u8 {
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(allocator);
    var i: usize = 0;

    while (i < input.len) {
        if (input[i] == 0x1b and i + 1 < input.len and input[i + 1] == '[') {
            i += 2;
            while (i < input.len and input[i] != 'm') i += 1;
            if (i < input.len) i += 1; // Only increment if we found 'm'
        } else {
            try out.append(allocator, input[i]);
            i += 1;
        }
    }
    return out.toOwnedSlice(allocator);
}

test "terminal - stripAnsi handles styled, plain, empty, and incomplete sequences" {
    const allocator = std.testing.allocator;

    const styled = try stripAnsi(allocator, "\x1b[31;1mError:\x1b[0m something \x1b[32mfailed\x1b[0m");
    defer allocator.free(styled);
    try std.testing.expectEqualStrings("Error: something failed", styled);

    const plain = try stripAnsi(allocator, "No ANSI here");
    defer allocator.free(plain);
    try std.testing.expectEqualStrings("No ANSI here", plain);

    const empty = try stripAnsi(allocator, "");
    defer allocator.free(empty);
    try std.testing.expectEqualStrings("", empty);

    const incomplete = try stripAnsi(allocator, "prefix\x1b[31");
    defer allocator.free(incomplete);
    try std.testing.expectEqualStrings("prefix", incomplete);
}
