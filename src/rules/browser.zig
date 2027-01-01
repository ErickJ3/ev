const macos = @import("builtin").os.tag == .macos;
const Rule = @import("../rules.zig").Rule;

pub const rules = [_]Rule{
    .{
        .name = "chrome-cache",
        .description = "Google Chrome browser cache",
        .category = .browser,
        .risk = .safe,
        .detection = .{ .path_prefix = if (macos) "~/Library/Caches/Google/Chrome" else "~/.cache/google-chrome" },
    },
    .{
        .name = "chromium-cache",
        .description = "Chromium browser cache",
        .category = .browser,
        .risk = .safe,
        .detection = .{ .path_prefix = if (macos) "~/Library/Caches/Chromium" else "~/.cache/chromium" },
    },
    .{
        .name = "firefox-cache",
        .description = "Firefox browser cache",
        .category = .browser,
        .risk = .safe,
        .detection = .{ .path_prefix = if (macos) "~/Library/Caches/Firefox" else "~/.cache/mozilla/firefox" },
    },
    .{
        .name = "brave-cache",
        .description = "Brave browser cache",
        .category = .browser,
        .risk = .safe,
        .detection = .{ .path_prefix = if (macos) "~/Library/Caches/BraveSoftware/Brave-Browser" else "~/.cache/BraveSoftware" },
    },
} ++ (if (macos) [_]Rule{
    .{
        .name = "safari-cache",
        .description = "Safari browser cache",
        .category = .browser,
        .risk = .safe,
        .detection = .{ .path_prefix = "~/Library/Containers/com.apple.Safari/Data/Library/Caches/com.apple.Safari" },
    },
} else [_]Rule{});
