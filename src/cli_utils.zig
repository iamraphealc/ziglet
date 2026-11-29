const Value = @import("types.zig").Value;
const std = @import("std");

pub fn takeBool(value: Value) !bool {
    if (value == .bool) {
        return value.bool;
    } else if (value == .string) {
        const string_value = value.string;

        if (std.mem.eql(u8, string_value, "true")) {
            return true;
        } else if (std.mem.eql(u8, string_value, "false")) {
            return false;
        } else {
            return error.ValueNotBool;
        }
    } else {
        return error.ValueNotBool;
    }
}

pub fn takeString(value: Value) ![]const u8 {
    if (value == .string) {
        return value.string;
    } else {
        return error.ValueNotString;
    }
}

pub fn takeNumber(value: Value) !f64 {
    if (value == .number) {
        return value.number;
    } else {
        return error.ValueNotNumber;
    }
}

test "cli_utils - takeBool, takeString, takeNumber" {
    try std.testing.expectEqual(true, try takeBool(.{ .bool = true }));
    try std.testing.expectEqual(false, try takeBool(.{ .bool = false }));
    try std.testing.expectEqual(true, try takeBool(.{ .string = "true" }));
    try std.testing.expectEqual(false, try takeBool(.{ .string = "false" }));
    try std.testing.expectError(error.ValueNotBool, takeBool(.{ .string = "yes" }));
    try std.testing.expectError(error.ValueNotBool, takeBool(.{ .number = 1.0 }));
    try std.testing.expectError(error.ValueNotBool, takeBool(.undefined));

    try std.testing.expectEqualStrings("hello", try takeString(.{ .string = "hello" }));
    try std.testing.expectError(error.ValueNotString, takeString(.{ .number = 42 }));
    try std.testing.expectError(error.ValueNotString, takeString(.{ .bool = true }));

    try std.testing.expectEqual(@as(f64, 3.14), try takeNumber(.{ .number = 3.14 }));
    try std.testing.expectError(error.ValueNotNumber, takeNumber(.{ .string = "3.14" }));
    try std.testing.expectError(error.ValueNotNumber, takeNumber(.{ .bool = false }));
}
