const std = @import("std");
const common = @import("common.zig");

pub export fn main(argc: c_int, argv: [*][*:0]const u8) c_int {
    defer common.arena.deinit();
    common.start() catch return 1;
    if (argc == 2 and common.eq(std.mem.span(argv[1]), "scope")) {
        common.line(common.scope(common.cwd() catch return 1));
        return 0;
    }
    common.line("Usage: amem scope");
    return 0;
}
