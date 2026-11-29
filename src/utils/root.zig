pub const terminal = @import("terminal.zig");
pub const Animation = @import("animation.zig");
pub const format = @import("format.zig");
pub const Spinner = @import("spinner.zig").Spinner;
pub const Color = @import("color.zig");
pub const interactive = @import("interactive.zig");

test {
    @import("std").testing.refAllDecls(@This());
}
