const std = @import("std");
const Io = std.Io;
const Allocator = std.mem.Allocator;

pub const FilesystemInfo = struct {
    mount_point: []const u8,
    fs_type: []const u8,
    total: u64,
    used: u64,
    available: u64,
};

pub const NetworkInfo = struct {
    iface_name: []const u8,
    rx_bytes: u64,
    tx_bytes: u64,
};

pub const ProcessInfo = struct {
    pid: u32,
    proc_name: []const u8,
    mem_rss: u64,
};

pub const SystemInfo = struct {
    cpu_model: []const u8,
    cpu_cores: u32,
    cpu_usage_percent: f64,
    load_avg: [3]f64,
    mem_total: u64,
    mem_available: u64,
    swap_total: u64,
    swap_free: u64,
    uptime_seconds: u64,
    os_version: []const u8,
    filesystems: []const FilesystemInfo,
    interfaces: []const NetworkInfo,
    top_processes: []const ProcessInfo,
    service_count: u32,
    service_manager: []const u8,
    package_count: u32,
    package_manager: []const u8,
};

pub const DiskUsage = struct {
    total: u64,
    used: u64,
    available: u64,
};

pub fn runCommand(allocator: Allocator, io: Io, argv: []const []const u8) ![]u8 {
    const result = try std.process.run(allocator, io, .{
        .argv = argv,
    });
    defer allocator.free(result.stderr);
    if (result.term != .exited or result.term.exited != 0) {
        allocator.free(result.stdout);
        return error.FileNotFound;
    }
    return result.stdout;
}
