const std = @import("std");
const Io = std.Io;
const Allocator = std.mem.Allocator;
const common = @import("common.zig");
const c = @import("darwin");

pub const name = "macOS";
pub const FilesystemInfo = common.FilesystemInfo;
pub const NetworkInfo = common.NetworkInfo;
pub const ProcessInfo = common.ProcessInfo;
pub const SystemInfo = common.SystemInfo;
pub const DiskUsage = common.DiskUsage;
pub const runCommand = common.runCommand;

// /System/Volumes/Data exposes a second view of the writable startup volume.
pub const skip_dirs = [_][]const u8{
    "/System", "/dev", "/private/var/run", "/private/var/vm", "/Network",
};

pub fn isSkipDir(path: []const u8) bool {
    const normalized = std.mem.trimStart(u8, path, "/");
    // Avoid crossing into external drives from / but allow an explicit volume path.
    if (std.ascii.eqlIgnoreCase(normalized, "Volumes")) return true;
    for (skip_dirs) |skip| {
        const prefix = skip[1..];
        if (std.ascii.startsWithIgnoreCase(normalized, prefix) and
            (normalized.len == prefix.len or normalized[prefix.len] == '/')) return true;
    }
    return false;
}

pub fn diskUsage(_: Allocator, _: Io, path: []const u8) ?DiskUsage {
    const path_z = std.posix.toPosixPath(path) catch return null;
    var fs: c.struct_statvfs = undefined;
    if (c.statvfs(&path_z, &fs) != 0) return null;
    // APFS volumes share free space. Include space used by sibling volumes.
    return .{
        .total = fs.f_blocks * fs.f_frsize,
        .used = (fs.f_blocks -| fs.f_bfree) * fs.f_frsize,
        .available = fs.f_bavail * fs.f_frsize,
    };
}

fn sysctl(comptime T: type, key: [:0]const u8) ?T {
    var value: T = undefined;
    var len: usize = @sizeOf(T);
    if (std.c.sysctlbyname(key, &value, &len, null, 0) != 0 or len != @sizeOf(T)) return null;
    return value;
}

fn sysctlString(allocator: Allocator, key: [:0]const u8, fallback: []const u8) ![]const u8 {
    var buf: [256]u8 = undefined;
    var len: usize = buf.len;
    if (std.c.sysctlbyname(key, &buf, &len, null, 0) != 0 or len == 0) return fallback;
    return allocator.dupe(u8, std.mem.sliceTo(buf[0..len], 0));
}

// mach/host_info.h pulls in Mach IPC bitfields that Zig cannot translate.
const HOST_VM_INFO = 2;
const HOST_CPU_LOAD_INFO = 3;
extern "c" var vm_kernel_page_size: usize;
extern "c" fn host_statistics(host: std.c.mach_port_t, flavor: c_int, info: *anyopaque, count: *u32) c_int;

const CpuSample = [c.CPU_STATE_MAX]u32;

fn cpuSample(host: std.c.mach_port_t) ?CpuSample {
    var sample: CpuSample = undefined;
    var count: u32 = sample.len;
    if (host_statistics(host, HOST_CPU_LOAD_INFO, &sample, &count) != 0) return null;
    return sample;
}

fn cpuUsage(before: ?CpuSample, after: ?CpuSample) f64 {
    var total: u64 = 0;
    var busy: u64 = 0;
    for (before orelse return 0, after orelse return 0, 0..) |a, b, i| {
        const delta = b -% a;
        total += delta;
        if (i != c.CPU_STATE_IDLE) busy += delta;
    }
    if (total == 0) return 0;
    return 100.0 * @as(f64, @floatFromInt(busy)) / @as(f64, @floatFromInt(total));
}

fn availableMemory(host: std.c.mach_port_t) u64 {
    var pages: c.vm_statistics_data_t = undefined;
    var count: u32 = @sizeOf(@TypeOf(pages)) / @sizeOf(u32);
    if (host_statistics(host, HOST_VM_INFO, &pages, &count) != 0) return 0;
    // Under Rosetta the process page size differs from the kernel page size.
    return (@as(u64, pages.free_count) + pages.inactive_count) * vm_kernel_page_size;
}

pub fn getSystemInfo(allocator: Allocator, io: Io) !SystemInfo {
    const host = std.c.mach_host_self();
    defer _ = std.c.mach_port_deallocate(std.c.mach_task_self(), host);
    const before = cpuSample(host);
    const version = try sysctlString(allocator, "kern.osproductversion", "");
    const swap = sysctl(c.struct_xsw_usage, "vm.swapusage") orelse c.struct_xsw_usage{};
    var load: [3]f64 = @splat(0);
    _ = c.getloadavg(&load, load.len);

    var filesystems: std.ArrayList(FilesystemInfo) = .empty;
    if (diskUsage(allocator, io, "/")) |disk| {
        try filesystems.append(allocator, .{
            .mount_point = "/",
            .fs_type = "",
            .total = disk.total,
            .used = disk.used,
            .available = disk.available,
        });
    }

    const processes = try readProcesses(allocator, io);
    const interfaces = try readInterfaces(allocator, io);
    const services = readServices(allocator, io);
    const packages = countHomebrewPackages(io);
    io.sleep(.fromMilliseconds(100), .awake) catch {};
    return .{
        .cpu_model = try sysctlString(allocator, "machdep.cpu.brand_string", "Unknown"),
        .cpu_cores = sysctl(u32, "hw.ncpu") orelse 0,
        .cpu_usage_percent = cpuUsage(before, cpuSample(host)),
        .load_avg = load,
        .mem_total = sysctl(u64, "hw.memsize") orelse 0,
        .mem_available = availableMemory(host),
        .swap_total = swap.xsu_total,
        .swap_free = swap.xsu_avail,
        .uptime_seconds = @intCast(Io.Timestamp.now(io, .boot).toSeconds()),
        .os_version = if (version.len > 0) try std.fmt.allocPrint(allocator, "macOS {s}", .{version}) else name,
        .filesystems = filesystems.items,
        .interfaces = interfaces,
        .top_processes = processes,
        .service_count = services,
        .service_manager = "launchd",
        .package_count = packages,
        .package_manager = "Homebrew",
    };
}

fn readProcesses(allocator: Allocator, io: Io) ![]const ProcessInfo {
    const output = runCommand(allocator, io, &.{ "/bin/ps", "-Am", "-o", "pid=,rss=,comm=" }) catch return &.{};
    defer allocator.free(output);
    var processes: std.ArrayList(ProcessInfo) = .empty;
    var lines = std.mem.tokenizeScalar(u8, output, '\n');
    while (lines.next()) |line| {
        var fields = std.mem.tokenizeAny(u8, line, " \t");
        const pid = std.fmt.parseInt(u32, fields.next() orelse continue, 10) catch continue;
        const rss = std.fmt.parseInt(u64, fields.next() orelse continue, 10) catch continue;
        const proc_name = std.fs.path.basename(fields.rest());
        if (proc_name.len == 0) continue;
        try processes.append(allocator, .{
            .pid = pid,
            .proc_name = try allocator.dupe(u8, proc_name),
            .mem_rss = rss * 1024,
        });
        if (processes.items.len == 5) break;
    }
    return processes.items;
}

fn readInterfaces(allocator: Allocator, io: Io) ![]const NetworkInfo {
    const output = runCommand(allocator, io, &.{ "/usr/sbin/netstat", "-ibn" }) catch return &.{};
    defer allocator.free(output);
    return parseInterfaces(allocator, output);
}

fn parseInterfaces(allocator: Allocator, output: []const u8) ![]const NetworkInfo {
    var interfaces: std.ArrayList(NetworkInfo) = .empty;
    var lines = std.mem.tokenizeScalar(u8, output, '\n');
    while (lines.next()) |line| {
        var fields = std.mem.tokenizeAny(u8, line, " \t");
        const iface = fields.next() orelse continue;
        if (std.mem.eql(u8, iface, "lo0") or std.mem.endsWith(u8, iface, "*")) continue;
        _ = fields.next() orelse continue; // MTU
        if (!std.mem.startsWith(u8, fields.next() orelse continue, "<Link#")) continue;
        // Link address is optional and precedes the seven counter columns.
        var columns: [8][]const u8 = undefined;
        var n: usize = 0;
        while (n < columns.len) : (n += 1) columns[n] = fields.next() orelse break;
        if (n < 7 or fields.next() != null) continue;
        const counters = columns[n - 7 .. n];
        const rx = std.fmt.parseInt(u64, counters[2], 10) catch continue;
        const tx = std.fmt.parseInt(u64, counters[5], 10) catch continue;
        if (rx == 0 and tx == 0) continue;
        try interfaces.append(allocator, .{ .iface_name = try allocator.dupe(u8, iface), .rx_bytes = rx, .tx_bytes = tx });
    }
    return interfaces.items;
}

fn readServices(allocator: Allocator, io: Io) u32 {
    const output = runCommand(allocator, io, &.{ "/bin/launchctl", "list" }) catch return 0;
    defer allocator.free(output);
    var lines = std.mem.tokenizeScalar(u8, output, '\n');
    var count: u32 = 0;
    while (lines.next()) |line| {
        if (std.ascii.isDigit(line[0])) count += 1;
    }
    return count;
}

fn countHomebrewPackages(io: Io) u32 {
    var count: u32 = 0;
    for ([_][]const u8{ "/opt/homebrew/Cellar", "/opt/homebrew/Caskroom", "/usr/local/Cellar", "/usr/local/Caskroom" }) |path| {
        var dir = Io.Dir.openDirAbsolute(io, path, .{ .iterate = true }) catch continue;
        defer dir.close(io);
        var iter = dir.iterate();
        while (iter.next(io) catch null) |entry| {
            if (entry.kind == .directory and entry.name[0] != '.') count += 1;
        }
    }
    return count;
}

test "macOS skips system mounts on path boundaries" {
    try std.testing.expect(isSkipDir("/System/Volumes/Data/Users"));
    try std.testing.expect(isSkipDir("//dev/fd"));
    try std.testing.expect(isSkipDir("/Volumes"));
    try std.testing.expect(!isSkipDir("/Volumes/External"));
    try std.testing.expect(isSkipDir("/private/var/vm"));
    try std.testing.expect(!isSkipDir("/Users/developer"));
    try std.testing.expect(!isSkipDir("/development"));
    try std.testing.expect(!isSkipDir("/Systematic"));
}

test "macOS CPU usage excludes idle ticks and handles counter wrap" {
    try std.testing.expectEqual(0.0, cpuUsage(null, null));
    try std.testing.expectEqual(0.0, cpuUsage(.{ 0, 0, 0, 0 }, .{ 0, 0, 0, 0 }));
    try std.testing.expectEqual(25.0, cpuUsage(.{ 0xffffffff, 1, 3, 0 }, .{ 0, 2, 9, 0 }));
}

test "macOS network totals use only active link rows, even without an address" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const interfaces = try parseInterfaces(arena.allocator(),
        \\Name Mtu Network Address Ipkts Ierrs Ibytes Opkts Oerrs Obytes Coll
        \\lo0 16384 <Link#1> 1 0 100 2 0 200 0
        \\en0 1500 <Link#3> 01:02:03:04:05:06 3 0 5000000000 4 0 600 0
        \\en0 1500 192.0.2 192.0.2.1 3 - 50 4 - 60 -
        \\utun0 1400 <Link#4> 1 0 300 2 0 400 0
        \\en1* 1500 <Link#5> 1 0 1 2 0 2 0
    );
    try std.testing.expectEqual(2, interfaces.len);
    try std.testing.expectEqualStrings("en0", interfaces[0].iface_name);
    try std.testing.expectEqual(5000000000, interfaces[0].rx_bytes);
    try std.testing.expectEqual(400, interfaces[1].tx_bytes);
}
