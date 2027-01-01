const builtin = @import("builtin");

pub const impl = switch (builtin.os.tag) {
    .linux => @import("platform/linux.zig"),
    .freebsd => @import("platform/freebsd.zig"),
    .macos => @import("platform/macos.zig"),
    else => @compileError("unsupported OS: only Linux, FreeBSD and macOS are supported"),
};
