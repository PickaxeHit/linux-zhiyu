const std = @import("std");
const linux = std.os.linux;

extern "c" fn getenv(name: [*:0]const u8) ?[*:0]const u8;

pub const FpsMode = enum(u8) {
    auto = 0, // Rear: dynamic 60<->30fps; Front: 30fps
    fps30 = 1,
    fps60 = 2,
};

pub const CamConfig = struct {
    width: u32 = 1280,
    height: u32 = 720,
    auto_size: bool = false,
    fps_mode: FpsMode = .auto,
};

pub const UserConfig = struct {
    rear: CamConfig = .{ .width = 1280, .height = 720, .auto_size = false, .fps_mode = .auto },
    front: CamConfig = .{ .width = 1280, .height = 720, .auto_size = false, .fps_mode = .fps30 },
};

fn trimAscii(s: []const u8) []const u8 {
    var a: usize = 0;
    var b: usize = s.len;
    while (a < b and (s[a] == ' ' or s[a] == '\t' or s[a] == '\r' or s[a] == '\n')) : (a += 1) {}
    while (b > a and (s[b - 1] == ' ' or s[b - 1] == '\t' or s[b - 1] == '\r' or s[b - 1] == '\n')) : (b -= 1) {}
    return s[a..b];
}

fn eqIgnoreCase(a: []const u8, b: []const u8) bool {
    if (a.len != b.len) return false;
    for (a, b) |ca, cb| {
        const la: u8 = if (ca >= 'A' and ca <= 'Z') ca + 32 else ca;
        const lb: u8 = if (cb >= 'A' and cb <= 'Z') cb + 32 else cb;
        if (la != lb) return false;
    }
    return true;
}

fn parseUint(s: []const u8) ?u32 {
    if (s.len == 0) return null;
    var v: u32 = 0;
    for (s) |c| {
        if (c < '0' or c > '9') return null;
        const d: u32 = c - '0';
        if (v > 400000) return null;
        v = v * 10 + d;
    }
    return v;
}

fn applySize(cam: *CamConfig, raw: []const u8) void {
    const val = trimAscii(raw);
    if (val.len == 0) return;
    if (eqIgnoreCase(val, "auto")) {
        cam.auto_size = true;
        cam.width = 1280;
        cam.height = 720;
        return;
    }
    if (eqIgnoreCase(val, "1080p") or eqIgnoreCase(val, "fhd")) {
        cam.auto_size = false;
        cam.width = 1920;
        cam.height = 1080;
        return;
    }
    if (eqIgnoreCase(val, "720p") or eqIgnoreCase(val, "hd")) {
        cam.auto_size = false;
        cam.width = 1280;
        cam.height = 720;
        return;
    }
    if (eqIgnoreCase(val, "540p")) {
        cam.auto_size = false;
        cam.width = 960;
        cam.height = 540;
        return;
    }
    if (eqIgnoreCase(val, "480p") or eqIgnoreCase(val, "vga")) {
        cam.auto_size = false;
        cam.width = 640;
        cam.height = 480;
        return;
    }
    var sep: ?usize = null;
    for (val, 0..) |c, i| {
        if (c == 'x' or c == 'X') {
            sep = i;
            break;
        }
    }
    if (sep) |idx| {
        const w = parseUint(val[0..idx]) orelse return;
        const h = parseUint(val[idx + 1 ..]) orelse return;
        if (w >= 320 and w <= 3264 and h >= 240 and h <= 2448) {
            cam.auto_size = false;
            cam.width = w & ~@as(u32, 1);
            cam.height = h & ~@as(u32, 1);
        }
    }
}

fn applyFps(cam: *CamConfig, raw: []const u8) void {
    const val = trimAscii(raw);
    if (val.len == 0) return;
    if (eqIgnoreCase(val, "auto")) {
        cam.fps_mode = .auto;
    } else if (eqIgnoreCase(val, "60") or eqIgnoreCase(val, "60fps")) {
        cam.fps_mode = .fps60;
    } else if (eqIgnoreCase(val, "30") or eqIgnoreCase(val, "30fps")) {
        cam.fps_mode = .fps30;
    }
}

fn parseConfFile(cfg: *UserConfig, path: [*:0]const u8) void {
    const fd_rc = linux.openat(linux.AT.FDCWD, path, .{ .ACCMODE = .RDONLY, .CLOEXEC = true }, 0);
    const fd_s: isize = @bitCast(fd_rc);
    if (fd_s < 0) return;
    const fd: i32 = @intCast(fd_s);
    defer _ = linux.close(fd);

    var buf: [4096]u8 = undefined;
    const n_rc = linux.read(fd, &buf, buf.len);
    const n_s: isize = @bitCast(n_rc);
    if (n_s <= 0) return;
    const content = buf[0..@intCast(n_s)];

    var start: usize = 0;
    while (start < content.len) {
        var end = start;
        while (end < content.len and content[end] != '\n') : (end += 1) {}
        var line = trimAscii(content[start..end]);
        start = if (end < content.len) end + 1 else content.len;

        for (line, 0..) |c, i| {
            if (c == '#') {
                line = trimAscii(line[0..i]);
                break;
            }
        }
        if (line.len == 0) continue;

        var eq_pos: ?usize = null;
        for (line, 0..) |c, i| {
            if (c == '=') {
                eq_pos = i;
                break;
            }
        }
        const eq = eq_pos orelse continue;
        const key = trimAscii(line[0..eq]);
        const val = trimAscii(line[eq + 1 ..]);

        if (eqIgnoreCase(key, "size")) {
            applySize(&cfg.rear, val);
            applySize(&cfg.front, val);
        } else if (eqIgnoreCase(key, "fps")) {
            applyFps(&cfg.rear, val);
            applyFps(&cfg.front, val);
        } else if (eqIgnoreCase(key, "rear_size")) {
            applySize(&cfg.rear, val);
        } else if (eqIgnoreCase(key, "rear_fps")) {
            applyFps(&cfg.rear, val);
        } else if (eqIgnoreCase(key, "front_size")) {
            applySize(&cfg.front, val);
        } else if (eqIgnoreCase(key, "front_fps")) {
            applyFps(&cfg.front, val);
        }
    }
}

fn cstrSlice(p: ?[*:0]const u8) ?[]const u8 {
    const ptr = p orelse return null;
    return std.mem.span(ptr);
}

pub fn load() UserConfig {
    var cfg: UserConfig = .{};

    parseConfFile(&cfg, "/etc/zhiyu-camread.conf");

    var path_buf: [512]u8 = undefined;
    if (cstrSlice(getenv("XDG_CONFIG_HOME"))) |xdg| {
        if (xdg.len > 0 and xdg.len + 24 < path_buf.len) {
            if (std.fmt.bufPrint(path_buf[0 .. path_buf.len - 1], "{s}/zhiyu-camread.conf", .{xdg})) |p| {
                path_buf[p.len] = 0;
                parseConfFile(&cfg, @ptrCast(&path_buf));
            } else |_| {}
        }
    } else if (cstrSlice(getenv("HOME"))) |home| {
        if (home.len > 0 and home.len + 32 < path_buf.len) {
            if (std.fmt.bufPrint(path_buf[0 .. path_buf.len - 1], "{s}/.config/zhiyu-camread.conf", .{home})) |p| {
                path_buf[p.len] = 0;
                parseConfFile(&cfg, @ptrCast(&path_buf));
            } else |_| {}
        }
    }

    if (cstrSlice(getenv("ZHIYU_CAM_SIZE"))) |v| {
        applySize(&cfg.rear, v);
        applySize(&cfg.front, v);
    }
    if (cstrSlice(getenv("ZHIYU_CAM_FPS"))) |v| {
        applyFps(&cfg.rear, v);
        applyFps(&cfg.front, v);
    }
    if (cstrSlice(getenv("ZHIYU_CAM_REAR_SIZE"))) |v| applySize(&cfg.rear, v);
    if (cstrSlice(getenv("ZHIYU_CAM_REAR_FPS"))) |v| applyFps(&cfg.rear, v);
    if (cstrSlice(getenv("ZHIYU_CAM_FRONT_SIZE"))) |v| applySize(&cfg.front, v);
    if (cstrSlice(getenv("ZHIYU_CAM_FRONT_FPS"))) |v| applyFps(&cfg.front, v);

    // Front GC08A8 hardware VBLANK is read-only (fixed 30fps)
    cfg.front.fps_mode = .fps30;
    return cfg;
}
