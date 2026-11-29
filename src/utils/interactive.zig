//! Interactive styled terminal menus with arrow-key (Up/Down) navigation.
//!
//! Supports both single-select (`SelectMenu` / `select`) and multi-select
//! (`MultiSelectMenu` / `multiSelect`) menus with customizable ANSI styling,
//! wrap-around navigation, Vim `j`/`k` keys, and clean Esc / Ctrl+C cancellation.

const std = @import("std");
const builtin = @import("builtin");
const Allocator = std.mem.Allocator;
const Color = @import("color.zig");
const terminal = @import("terminal.zig");

pub const InteractiveError = error{
    EmptyOptions,
    Cancelled,
    TerminalError,
    OutOfMemory,
};

pub const Key = enum {
    up,
    down,
    enter,
    space,
    escape,
    ctrl_c,
    char_j,
    char_k,
    other,
};

pub const Action = enum {
    continue_loop,
    submit,
    cancel,
};

pub const SelectConfig = struct {
    /// Prompt heading displayed above the menu items.
    prompt: []const u8,
    /// Pointer glyph shown next to the currently focused item.
    pointer: []const u8 = ">",
    /// Glyph shown for checked items in `MultiSelectMenu`.
    selected_prefix: []const u8 = "[x]",
    /// Glyph shown for unchecked items in `MultiSelectMenu`.
    unselected_prefix: []const u8 = "[ ]",
    /// ANSI styles applied to the prompt header.
    prompt_styles: []const Color.Style = &.{ .bold, .cyan },
    /// ANSI styles applied to the currently focused item.
    active_styles: []const Color.Style = &.{ .bold, .cyan },
    /// ANSI styles applied to non-focused items.
    inactive_styles: []const Color.Style = &.{.gray},
    /// ANSI styles applied to checked items in `MultiSelectMenu`.
    checked_styles: []const Color.Style = &.{ .bold, .green },
    /// ANSI styles applied to the keyboard hint footer.
    hint_styles: []const Color.Style = &.{.dim},
    /// Whether pressing Up on the first item wraps to the last (and vice versa).
    wrap_around: bool = true,
    /// Disable ANSI escape codes when true.
    no_color: bool = false,
};

fn writeStyled(
    writer: *std.Io.Writer,
    no_color: bool,
    styles: []const Color.Style,
    comptime fmt: []const u8,
    args: anytype,
) !void {
    if (no_color or styles.len == 0) {
        try writer.print(fmt, args);
    } else {
        try Color.writeColored(writer, styles, fmt, args);
    }
}

/// Parses raw POSIX/VT byte sequences into a `Key`.
pub fn parseAnsiKey(bytes: []const u8) Key {
    if (bytes.len == 0) return .other;

    if (bytes[0] == 0x03) return .ctrl_c;
    if (bytes[0] == '\r' or bytes[0] == '\n') return .enter;
    if (bytes[0] == ' ') return .space;
    if (bytes[0] == 'j' or bytes[0] == 'J') return .char_j;
    if (bytes[0] == 'k' or bytes[0] == 'K') return .char_k;

    if (bytes[0] == 0x1b) {
        if (bytes.len >= 3 and (bytes[1] == '[' or bytes[1] == 'O')) {
            return switch (bytes[2]) {
                'A' => .up,
                'B' => .down,
                else => .other,
            };
        }
        return .escape;
    }

    return .other;
}

/// Interactive single-option selection menu navigable with Up/Down arrow keys.
pub const SelectMenu = struct {
    items: []const []const u8,
    config: SelectConfig,
    cursor: usize = 0,

    pub fn init(items: []const []const u8, config: SelectConfig) InteractiveError!SelectMenu {
        if (items.len == 0) return error.EmptyOptions;
        return SelectMenu{
            .items = items,
            .config = config,
            .cursor = 0,
        };
    }

    pub fn moveUp(self: *SelectMenu) void {
        if (self.items.len == 0) return;
        if (self.cursor > 0) {
            self.cursor -= 1;
        } else if (self.config.wrap_around) {
            self.cursor = self.items.len - 1;
        }
    }

    pub fn moveDown(self: *SelectMenu) void {
        if (self.items.len == 0) return;
        if (self.cursor + 1 < self.items.len) {
            self.cursor += 1;
        } else if (self.config.wrap_around) {
            self.cursor = 0;
        }
    }

    pub fn handleKey(self: *SelectMenu, key: Key) Action {
        return switch (key) {
            .up, .char_k => {
                self.moveUp();
                return .continue_loop;
            },
            .down, .char_j => {
                self.moveDown();
                return .continue_loop;
            },
            .enter => .submit,
            .escape, .ctrl_c => .cancel,
            .space, .other => .continue_loop,
        };
    }

    /// Number of terminal lines occupied by `render()`.
    pub fn lineCount(self: *const SelectMenu) usize {
        // 1 prompt line + items.len + 1 hint line
        return self.items.len + 2;
    }

    /// Renders the menu into `writer` with zero heap allocations.
    pub fn render(self: *const SelectMenu, writer: *std.Io.Writer) !void {
        try writeStyled(writer, self.config.no_color, self.config.prompt_styles, "{s}\n", .{self.config.prompt});

        for (self.items, 0..) |item, i| {
            if (i == self.cursor) {
                try writeStyled(
                    writer,
                    self.config.no_color,
                    self.config.active_styles,
                    "  {s} {s}\n",
                    .{ self.config.pointer, item },
                );
            } else {
                try writeStyled(
                    writer,
                    self.config.no_color,
                    self.config.inactive_styles,
                    "    {s}\n",
                    .{item},
                );
            }
        }

        try writeStyled(
            writer,
            self.config.no_color,
            self.config.hint_styles,
            "  (Use Up/Down or j/k to move, Enter to select, Esc to cancel)\n",
            .{},
        );
    }

    /// Runs the interactive selection loop on the terminal and returns the selected index.
    pub fn run(self: *SelectMenu, io: std.Io) InteractiveError!usize {
        var raw = RawTerminal.enter() catch return error.TerminalError;
        defer raw.restore();

        terminal.hideCursor(io);
        defer terminal.showCursor(io);

        var first_draw = true;
        while (true) {
            self.draw(io, !first_draw);
            first_draw = false;

            const key = readKey() catch return error.TerminalError;
            switch (self.handleKey(key)) {
                .continue_loop => {},
                .submit => {
                    self.clearAndPrintSummary(io, self.items[self.cursor]);
                    return self.cursor;
                },
                .cancel => {
                    self.clearRendered(io);
                    return error.Cancelled;
                },
            }
        }
    }

    fn draw(self: *const SelectMenu, io: std.Io, redraw: bool) void {
        var buf: [4096]u8 = undefined;
        var stdout = std.Io.File.stdout();
        var writer = stdout.writer(io, &buf);
        const w = &writer.interface;

        if (redraw) {
            w.print("\x1b[{d}A\r\x1b[J", .{self.lineCount()}) catch {};
        }
        self.render(w) catch {};
        w.flush() catch {};
    }

    fn clearRendered(self: *const SelectMenu, io: std.Io) void {
        var buf: [128]u8 = undefined;
        var stdout = std.Io.File.stdout();
        var writer = stdout.writer(io, &buf);
        writer.interface.print("\x1b[{d}A\r\x1b[J", .{self.lineCount()}) catch {};
        writer.interface.flush() catch {};
    }

    fn clearAndPrintSummary(self: *const SelectMenu, io: std.Io, chosen: []const u8) void {
        var buf: [512]u8 = undefined;
        var stdout = std.Io.File.stdout();
        var writer = stdout.writer(io, &buf);
        const w = &writer.interface;

        w.print("\x1b[{d}A\r\x1b[J", .{self.lineCount()}) catch {};
        writeStyled(w, self.config.no_color, self.config.prompt_styles, "{s} ", .{self.config.prompt}) catch {};
        writeStyled(w, self.config.no_color, self.config.checked_styles, "{s}\n", .{chosen}) catch {};
        w.flush() catch {};
    }
};

/// Interactive multi-option selection menu navigable with Up/Down and toggled with Space.
pub const MultiSelectMenu = struct {
    allocator: Allocator,
    items: []const []const u8,
    selected: []bool,
    config: SelectConfig,
    cursor: usize = 0,

    pub fn init(allocator: Allocator, items: []const []const u8, config: SelectConfig) InteractiveError!MultiSelectMenu {
        if (items.len == 0) return error.EmptyOptions;
        const selected = try allocator.alloc(bool, items.len);
        @memset(selected, false);
        return MultiSelectMenu{
            .allocator = allocator,
            .items = items,
            .selected = selected,
            .config = config,
            .cursor = 0,
        };
    }

    pub fn deinit(self: *MultiSelectMenu) void {
        self.allocator.free(self.selected);
    }

    pub fn moveUp(self: *MultiSelectMenu) void {
        if (self.items.len == 0) return;
        if (self.cursor > 0) {
            self.cursor -= 1;
        } else if (self.config.wrap_around) {
            self.cursor = self.items.len - 1;
        }
    }

    pub fn moveDown(self: *MultiSelectMenu) void {
        if (self.items.len == 0) return;
        if (self.cursor + 1 < self.items.len) {
            self.cursor += 1;
        } else if (self.config.wrap_around) {
            self.cursor = 0;
        }
    }

    pub fn toggleCurrent(self: *MultiSelectMenu) void {
        if (self.cursor < self.selected.len) {
            self.selected[self.cursor] = !self.selected[self.cursor];
        }
    }

    pub fn handleKey(self: *MultiSelectMenu, key: Key) Action {
        return switch (key) {
            .up, .char_k => {
                self.moveUp();
                return .continue_loop;
            },
            .down, .char_j => {
                self.moveDown();
                return .continue_loop;
            },
            .space => {
                self.toggleCurrent();
                return .continue_loop;
            },
            .enter => .submit,
            .escape, .ctrl_c => .cancel,
            .other => .continue_loop,
        };
    }

    pub fn lineCount(self: *const MultiSelectMenu) usize {
        return self.items.len + 2;
    }

    /// Collects the selected indices into an owned slice. Caller must free it.
    pub fn selectedIndices(self: *const MultiSelectMenu, allocator: Allocator) ![]usize {
        var list: std.ArrayList(usize) = .empty;
        errdefer list.deinit(allocator);
        for (self.selected, 0..) |is_sel, idx| {
            if (is_sel) try list.append(allocator, idx);
        }
        return try list.toOwnedSlice(allocator);
    }

    /// Renders the multi-select menu into `writer` with zero heap allocations.
    pub fn render(self: *const MultiSelectMenu, writer: *std.Io.Writer) !void {
        try writeStyled(writer, self.config.no_color, self.config.prompt_styles, "{s}\n", .{self.config.prompt});

        for (self.items, 0..) |item, i| {
            const is_focused = i == self.cursor;
            const is_checked = self.selected[i];
            const box = if (is_checked) self.config.selected_prefix else self.config.unselected_prefix;
            const ptr = if (is_focused) self.config.pointer else " ";

            const styles = if (is_focused)
                self.config.active_styles
            else if (is_checked)
                self.config.checked_styles
            else
                self.config.inactive_styles;

            try writeStyled(writer, self.config.no_color, styles, "  {s} {s} {s}\n", .{ ptr, box, item });
        }

        try writeStyled(
            writer,
            self.config.no_color,
            self.config.hint_styles,
            "  (Use Up/Down to move, Space to toggle, Enter to confirm, Esc to cancel)\n",
            .{},
        );
    }

    /// Runs the interactive multi-select loop. Caller owns the returned slice of selected indices.
    pub fn run(self: *MultiSelectMenu, io: std.Io) InteractiveError![]usize {
        var raw = RawTerminal.enter() catch return error.TerminalError;
        defer raw.restore();

        terminal.hideCursor(io);
        defer terminal.showCursor(io);

        var first_draw = true;
        while (true) {
            self.draw(io, !first_draw);
            first_draw = false;

            const key = readKey() catch return error.TerminalError;
            switch (self.handleKey(key)) {
                .continue_loop => {},
                .submit => {
                    self.clearRendered(io);
                    return try self.selectedIndices(self.allocator);
                },
                .cancel => {
                    self.clearRendered(io);
                    return error.Cancelled;
                },
            }
        }
    }

    fn draw(self: *const MultiSelectMenu, io: std.Io, redraw: bool) void {
        var buf: [4096]u8 = undefined;
        var stdout = std.Io.File.stdout();
        var writer = stdout.writer(io, &buf);
        const w = &writer.interface;

        if (redraw) {
            w.print("\x1b[{d}A\r\x1b[J", .{self.lineCount()}) catch {};
        }
        self.render(w) catch {};
        w.flush() catch {};
    }

    fn clearRendered(self: *const MultiSelectMenu, io: std.Io) void {
        var buf: [128]u8 = undefined;
        var stdout = std.Io.File.stdout();
        var writer = stdout.writer(io, &buf);
        writer.interface.print("\x1b[{d}A\r\x1b[J", .{self.lineCount()}) catch {};
        writer.interface.flush() catch {};
    }
};

/// Convenience helper for an interactive styled single-select menu.
pub fn select(io: std.Io, items: []const []const u8, config: SelectConfig) InteractiveError!usize {
    var menu = try SelectMenu.init(items, config);
    return try menu.run(io);
}

/// Convenience helper for an interactive styled multi-select menu.
/// Caller owns the returned slice of selected indices.
pub fn multiSelect(allocator: Allocator, io: std.Io, items: []const []const u8, config: SelectConfig) InteractiveError![]usize {
    var menu = try MultiSelectMenu.init(allocator, items, config);
    defer menu.deinit();
    return try menu.run(io);
}

// ---------------------------------------------------------------------------
// Platform-specific raw terminal handling & key reading
// ---------------------------------------------------------------------------

const RawTerminal = if (builtin.os.tag == .windows) WindowsRawTerminal else PosixRawTerminal;

const WindowsRawTerminal = struct {
    const windows = std.os.windows;
    const STD_INPUT_HANDLE: windows.DWORD = @bitCast(@as(i32, -10));
    const STD_OUTPUT_HANDLE: windows.DWORD = @bitCast(@as(i32, -11));
    const ENABLE_PROCESSED_INPUT: windows.DWORD = 0x0001;
    const ENABLE_LINE_INPUT: windows.DWORD = 0x0002;
    const ENABLE_ECHO_INPUT: windows.DWORD = 0x0004;
    const ENABLE_VIRTUAL_TERMINAL_PROCESSING: windows.DWORD = 0x0004;

    extern "kernel32" fn GetStdHandle(nStdHandle: windows.DWORD) callconv(.winapi) ?windows.HANDLE;
    extern "kernel32" fn GetConsoleMode(hConsoleHandle: windows.HANDLE, lpMode: *windows.DWORD) callconv(.winapi) windows.BOOL;
    extern "kernel32" fn SetConsoleMode(hConsoleHandle: windows.HANDLE, dwMode: windows.DWORD) callconv(.winapi) windows.BOOL;

    stdin_handle: windows.HANDLE,
    orig_in_mode: windows.DWORD,
    stdout_handle: ?windows.HANDLE,
    orig_out_mode: windows.DWORD,

    fn enter() !WindowsRawTerminal {
        terminal.setWinConsole();

        const stdin_h = GetStdHandle(STD_INPUT_HANDLE) orelse return error.TerminalError;
        var orig_in: windows.DWORD = 0;
        if (GetConsoleMode(stdin_h, &orig_in) == .FALSE) return error.TerminalError;

        const raw_in = orig_in & ~(ENABLE_LINE_INPUT | ENABLE_ECHO_INPUT | ENABLE_PROCESSED_INPUT);
        if (SetConsoleMode(stdin_h, raw_in) == .FALSE) return error.TerminalError;

        var orig_out: windows.DWORD = 0;
        const stdout_h = GetStdHandle(STD_OUTPUT_HANDLE);
        if (stdout_h) |sh| {
            if (GetConsoleMode(sh, &orig_out) != .FALSE) {
                _ = SetConsoleMode(sh, orig_out | ENABLE_VIRTUAL_TERMINAL_PROCESSING);
            }
        }

        return WindowsRawTerminal{
            .stdin_handle = stdin_h,
            .orig_in_mode = orig_in,
            .stdout_handle = stdout_h,
            .orig_out_mode = orig_out,
        };
    }

    fn restore(self: *WindowsRawTerminal) void {
        _ = SetConsoleMode(self.stdin_handle, self.orig_in_mode);
        if (self.stdout_handle) |sh| {
            _ = SetConsoleMode(sh, self.orig_out_mode);
        }
    }
};

const PosixRawTerminal = struct {
    fd: std.posix.fd_t,
    orig: std.posix.termios,

    fn enter() !PosixRawTerminal {
        const fd = std.posix.STDIN_FILENO;
        const orig = try std.posix.tcgetattr(fd);
        var raw = orig;
        raw.lflag.ECHO = false;
        raw.lflag.ICANON = false;
        raw.lflag.ISIG = false;
        raw.cc[@intFromEnum(std.posix.V.MIN)] = 1;
        raw.cc[@intFromEnum(std.posix.V.TIME)] = 0;
        try std.posix.tcsetattr(fd, .FLUSH, raw);
        return PosixRawTerminal{ .fd = fd, .orig = orig };
    }

    fn restore(self: *PosixRawTerminal) void {
        std.posix.tcsetattr(self.fd, .FLUSH, self.orig) catch {};
    }
};

fn readKey() !Key {
    if (builtin.os.tag == .windows) {
        return readKeyWindows();
    } else {
        return readKeyPosix();
    }
}

const WinKeyDefs = if (builtin.os.tag == .windows) struct {
    const windows = std.os.windows;
    const KEY_EVENT: windows.WORD = 0x0001;
    const VK_RETURN: windows.WORD = 0x0D;
    const VK_ESCAPE: windows.WORD = 0x1B;
    const VK_SPACE: windows.WORD = 0x20;
    const VK_UP: windows.WORD = 0x26;
    const VK_DOWN: windows.WORD = 0x28;

    const KEY_EVENT_RECORD = extern struct {
        bKeyDown: windows.BOOL,
        wRepeatCount: windows.WORD,
        wVirtualKeyCode: windows.WORD,
        wVirtualScanCode: windows.WORD,
        uChar: extern union {
            UnicodeChar: windows.WCHAR,
            AsciiChar: u8,
        },
        dwControlKeyState: windows.DWORD,
    };

    const INPUT_RECORD = extern struct {
        EventType: windows.WORD,
        Event: extern union {
            KeyEvent: KEY_EVENT_RECORD,
            padding: [16]u8,
        },
    };

    extern "kernel32" fn ReadConsoleInputW(
        hConsoleInput: windows.HANDLE,
        lpBuffer: [*]INPUT_RECORD,
        nLength: windows.DWORD,
        lpNumberOfEventsRead: *windows.DWORD,
    ) callconv(.winapi) windows.BOOL;
} else struct {};

fn readKeyWindows() !Key {
    const stdin_h = WindowsRawTerminal.GetStdHandle(WindowsRawTerminal.STD_INPUT_HANDLE) orelse return error.TerminalError;
    var record: [1]WinKeyDefs.INPUT_RECORD = undefined;
    var count: std.os.windows.DWORD = 0;

    while (true) {
        if (WinKeyDefs.ReadConsoleInputW(stdin_h, &record, 1, &count) == .FALSE or count == 0) {
            return error.TerminalError;
        }
        if (record[0].EventType != WinKeyDefs.KEY_EVENT) continue;

        const ev = record[0].Event.KeyEvent;
        if (ev.bKeyDown == .FALSE) continue;

        if (ev.uChar.UnicodeChar == 0x03) return .ctrl_c;

        return switch (ev.wVirtualKeyCode) {
            WinKeyDefs.VK_UP => .up,
            WinKeyDefs.VK_DOWN => .down,
            WinKeyDefs.VK_RETURN => .enter,
            WinKeyDefs.VK_SPACE => .space,
            WinKeyDefs.VK_ESCAPE => .escape,
            else => switch (ev.uChar.UnicodeChar) {
                'j', 'J' => .char_j,
                'k', 'K' => .char_k,
                else => .other,
            },
        };
    }
}

fn readKeyPosix() !Key {
    var buf: [3]u8 = undefined;
    const n = try std.posix.read(std.posix.STDIN_FILENO, buf[0..1]);
    if (n == 0) return .escape;

    if (buf[0] == 0x1b) {
        // Attempt to read escape sequence bytes (e.g. `[A` or `[B`)
        const n2 = std.posix.read(std.posix.STDIN_FILENO, buf[1..3]) catch 0;
        return parseAnsiKey(buf[0 .. 1 + n2]);
    }
    return parseAnsiKey(buf[0..1]);
}

// ---------------------------------------------------------------------------
// Unit Tests
// ---------------------------------------------------------------------------

test "interactive - parseAnsiKey decodes arrows, enter, space, vim keys, and cancel" {
    try std.testing.expectEqual(Key.up, parseAnsiKey("\x1b[A"));
    try std.testing.expectEqual(Key.down, parseAnsiKey("\x1b[B"));
    try std.testing.expectEqual(Key.up, parseAnsiKey("\x1bOA"));
    try std.testing.expectEqual(Key.down, parseAnsiKey("\x1bOB"));
    try std.testing.expectEqual(Key.escape, parseAnsiKey("\x1b"));
    try std.testing.expectEqual(Key.enter, parseAnsiKey("\r"));
    try std.testing.expectEqual(Key.enter, parseAnsiKey("\n"));
    try std.testing.expectEqual(Key.space, parseAnsiKey(" "));
    try std.testing.expectEqual(Key.ctrl_c, parseAnsiKey("\x03"));
    try std.testing.expectEqual(Key.char_j, parseAnsiKey("j"));
    try std.testing.expectEqual(Key.char_k, parseAnsiKey("k"));
    try std.testing.expectEqual(Key.other, parseAnsiKey("x"));
}

test "SelectMenu - navigation with wrap-around, non-wrap, and actions" {
    const items = &[_][]const u8{ "Alpha", "Beta", "Gamma" };

    // Empty options returns error
    try std.testing.expectError(error.EmptyOptions, SelectMenu.init(&.{}, .{ .prompt = "Pick" }));

    // Wrap-around navigation (default)
    var menu = try SelectMenu.init(items, .{ .prompt = "Pick an option" });
    try std.testing.expectEqual(@as(usize, 0), menu.cursor);

    try std.testing.expectEqual(Action.continue_loop, menu.handleKey(.up));
    try std.testing.expectEqual(@as(usize, 2), menu.cursor); // wrapped to last

    try std.testing.expectEqual(Action.continue_loop, menu.handleKey(.down));
    try std.testing.expectEqual(@as(usize, 0), menu.cursor); // wrapped to first

    try std.testing.expectEqual(Action.continue_loop, menu.handleKey(.char_j));
    try std.testing.expectEqual(@as(usize, 1), menu.cursor);

    try std.testing.expectEqual(Action.continue_loop, menu.handleKey(.char_k));
    try std.testing.expectEqual(@as(usize, 0), menu.cursor);

    try std.testing.expectEqual(Action.submit, menu.handleKey(.enter));
    try std.testing.expectEqual(Action.cancel, menu.handleKey(.escape));
    try std.testing.expectEqual(Action.cancel, menu.handleKey(.ctrl_c));

    // Non-wrap navigation clamps at boundaries
    var clamped = try SelectMenu.init(items, .{ .prompt = "Pick", .wrap_around = false });
    clamped.moveUp();
    try std.testing.expectEqual(@as(usize, 0), clamped.cursor);
    clamped.moveDown();
    clamped.moveDown();
    clamped.moveDown();
    try std.testing.expectEqual(@as(usize, 2), clamped.cursor);
}

test "SelectMenu - renders styled and no_color output cleanly" {
    const items = &[_][]const u8{ "Debug", "ReleaseSafe", "ReleaseFast" };

    // Styled render
    var menu = try SelectMenu.init(items, .{
        .prompt = "Select build mode:",
        .pointer = ">",
    });
    menu.moveDown(); // focus ReleaseSafe

    var buf: [1024]u8 = undefined;
    var writer = std.Io.Writer.fixed(&buf);
    try menu.render(&writer);
    const styled = writer.buffered();

    try std.testing.expect(std.mem.indexOf(u8, styled, "\x1b[") != null);
    try std.testing.expect(std.mem.indexOf(u8, styled, "Select build mode:") != null);
    try std.testing.expect(std.mem.indexOf(u8, styled, "> ReleaseSafe") != null);
    try std.testing.expectEqual(@as(usize, 5), menu.lineCount());

    // Plain (no_color) render
    var plain_menu = try SelectMenu.init(items, .{
        .prompt = "Select build mode:",
        .pointer = ">",
        .no_color = true,
    });
    plain_menu.moveDown();

    var plain_buf: [1024]u8 = undefined;
    var plain_writer = std.Io.Writer.fixed(&plain_buf);
    try plain_menu.render(&plain_writer);
    const plain = plain_writer.buffered();

    try std.testing.expect(std.mem.indexOf(u8, plain, "\x1b[") == null);
    try std.testing.expect(std.mem.indexOf(u8, plain, "  > ReleaseSafe\n") != null);
    try std.testing.expect(std.mem.indexOf(u8, plain, "    Debug\n") != null);
}

test "MultiSelectMenu - toggle, navigate, render, and collect selected indices" {
    const allocator = std.testing.allocator;
    const items = &[_][]const u8{ "Logging", "Metrics", "Tracing" };

    var menu = try MultiSelectMenu.init(allocator, items, .{
        .prompt = "Enable features:",
        .no_color = true,
    });
    defer menu.deinit();

    // Toggle item 0 (Logging)
    try std.testing.expectEqual(Action.continue_loop, menu.handleKey(.space));
    // Move to item 2 (Tracing) and toggle
    try std.testing.expectEqual(Action.continue_loop, menu.handleKey(.down));
    try std.testing.expectEqual(Action.continue_loop, menu.handleKey(.down));
    try std.testing.expectEqual(Action.continue_loop, menu.handleKey(.space));

    var buf: [1024]u8 = undefined;
    var writer = std.Io.Writer.fixed(&buf);
    try menu.render(&writer);
    const out = writer.buffered();

    try std.testing.expect(std.mem.indexOf(u8, out, "    [x] Logging\n") != null);
    try std.testing.expect(std.mem.indexOf(u8, out, "    [ ] Metrics\n") != null);
    try std.testing.expect(std.mem.indexOf(u8, out, "  > [x] Tracing\n") != null);

    const chosen = try menu.selectedIndices(allocator);
    defer allocator.free(chosen);
    try std.testing.expectEqualSlices(usize, &.{ 0, 2 }, chosen);
}
