const std = @import("std");
const builtin = @import("builtin");

pub const impl = switch (builtin.os.tag) {
    .linux => @import("platform/linux.zig"),
    .freebsd => @import("platform/freebsd.zig"),
    .macos => @import("platform/macos.zig"),
    else => @compileError("unsupported OS: only Linux, FreeBSD and macOS are supported"),
};

/// Installed apps and Library data can contain bundled dependencies that
/// look like project build artifacts. Only explicit cache rules apply there.
pub fn isAppData(path: []const u8) bool {
    if (builtin.os.tag != .macos) return false;
    var components = std.mem.tokenizeScalar(u8, path, '/');
    while (components.next()) |part| {
        if (std.ascii.eqlIgnoreCase(part, "Library") or std.ascii.endsWithIgnoreCase(part, ".app")) return true;
    }
    return false;
}
