//! Utility functions for printing colored text to the terminal.
//!
//! ### Usage examples:
//!
//! ```zig
//! var color = Color.init(allocator);
//! defer color.deinit();
//!
//! // Method chaining
//! const styled = try color.bold().cyan().underline().paint("Hello World");
//!
//! // Or using the colored helper
//! var red_text = try Color.colored(allocator, "Error!", .{Color.red, Color.bold});
//! defer red_text.instance.deinit();
//!
//! // Background + foreground
//! const highlighted = try color.bgYellow().black().paint("Warning");
//! ```
//!
const std = @import("std");

codes: std.ArrayList(u8),
allocator: std.mem.Allocator,
// Store allocated strings to prevent use-after-free
buckets: std.ArrayList([]u8),

const Self = @This();

pub fn init(allocator: std.mem.Allocator) Self {
    return Self{
        .codes = .empty,
        .allocator = allocator,
        .buckets = .empty,
    };
}

pub fn deinit(self: *Self) void {
    self.codes.deinit(self.allocator);
    for (self.buckets.items) |bucket| {
        self.allocator.free(bucket);
    }
    self.buckets.deinit(self.allocator);
}

fn addCode(self: *Self, code: []const u8) *Self {
    if (self.codes.items.len > 0) {
        self.codes.appendSlice(self.allocator, ";") catch {};
    }
    self.codes.appendSlice(self.allocator, code) catch {};
    return self;
}

// Style methods - each returns *Color for chaining
pub fn reset(self: *Self) *Self {
    self.codes.clearRetainingCapacity();
    return self;
}

pub fn bold(self: *Self) *Self {
    return self.addCode("1");
}

pub fn dim(self: *Self) *Self {
    return self.addCode("2");
}

pub fn italic(self: *Self) *Self {
    return self.addCode("3");
}

pub fn underline(self: *Self) *Self {
    return self.addCode("4");
}

pub fn blink(self: *Self) *Self {
    return self.addCode("5");
}

pub fn rapidBlink(self: *Self) *Self {
    return self.addCode("6");
}

pub fn reverse(self: *Self) *Self {
    return self.addCode("7");
}

pub fn hidden(self: *Self) *Self {
    return self.addCode("8");
}

pub fn strikethrough(self: *Self) *Self {
    return self.addCode("9");
}

// Foreground colors
pub fn black(self: *Self) *Self {
    return self.addCode("30");
}

pub fn red(self: *Self) *Self {
    return self.addCode("31");
}

pub fn green(self: *Self) *Self {
    return self.addCode("32");
}

pub fn yellow(self: *Self) *Self {
    return self.addCode("33");
}

pub fn blue(self: *Self) *Self {
    return self.addCode("34");
}

pub fn magenta(self: *Self) *Self {
    return self.addCode("35");
}

pub fn cyan(self: *Self) *Self {
    return self.addCode("36");
}

pub fn white(self: *Self) *Self {
    return self.addCode("37");
}

pub fn gray(self: *Self) *Self {
    return self.addCode("90");
}

pub fn redBright(self: *Self) *Self {
    return self.addCode("91");
}

pub fn greenBright(self: *Self) *Self {
    return self.addCode("92");
}

pub fn yellowBright(self: *Self) *Self {
    return self.addCode("93");
}

pub fn blueBright(self: *Self) *Self {
    return self.addCode("94");
}

pub fn magentaBright(self: *Self) *Self {
    return self.addCode("95");
}

pub fn cyanBright(self: *Self) *Self {
    return self.addCode("96");
}

pub fn whiteBright(self: *Self) *Self {
    return self.addCode("97");
}

// Background colors
pub fn bgBlack(self: *Self) *Self {
    return self.addCode("40");
}

pub fn bgRed(self: *Self) *Self {
    return self.addCode("41");
}

pub fn bgGreen(self: *Self) *Self {
    return self.addCode("42");
}

pub fn bgYellow(self: *Self) *Self {
    return self.addCode("43");
}

pub fn bgBlue(self: *Self) *Self {
    return self.addCode("44");
}

pub fn bgMagenta(self: *Self) *Self {
    return self.addCode("45");
}

pub fn bgCyan(self: *Self) *Self {
    return self.addCode("46");
}

pub fn bgWhite(self: *Self) *Self {
    return self.addCode("47");
}

pub fn bgGray(self: *Self) *Self {
    return self.addCode("100");
}

pub fn bgRedBright(self: *Self) *Self {
    return self.addCode("101");
}

pub fn bgGreenBright(self: *Self) *Self {
    return self.addCode("102");
}

pub fn bgYellowBright(self: *Self) *Self {
    return self.addCode("103");
}

pub fn bgBlueBright(self: *Self) *Self {
    return self.addCode("104");
}

pub fn bgMagentaBright(self: *Self) *Self {
    return self.addCode("105");
}

pub fn bgCyanBright(self: *Self) *Self {
    return self.addCode("106");
}

pub fn bgWhiteBright(self: *Self) *Self {
    return self.addCode("107");
}

/// Apply the accumulated styles to text
pub fn paint(self: *Self, text: []const u8) ![]const u8 {
    var result: std.ArrayList(u8) = .empty;
    defer result.deinit(self.allocator);

    try result.appendSlice(self.allocator, "\x1b[");
    try result.appendSlice(self.allocator, self.codes.items);
    try result.appendSlice(self.allocator, "m");
    try result.appendSlice(self.allocator, text);
    try result.appendSlice(self.allocator, "\x1b[0m");

    const painted = try result.toOwnedSlice(self.allocator);
    try self.buckets.append(self.allocator, painted);
    return painted;
}

/// Get the ANSI code string without painting
///
/// Caller must free the returned memory
pub fn ansiCode(self: *Self) ![]const u8 {
    var result: std.ArrayList(u8) = .empty;
    defer result.deinit(self.allocator);

    try result.appendSlice(self.allocator, "\x1b[");
    try result.appendSlice(self.allocator, self.codes.items);
    try result.appendSlice(self.allocator, "m");

    return try result.toOwnedSlice(self.allocator);
}

/// Helper to create colored text with one call
///
/// * `allocator` - The allocator to use for memory allocation
/// * `text` - The text to color
/// * `styles` - A slice of Style enum values to apply
///
/// ### Usage
///
/// ```zig
/// var colored_text = try Color.colored(allocator, "Error!", &[_]Style{.red, .bold});
/// defer colored_text.deinit();
/// std.debug.print("{s}\n", .{colored_text.result});
/// ```
///
/// Caller must call deinit on the returned Colored instance
pub fn colored(allocator: std.mem.Allocator, text: []const u8, styles: []const Style) !Colored {
    var color = Self.init(allocator);
    errdefer color.deinit();

    // Apply all styles
    for (styles) |style| {
        _ = style.applyTo(&color);
    }

    const painted = try color.paint(text);

    return Colored{
        .result = painted,
        .instance = color,
    };
}

/// Helper to create colored text with formatting arguments
///
/// * `allocator` - The allocator to use for memory allocation
/// * `text` - The text to color (can contain format specifiers like {s}, {d}, etc.)
/// * `styles` - A slice of Style enum values to apply
/// * `args` - Arguments to format into the text
///
/// ### Usage
///
/// ```zig
/// var colored_text = try Color.coloredWithArgs(allocator, "Error: {s}", &[_]Style{.red, .bold}, .{"Something went wrong"});
/// defer colored_text.deinit();
/// std.debug.print("{s}\n", .{colored_text.result});
/// ```
///
/// Caller must call deinit on the returned Colored instance
pub fn coloredWithArgs(allocator: std.mem.Allocator, comptime text: []const u8, styles: []const Style, args: anytype) !Colored {
    var color = Self.init(allocator);
    errdefer color.deinit();

    // Apply all styles
    for (styles) |style| {
        _ = style.applyTo(&color);
    }

    const formatted = try std.fmt.allocPrint(allocator, text, args);
    defer allocator.free(formatted);

    const painted = try color.paint(formatted);

    return Colored{
        .result = painted,
        .instance = color,
    };
}

/// A struct that holds both the colored text and the Color instance used to generate it
pub const Colored = struct {
    /// The Color instance used to generate the colored text
    instance: Self,
    /// The colored text
    result: []const u8,

    /// Deinitializes the Color instance and frees allocated memory
    pub fn deinit(self: *Colored) void {
        self.instance.deinit();
    }
};

/// Enum representing different ANSI color and style codes
pub const Style = enum {
    black,
    cyan,
    bold,
    red,
    green,
    yellow,
    blue,
    magenta,
    white,
    gray,
    red_bright,
    green_bright,
    yellow_bright,
    blue_bright,
    magenta_bright,
    cyan_bright,
    white_bright,
    underline,
    italic,
    dim,
    blink,
    rapid_blink,
    reverse,
    hidden,
    strikethrough,
    reset,
    // Backgrounds
    bg_black,
    bg_red,
    bg_green,
    bg_yellow,
    bg_blue,
    bg_magenta,
    bg_cyan,
    bg_white,
    bg_gray,
    bg_red_bright,
    bg_green_bright,
    bg_yellow_bright,
    bg_blue_bright,
    bg_magenta_bright,
    bg_cyan_bright,
    bg_white_bright,

    /// Returns the ANSI SGR code string for this style.
    pub fn code(self: Style) []const u8 {
        return switch (self) {
            .reset => "0",
            .bold => "1",
            .dim => "2",
            .italic => "3",
            .underline => "4",
            .blink => "5",
            .rapid_blink => "6",
            .reverse => "7",
            .hidden => "8",
            .strikethrough => "9",
            .black => "30",
            .red => "31",
            .green => "32",
            .yellow => "33",
            .blue => "34",
            .magenta => "35",
            .cyan => "36",
            .white => "37",
            .gray => "90",
            .red_bright => "91",
            .green_bright => "92",
            .yellow_bright => "93",
            .blue_bright => "94",
            .magenta_bright => "95",
            .cyan_bright => "96",
            .white_bright => "97",
            .bg_black => "40",
            .bg_red => "41",
            .bg_green => "42",
            .bg_yellow => "43",
            .bg_blue => "44",
            .bg_magenta => "45",
            .bg_cyan => "46",
            .bg_white => "47",
            .bg_gray => "100",
            .bg_red_bright => "101",
            .bg_green_bright => "102",
            .bg_yellow_bright => "103",
            .bg_blue_bright => "104",
            .bg_magenta_bright => "105",
            .bg_cyan_bright => "106",
            .bg_white_bright => "107",
        };
    }

    /// Applies this style to a Color instance.
    pub fn applyTo(self: Style, c: *Self) *Self {
        if (self == .reset) return c.reset();
        return c.addCode(self.code());
    }
};

/// Writes styled formatted text directly to a `std.Io.Writer` with zero heap allocations.
pub fn writeColored(writer: *std.Io.Writer, styles: []const Style, comptime fmt: []const u8, args: anytype) !void {
    if (styles.len == 0) {
        try writer.print(fmt, args);
        return;
    }

    try writer.writeAll("\x1b[");
    for (styles, 0..) |style, i| {
        if (i > 0) try writer.writeByte(';');
        try writer.writeAll(style.code());
    }
    try writer.writeByte('m');
    try writer.print(fmt, args);
    try writer.writeAll("\x1b[0m");
}

/// Helper function to apply multiple styles
pub fn applyStyles(color: *Self, styles: []const Style) *Self {
    for (styles) |style| {
        _ = style.applyTo(color);
    }
    return color;
}

test "color - writeColored zero-alloc output" {
    var buf: [256]u8 = undefined;
    var writer = std.Io.Writer.fixed(&buf);

    try writeColored(&writer, &.{ .red, .bold }, "Hello {s}", .{"World"});
    try std.testing.expectEqualStrings("\x1b[31;1mHello World\x1b[0m", writer.buffered());
}

test "color - writeColored with empty styles writes plain text" {
    var buf: [64]u8 = undefined;
    var writer = std.Io.Writer.fixed(&buf);

    try writeColored(&writer, &.{}, "Plain {d}", .{42});
    try std.testing.expectEqualStrings("Plain 42", writer.buffered());
}

test "color - builder chaining and colored helpers" {
    const allocator = std.testing.allocator;

    var c = Self.init(allocator);
    defer c.deinit();

    const painted = try c.bold().cyan().paint("Zig");
    try std.testing.expectEqualStrings("\x1b[1;36mZig\x1b[0m", painted);

    var helper = try coloredWithArgs(allocator, "Count: {d}", &.{ .green, .underline }, .{7});
    defer helper.deinit();
    try std.testing.expectEqualStrings("\x1b[32;4mCount: 7\x1b[0m", helper.result);
}
