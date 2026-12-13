const std = @import("std");
const linux = std.os.linux;
const cfg_mod = @import("config.zig");

const V4l2Control = extern struct {
    id: u32,
    value: i32,
};

const V4l2ExtControl = extern struct {
    id: u32 align(1),
    size: u32 align(1),
    reserved2: u32 align(1),
    ptr: ?*anyopaque align(1),
};

const V4l2ExtControls = extern struct {
    which: u32,
    count: u32,
    error_idx: u32,
    request_fd: i32,
    reserved: [1]u32,
    controls: ?*V4l2ExtControl,
};

const V4l2QueryCtrl = extern struct {
    id: u32,
    type: u32,
    name: [32]u8,
    minimum: i32,
    maximum: i32,
    step: i32,
    default_value: i32,
    flags: u32,
    reserved: [2]u32,
};

comptime {
    if (@sizeOf(V4l2Control) != 8) @compileError("V4l2Control size mismatch");
    if (@sizeOf(V4l2ExtControl) != 20) @compileError("V4l2ExtControl size mismatch");
    if (@sizeOf(V4l2ExtControls) != 32) @compileError("V4l2ExtControls size mismatch");
    if (@sizeOf(V4l2QueryCtrl) != 68) @compileError("V4l2QueryCtrl size mismatch");
}

const VIDIOC_G_CTRL: c_ulong = 0xC008561B;
const VIDIOC_S_CTRL: c_ulong = 0xC008561C;
const VIDIOC_QUERYCTRL: c_ulong = 0xC0445624;
const VIDIOC_G_EXT_CTRLS: c_ulong = 0xC0205647;
const VIDIOC_S_EXT_CTRLS: c_ulong = 0xC0205648;

const CID_CC131_MATRIX: u32 = 0x00981900;
const CID_GLUT160_LUT: u32 = 0x00981901;
const CID_GLUT160_ENABLE: u32 = 0x00981902;
const CID_LSC502_ENABLE: u32 = 0x00981903;
const CID_LSC502_MESH: u32 = 0x00981904;
const CID_AE_BG_STATS: u32 = 0x00981905;
const CID_ABF451_STRENGTH: u32 = 0x00981906;
const CID_WB141_GAINS: u32 = 0x00981907;
const CID_CAF_STATS: u32 = 0x00981908;

const CID_EXPOSURE: u32 = 0x00980911;
const CID_VBLANK: u32 = 0x009E0901;
const CID_ANALOGUE_GAIN: u32 = 0x009E0903;
const CID_FOCUS_ABS: u32 = 0x009A090A;

fn sysOpenRdwr(path: [*:0]const u8) c_int {
    const rc = linux.open(path, .{ .ACCMODE = .RDWR }, 0);
    const signed: isize = @bitCast(rc);
    if (signed < 0) return -1;
    return @intCast(signed);
}

fn sysClose(fd: c_int) void {
    if (fd >= 0) _ = linux.close(fd);
}

fn sysIoctl(fd: c_int, req: c_ulong, arg: usize) bool {
    const rc = linux.syscall3(.ioctl, @bitCast(@as(isize, fd)), req, arg);
    const signed: isize = @bitCast(rc);
    return signed >= 0;
}

fn monotonicMs() u64 {
    var ts: linux.timespec = undefined;
    _ = linux.clock_gettime(.MONOTONIC, &ts);
    return @as(u64, @intCast(ts.sec)) * 1000 + @as(u64, @intCast(@divTrunc(ts.nsec, 1_000_000)));
}

fn getCtrl(fd: c_int, cid: u32) ?i32 {
    var ctrl = V4l2Control{ .id = cid, .value = 0 };
    if (!sysIoctl(fd, VIDIOC_G_CTRL, @intFromPtr(&ctrl))) return null;
    return ctrl.value;
}

fn setCtrl(fd: c_int, cid: u32, val: i32) bool {
    var ctrl = V4l2Control{ .id = cid, .value = val };
    return sysIoctl(fd, VIDIOC_S_CTRL, @intFromPtr(&ctrl));
}

const CtrlRange = struct { min: i32, max: i32 };

fn queryCtrlRange(fd: c_int, cid: u32) ?CtrlRange {
    var qc = std.mem.zeroes(V4l2QueryCtrl);
    qc.id = cid;
    if (!sysIoctl(fd, VIDIOC_QUERYCTRL, @intFromPtr(&qc))) return null;
    if (qc.maximum < qc.minimum) return null;
    return .{ .min = qc.minimum, .max = qc.maximum };
}

fn setExpGainAtomic(fd: c_int, exp: i32, gain: i32) bool {
    var items = [2]V4l2ExtControl{
        .{ .id = CID_EXPOSURE, .size = 0, .reserved2 = 0, .ptr = @ptrFromInt(@as(usize, @as(u32, @bitCast(exp)))) },
        .{ .id = CID_ANALOGUE_GAIN, .size = 0, .reserved2 = 0, .ptr = @ptrFromInt(@as(usize, @as(u32, @bitCast(gain)))) },
    };
    var ctrls = V4l2ExtControls{
        .which = 0,
        .count = 2,
        .error_idx = 0,
        .request_fd = 0,
        .reserved = .{0},
        .controls = &items[0],
    };
    if (sysIoctl(fd, VIDIOC_S_EXT_CTRLS, @intFromPtr(&ctrls))) return true;
    const ok1 = setCtrl(fd, CID_EXPOSURE, exp);
    const ok2 = setCtrl(fd, CID_ANALOGUE_GAIN, gain);
    return ok1 or ok2;
}

fn getExtU32(fd: c_int, cid: u32, buf: []u32) bool {
    var ctrl = V4l2ExtControl{
        .id = cid,
        .size = @intCast(buf.len * @sizeOf(u32)),
        .reserved2 = 0,
        .ptr = @ptrCast(buf.ptr),
    };
    var ctrls = V4l2ExtControls{
        .which = cid & 0xFFFF0000,
        .count = 1,
        .error_idx = 0,
        .request_fd = 0,
        .reserved = .{0},
        .controls = &ctrl,
    };
    return sysIoctl(fd, VIDIOC_G_EXT_CTRLS, @intFromPtr(&ctrls));
}

fn setExtU32(fd: c_int, cid: u32, buf: []const u32) bool {
    var ctrl = V4l2ExtControl{
        .id = cid,
        .size = @intCast(buf.len * @sizeOf(u32)),
        .reserved2 = 0,
        .ptr = @constCast(@ptrCast(buf.ptr)),
    };
    var ctrls = V4l2ExtControls{
        .which = cid & 0xFFFF0000,
        .count = 1,
        .error_idx = 0,
        .request_fd = 0,
        .reserved = .{0},
        .controls = &ctrl,
    };
    return sysIoctl(fd, VIDIOC_S_EXT_CTRLS, @intFromPtr(&ctrls));
}

fn setExtU16(fd: c_int, cid: u32, buf: []const u16) bool {
    var ctrl = V4l2ExtControl{
        .id = cid,
        .size = @intCast(buf.len * @sizeOf(u16)),
        .reserved2 = 0,
        .ptr = @constCast(@ptrCast(buf.ptr)),
    };
    var ctrls = V4l2ExtControls{
        .which = cid & 0xFFFF0000,
        .count = 1,
        .error_idx = 0,
        .request_fd = 0,
        .reserved = .{0},
        .controls = &ctrl,
    };
    return sysIoctl(fd, VIDIOC_S_EXT_CTRLS, @intFromPtr(&ctrls));
}

fn programLsc502(vfe_fd: c_int, is_gc08a8: bool, swap_rb: bool) void {
    const kLscW: usize = 17;
    const kLscH: usize = 13;
    const kLscNodes: usize = kLscW * kLscH;
    const kBoostR: f64 = if (is_gc08a8) 0.24 else 0.26;
    const kBoostG: f64 = if (is_gc08a8) 0.20 else 0.22;
    const kBoostB: f64 = if (is_gc08a8) 0.22 else 0.24;
    const cx: f64 = @as(f64, @floatFromInt(kLscW - 1)) * 0.5;
    const cy: f64 = @as(f64, @floatFromInt(kLscH - 1)) * 0.5;

    var mesh: [4 * kLscNodes]u16 = undefined;
    for (0..kLscH) |y| {
        for (0..kLscW) |x| {
            const dx = (@as(f64, @floatFromInt(x)) - cx) / cx;
            const dy = (@as(f64, @floatFromInt(y)) - cy) / cy;
            const r2 = @min(1.0, (dx * dx + dy * dy) * 0.5);
            const gr: u16 = @intFromFloat(std.math.clamp(@round(1024.0 * (1.0 + kBoostR * r2)), 1024.0, 16383.0));
            const gg: u16 = @intFromFloat(std.math.clamp(@round(1024.0 * (1.0 + kBoostG * r2)), 1024.0, 16383.0));
            const gb: u16 = @intFromFloat(std.math.clamp(@round(1024.0 * (1.0 + kBoostB * r2)), 1024.0, 16383.0));
            const idx = y * kLscW + x;
            mesh[0 * kLscNodes + idx] = if (swap_rb) gb else gr;
            mesh[1 * kLscNodes + idx] = gg;
            mesh[2 * kLscNodes + idx] = gg;
            mesh[3 * kLscNodes + idx] = if (swap_rb) gr else gb;
        }
    }
    _ = setExtU16(vfe_fd, CID_LSC502_MESH, &mesh);
    _ = setCtrl(vfe_fd, CID_LSC502_ENABLE, 1);
}

fn s12(v: f64) u32 {
    const rounded: i32 = @intFromFloat(std.math.clamp(@round(v), -2048.0, 2047.0));
    return @as(u32, @bitCast(rounded)) & 0xFFF;
}

fn programCc131(vfe_fd: c_int, r_gain: f64, b_gain: f64, gain_x: f64, is_gc08a8: bool) void {
    // 1:1 match to libcamera Ife980Isp::programCc131 (sensor-specific CCM + WB in CC131)
    const ccm_ov13b10 = [3][3]f64{
        .{ 1.45, -0.30, -0.15 },
        .{ -0.25, 1.40, -0.15 },
        .{ -0.15, -0.30, 1.45 },
    };
    const ccm_gc08a8 = [3][3]f64{
        .{ 1.35, -0.22, -0.13 },
        .{ -0.20, 1.32, -0.12 },
        .{ -0.12, -0.24, 1.36 },
    };
    const ccm_calm = [3][3]f64{
        .{ 1.16, -0.08, -0.08 },
        .{ -0.06, 1.14, -0.08 },
        .{ -0.06, -0.09, 1.15 },
    };
    const base = if (is_gc08a8) ccm_gc08a8 else ccm_ov13b10;
    const t = std.math.clamp((gain_x - 4.0) / 10.0, 0.0, 0.85);
    const wb = [3]f64{ r_gain, 1.0, b_gain };

    var m: [3][3]f64 = undefined;
    for (0..3) |r| {
        for (0..3) |col| {
            const ccm_rc = base[r][col] * (1.0 - t) + ccm_calm[r][col] * t;
            m[r][col] = ccm_rc * wb[col] * 256.0;
        }
    }

    const order = [3]usize{ 1, 2, 0 };
    var words = std.mem.zeroes([10]u32);
    for (0..3) |col_idx| {
        const in_ch = order[col_idx];
        const cg = s12(m[1][in_ch]);
        const cb = s12(m[2][in_ch]);
        const cr = s12(m[0][in_ch]);
        words[col_idx * 2 + 0] = cg | (cb << 16);
        words[col_idx * 2 + 1] = cr;
    }
    words[9] = 1;
    _ = setExtU32(vfe_fd, CID_CC131_MATRIX, &words);
}

fn programGlut160(vfe_fd: c_int, shadow_lift: f64, contrast: f64) void {
    // Exact match to libcamera Ife980Isp::programGlut160:
    // linear-space HDR tone roll-off -> gamma 1/2.2 -> S-curve contrast (65 knot points)
    var pts: [65]i32 = undefined;
    for (0..65) |i| {
        const x = @as(f64, @floatFromInt(i)) / 64.0;
        const x_hdr = (x * (1.0 + shadow_lift)) / (1.0 + shadow_lift * x);
        var y = std.math.pow(f64, std.math.clamp(x_hdr, 0.0, 1.0), 1.0 / 2.2);
        if (contrast > 0.001) {
            const s = y * y * (3.0 - 2.0 * y);
            y = y * (1.0 - contrast) + s * contrast;
        }
        pts[i] = @intFromFloat(std.math.clamp(@round(y * 1023.0), 0.0, 1023.0));
    }

    var lut: [3 * 64]u32 = undefined;
    for (0..64) |i| {
        const base: u32 = @intCast(pts[i]);
        const delta: i32 = pts[i + 1] - pts[i];
        const packed_val: u32 = ((@as(u32, @bitCast(delta)) & 0x3FF) << 10) | (base & 0x3FF);
        lut[0 * 64 + i] = packed_val;
        lut[1 * 64 + i] = packed_val;
        lut[2 * 64 + i] = packed_val;
    }
    _ = setExtU32(vfe_fd, CID_GLUT160_LUT, &lut);
    _ = setCtrl(vfe_fd, CID_GLUT160_ENABLE, 1);
}

fn updateAbf(vfe_fd: c_int, gain_x: f64, last_abf: *i32) void {
    const abf: i32 = @intFromFloat(std.math.clamp(@round(14.0 + 4.5 * gain_x), 16.0, 80.0));
    if (last_abf.* < 0 or @abs(abf - last_abf.*) >= 4) {
        _ = setCtrl(vfe_fd, CID_ABF451_STRENGTH, abf);
        last_abf.* = abf;
    }
}

const AeBgResult = struct {
    y_mean: f64,
    sat_frac: f64,
    r_sum: f64,
    g_sum: f64,
    b_sum: f64,
    awb_w: f64,
    cell_ys: [256]f64,
    cell_y_count: usize,
};

fn measureAeBg(vfe_fd: c_int, ae_weights: *const [256]f64, stats_buf: *[256 * 20]u32, swap_rb: bool) ?AeBgResult {
    if (!getExtU32(vfe_fd, CID_AE_BG_STATS, stats_buf)) return null;

    var w_y_sum: f64 = 0.0;
    var w_total: f64 = 0.0;
    var r_sum: f64 = 0.0;
    var g_sum: f64 = 0.0;
    var b_sum: f64 = 0.0;
    var awb_w: f64 = 0.0;
    var total_pix: u64 = 0;
    var sat_pix: u64 = 0;
    var cell_ys: [256]f64 = undefined;
    var cell_y_count: usize = 0;

    for (0..256) |cell| {
        const b = cell * 20;
        const c14 = stats_buf[b + 14];
        const c15 = stats_buf[b + 15];
        const c16 = stats_buf[b + 16];
        const c17 = stats_buf[b + 17];
        const c18 = stats_buf[b + 18];
        const c19 = stats_buf[b + 19];

        const cnt_r = if (c14 != 0) c14 else (stats_buf[b + 1] >> 16);
        const cnt_gr = if (c15 != 0) c15 else (stats_buf[b + 3] >> 16);
        const cnt_gb = if (c16 != 0) c16 else (stats_buf[b + 5] >> 16);
        const cnt_b = if (c17 != 0) c17 else (stats_buf[b + 7] >> 16);
        const cnt_y = if (c18 != 0) c18 else (stats_buf[b + 9] >> 16);
        const sat_y = if (c18 != 0) c19 else (stats_buf[b + 9] & 0xFFFF);

        if (cnt_y == 0) continue;

        const y_cell = @as(f64, @floatFromInt(stats_buf[b + 8])) / @as(f64, @floatFromInt(cnt_y));
        cell_ys[cell_y_count] = y_cell;
        cell_y_count += 1;

        const w = ae_weights[cell];
        w_y_sum += y_cell * w;
        w_total += w;
        sat_pix += sat_y;
        total_pix += cnt_y;

        if (cnt_r > 0 and cnt_gr > 0 and cnt_gb > 0 and cnt_b > 0 and
            y_cell > 40.0 and y_cell < 12000.0 and sat_y * 10 < cnt_y)
        {
            var r_c = @as(f64, @floatFromInt(stats_buf[b + 0])) / @as(f64, @floatFromInt(cnt_r));
            const g_c = 0.5 * (
                @as(f64, @floatFromInt(stats_buf[b + 2])) / @as(f64, @floatFromInt(cnt_gr)) +
                @as(f64, @floatFromInt(stats_buf[b + 4])) / @as(f64, @floatFromInt(cnt_gb))
            );
            var b_c = @as(f64, @floatFromInt(stats_buf[b + 6])) / @as(f64, @floatFromInt(cnt_b));
            if (swap_rb) {
                const tmp = r_c;
                r_c = b_c;
                b_c = tmp;
            }
            r_sum += r_c;
            g_sum += g_c;
            b_sum += b_c;
            awb_w += 1.0;
        }
    }

    if (w_total <= 0.0 or total_pix == 0) return null;

    return .{
        .y_mean = @max(1.0, w_y_sum / w_total),
        .sat_frac = @as(f64, @floatFromInt(sat_pix)) / @as(f64, @floatFromInt(total_pix)),
        .r_sum = r_sum,
        .g_sum = g_sum,
        .b_sum = b_sum,
        .awb_w = awb_w,
        .cell_ys = cell_ys,
        .cell_y_count = cell_y_count,
    };
}

const CAF_WEIGHTS = [12]f64{
    0.25, 1.0, 1.0, 0.25,
    1.0,  4.0, 4.0, 1.0,
    0.25, 1.0, 1.0, 0.25,
};

const CafResult = struct {
    fom: f64 = 0.0,
    valid: bool = false,
};

fn measureHwCaf(vfe_fd: c_int, caf_buf: *[12 * 24]u32) CafResult {
    if (!getExtU32(vfe_fd, CID_CAF_STATS, caf_buf)) return .{};

    var w_fv_norm: f64 = 0.0;
    var w_tot: f64 = 0.0;
    var raw_fv_tot: u64 = 0;

    for (0..12) |cell| {
        const b = cell * 24;
        const y_sum = caf_buf[b + 0];
        const cnt = caf_buf[b + 1] >> 7;
        const fv: u64 = @as(u64, caf_buf[b + 2]) +
            @as(u64, caf_buf[b + 6]) +
            @as(u64, caf_buf[b + 14]) +
            @as(u64, caf_buf[b + 18]);
        if (cnt == 0 or y_sum < 1024) continue;
        const w = CAF_WEIGHTS[cell];
        w_fv_norm += (@as(f64, @floatFromInt(fv)) / @as(f64, @floatFromInt(y_sum))) * w;
        w_tot += w;
        raw_fv_tot += fv;
    }

    if (w_tot <= 0.0 or raw_fv_tot == 0) return .{};
    return .{ .fom = (w_fv_norm / w_tot) * 100000.0, .valid = true };
}

fn measureSwCaf(y_ptr: ?[*]const u8, w: u32, h: u32, bpl: u32) CafResult {
    // 1:1 match to libcamera Ife980Isp::measureContrast
    const yp = y_ptr orelse return .{};
    if (w < 64 or h < 64 or bpl < w) return .{};
    const x0: u32 = @max(@as(u32, 4), (w * 30) / 100);
    const x1: u32 = @min(w - 4, (w * 70) / 100);
    const y0: u32 = @max(@as(u32, 4), (h * 30) / 100);
    const y1: u32 = @min(h - 4, (h * 70) / 100);
    var grad_sum: u64 = 0;
    var y_sum: u64 = 0;
    var count: u64 = 0;
    var y: u32 = y0;
    while (y < y1) : (y += 4) {
        const row = y * bpl;
        const row_u = (y - 2) * bpl;
        const row_d = (y + 2) * bpl;
        var x: u32 = x0;
        while (x < x1) : (x += 4) {
            const gx: i32 = @as(i32, yp[row + x + 2]) - @as(i32, yp[row + x - 2]);
            const gy: i32 = @as(i32, yp[row_d + x]) - @as(i32, yp[row_u + x]);
            grad_sum += @intCast(gx * gx + gy * gy);
            y_sum += @intCast(yp[row + x]);
            count += 1;
        }
    }
    if (count == 0) return .{};
    const n: f64 = @floatFromInt(count);
    const mean_y = @as(f64, @floatFromInt(y_sum)) / n;
    const mean_g = @as(f64, @floatFromInt(grad_sum)) / n;
    return .{
        .fom = (mean_g / @max(mean_y * mean_y, 100.0)) * 10000.0,
        .valid = true,
    };
}

const AfState = enum { idle, hill_probe, hill_climb, coarse_scan, fine_scan, locked };
const AfSample = struct { pos: i32, fom: f64 };

const AfController = struct {
    vcm_fd: c_int = -1,
    focus_min: i32 = 0,
    focus_max: i32 = 400,
    cur_focus: i32 = 200,
    last_good_focus: i32 = 200,

    state: AfState = .idle,
    settle: i32 = 0,
    coarse_pos: i32 = 0,
    coarse_step: i32 = 30,
    fine_pos: i32 = 0,
    fine_end: i32 = 0,
    fine_step: i32 = 6,
    best_pos: i32 = 200,
    best_fom: f64 = 0.0,
    min_fom: f64 = 1e18,
    locked_fom: f64 = 0.0,
    locked_exp: i32 = 0,
    locked_gain: i32 = 0,
    locked_frame: u64 = 0,
    drop_frames: i32 = 0,
    samples: [64]AfSample = undefined,
    sample_count: usize = 0,

    probe_phase: i32 = 0,
    probe_center: i32 = 200,
    probe_fom_center: f64 = 0.0,
    probe_fom_plus: f64 = 0.0,
    hill_dir: i32 = 0,
    hill_step: i32 = 20,
    hill_prev_fom: f64 = 0.0,
    hill_prev_pos: i32 = 200,
    hill_steps_taken: i32 = 0,

    fn setFocus(self: *AfController, pos: i32) void {
        const clamped = std.math.clamp(pos, self.focus_min, self.focus_max);
        if (setCtrl(self.vcm_fd, CID_FOCUS_ABS, clamped)) {
            self.cur_focus = clamped;
        }
    }

    fn initAf(self: *AfController, force_full_scan: bool) void {
        if (self.vcm_fd < 0) return;
        self.best_fom = 0.0;
        self.min_fom = 1e18;
        self.sample_count = 0;
        self.drop_frames = 0;

        if (!force_full_scan and self.last_good_focus >= self.focus_min and self.last_good_focus <= self.focus_max) {
            self.probe_center = self.last_good_focus;
            self.best_pos = self.probe_center;
            self.probe_phase = 0;
            self.probe_fom_center = 0.0;
            self.probe_fom_plus = 0.0;
            self.state = .hill_probe;
            self.setFocus(self.probe_center);
            self.settle = 2;
        } else {
            self.coarse_step = 30;
            self.coarse_pos = self.focus_min;
            self.best_pos = self.focus_min;
            self.state = .coarse_scan;
            self.setFocus(self.coarse_pos);
            self.settle = 3;
        }
    }

    fn finishFineScan(self: *AfController, frame_count: u64, cur_exp: i32, cur_gain: i32) void {
        var final_pos = self.best_pos;
        if (self.sample_count >= 3) {
            var best_i: usize = 0;
            for (1..self.sample_count) |i| {
                if (self.samples[i].fom > self.samples[best_i].fom) best_i = i;
            }
            if (best_i > 0 and best_i + 1 < self.sample_count) {
                const y1 = self.samples[best_i - 1].fom;
                const y2 = self.samples[best_i].fom;
                const y3 = self.samples[best_i + 1].fom;
                const denom = y1 - 2.0 * y2 + y3;
                if (denom < -1e-9) {
                    const offset = std.math.clamp(0.5 * (y1 - y3) / denom, -0.5, 0.5);
                    const step = @as(f64, @floatFromInt(self.samples[best_i + 1].pos - self.samples[best_i - 1].pos)) * 0.5;
                    final_pos = @intFromFloat(@round(@as(f64, @floatFromInt(self.samples[best_i].pos)) + offset * step));
                }
            }
        }
        final_pos = std.math.clamp(final_pos, self.focus_min, self.focus_max);
        self.setFocus(final_pos);
        self.last_good_focus = final_pos;
        self.locked_fom = self.best_fom;
        self.locked_exp = cur_exp;
        self.locked_gain = cur_gain;
        self.locked_frame = frame_count;
        self.drop_frames = 0;
        self.state = .locked;
    }

    fn stepAf(self: *AfController, frame_count: u64, caf: CafResult, cur_exp: i32, cur_gain: i32) void {
        if (self.vcm_fd < 0 or self.state == .idle or !caf.valid) return;
        const fom = caf.fom;

        if (self.state == .locked) {
            if (frame_count < self.locked_frame + 18) return;
            const exp_changed = (cur_exp != self.locked_exp or cur_gain != self.locked_gain);
            if (exp_changed) {
                self.locked_fom = fom;
                self.locked_exp = cur_exp;
                self.locked_gain = cur_gain;
                self.drop_frames = 0;
                return;
            }
            if (self.locked_fom > 1e-6 and (fom < self.locked_fom * 0.72 or fom > self.locked_fom * 1.45)) {
                self.drop_frames += 1;
                if (self.drop_frames >= 6) self.initAf(false);
            } else {
                self.drop_frames = 0;
                self.locked_fom = 0.90 * self.locked_fom + 0.10 * fom;
            }
            return;
        }

        if (self.settle > 0) {
            self.settle -= 1;
            return;
        }

        if (fom > self.best_fom) {
            self.best_fom = fom;
            self.best_pos = self.cur_focus;
        }
        if (fom < self.min_fom) self.min_fom = fom;

        if (self.state == .hill_probe) {
            const k_probe_delta: i32 = 24;
            if (self.probe_phase == 0) {
                self.probe_fom_center = fom;
                self.probe_phase = 1;
                const plus_pos = @min(self.focus_max, self.probe_center + k_probe_delta);
                if (plus_pos != self.probe_center) {
                    self.setFocus(plus_pos);
                    self.settle = 2;
                    return;
                }
                self.probe_fom_plus = fom;
            }
            if (self.probe_phase == 1) {
                self.probe_fom_plus = fom;
                self.probe_phase = 2;
                const minus_pos = @max(self.focus_min, self.probe_center - k_probe_delta);
                if (minus_pos != self.probe_center) {
                    self.setFocus(minus_pos);
                    self.settle = 2;
                    return;
                }
            }
            const fom_minus = fom;
            const fom_center = self.probe_fom_center;
            const fom_plus = self.probe_fom_plus;
            const fom_max = @max(fom_center, @max(fom_plus, fom_minus));
            const fom_min = @min(fom_center, @min(fom_plus, fom_minus));

            if (fom_max < 1e-6 or (fom_max - fom_min) < fom_max * 0.03) {
                self.initAf(true);
                return;
            }
            if (fom_center >= fom_plus and fom_center >= fom_minus) {
                self.fine_step = 6;
                self.fine_pos = @max(self.focus_min, self.probe_center - 18);
                self.fine_end = @min(self.focus_max, self.probe_center + 18);
                self.best_fom = 0.0;
                self.sample_count = 0;
                self.state = .fine_scan;
                self.setFocus(self.fine_pos);
                self.settle = 2;
                return;
            }
            self.hill_dir = if (fom_plus >= fom_minus) 1 else -1;
            self.hill_step = 20;
            self.hill_steps_taken = 0;
            self.hill_prev_pos = if (self.hill_dir > 0) @min(self.focus_max, self.probe_center + k_probe_delta) else @max(self.focus_min, self.probe_center - k_probe_delta);
            self.hill_prev_fom = if (self.hill_dir > 0) fom_plus else fom_minus;
            self.state = .hill_climb;
            const next_pos = std.math.clamp(self.hill_prev_pos + self.hill_dir * self.hill_step, self.focus_min, self.focus_max);
            if (next_pos == self.hill_prev_pos) {
                self.fine_step = 6;
                self.fine_pos = @max(self.focus_min, self.best_pos - 18);
                self.fine_end = @min(self.focus_max, self.best_pos + 18);
                self.best_fom = 0.0;
                self.sample_count = 0;
                self.state = .fine_scan;
                self.setFocus(self.fine_pos);
                self.settle = 2;
                return;
            }
            self.setFocus(next_pos);
            self.settle = 2;
            return;
        }

        if (self.state == .hill_climb) {
            self.hill_steps_taken += 1;
            const at_edge = (self.cur_focus <= self.focus_min or self.cur_focus >= self.focus_max);
            if (fom < self.hill_prev_fom * 0.96 or at_edge or self.hill_steps_taken >= 14) {
                self.fine_step = 6;
                self.fine_pos = @max(self.focus_min, self.best_pos - 24);
                self.fine_end = @min(self.focus_max, self.best_pos + 24);
                self.best_fom = 0.0;
                self.sample_count = 0;
                self.state = .fine_scan;
                self.setFocus(self.fine_pos);
                self.settle = 2;
                return;
            }
            if (fom > self.hill_prev_fom * 1.12 and self.hill_step < 32) self.hill_step += 4;
            self.hill_prev_fom = fom;
            self.hill_prev_pos = self.cur_focus;
            const next_pos = std.math.clamp(self.cur_focus + self.hill_dir * self.hill_step, self.focus_min, self.focus_max);
            self.setFocus(next_pos);
            self.settle = 2;
            return;
        }

        if (self.state == .coarse_scan) {
            self.coarse_pos += self.coarse_step;
            if (self.coarse_pos > self.focus_max) {
                if (self.best_fom <= 1e-6 or (self.best_fom - self.min_fom) < self.best_fom * 0.05) {
                    const fallback = if (self.last_good_focus >= self.focus_min and self.last_good_focus <= self.focus_max) self.last_good_focus else 200;
                    self.setFocus(fallback);
                    self.locked_fom = fom;
                    self.locked_exp = cur_exp;
                    self.locked_gain = cur_gain;
                    self.locked_frame = frame_count;
                    self.state = .locked;
                    return;
                }
                self.fine_step = 6;
                self.fine_pos = @max(self.focus_min, self.best_pos - self.coarse_step);
                self.fine_end = @min(self.focus_max, self.best_pos + self.coarse_step);
                self.best_fom = 0.0;
                self.sample_count = 0;
                self.state = .fine_scan;
                self.setFocus(self.fine_pos);
                self.settle = 2;
                return;
            }
            self.setFocus(self.coarse_pos);
            self.settle = 2;
            return;
        }

        if (self.state == .fine_scan) {
            if (self.sample_count < self.samples.len) {
                self.samples[self.sample_count] = .{ .pos = self.cur_focus, .fom = fom };
                self.sample_count += 1;
            }
            self.fine_pos += self.fine_step;
            if (self.fine_pos > self.fine_end) {
                self.finishFineScan(frame_count, cur_exp, cur_gain);
                return;
            }
            self.setFocus(self.fine_pos);
            self.settle = 2;
        }
    }
};

fn sortF64(slice: []f64) void {
    var i: usize = 1;
    while (i < slice.len) : (i += 1) {
        const key = slice[i];
        var j: usize = i;
        while (j > 0 and slice[j - 1] > key) : (j -= 1) {
            slice[j] = slice[j - 1];
        }
        slice[j] = key;
    }
}

pub const Cam3a = struct {
    active: bool = false,
    vfe_fd: c_int = -1,
    sensor_fd: c_int = -1,
    vcm_fd: c_int = -1,
    is_gc08a8: bool = false,
    swap_rb: bool = false,
    exp_min: i32 = 4,
    exp_max: i32 = 1590,
    gain_min: i32 = 128,
    gain_max: i32 = 1984,
    unity_gain: f64 = 128.0,
    line_duration_us: f64 = 10.4107,

    cur_exp: i32 = 1590,
    cur_gain: i32 = 128,
    cur_r_gain: f64 = 1.85,
    cur_b_gain: f64 = 1.45,
    cur_shadow_lift: f64 = 0.20,
    cur_contrast: f64 = 0.06,
    last_glut_lift: f64 = -1.0,
    last_abf: i32 = -1,
    vblank_min: i32 = 38,
    vblank_max: i32 = 38,
    exp_max_60: i32 = 1590,
    fps_mode: cfg_mod.FpsMode = .auto,
    low_light_mode: bool = false,
    low_light_streak: u8 = 0,
    bright_streak: u8 = 0,
    frame_count: u64 = 0,
    last_ae_write_ms: u64 = 0,
    weights_init: bool = false,
    ae_weights: [256]f64 = undefined,
    ae_buf: [256 * 20]u32 = undefined,
    caf_buf: [12 * 24]u32 = undefined,
    af: AfController = .{},

    pub fn start(
        self: *Cam3a,
        is_rear: bool,
        vfe_path: ?[*:0]const u8,
        sensor_path: ?[*:0]const u8,
        vcm_path: ?[*:0]const u8,
        fps_mode: cfg_mod.FpsMode,
    ) void {
        self.stop();

        if (!self.weights_init) {
            for (0..256) |cell| {
                const gx = @as(f64, @floatFromInt(cell % 16));
                const gy = @as(f64, @floatFromInt(cell / 16));
                const dx = (gx - 7.5) / 7.5;
                const dy = (gy - 7.5) / 7.5;
                self.ae_weights[cell] = 1.0 + 1.5 * @exp(-(dx * dx + dy * dy) * 2.0);
            }
            self.weights_init = true;
        }

        if (is_rear) {
            // Rear OV13B10 + DW9807 VCM + VFE0
            self.vfe_fd = sysOpenRdwr(vfe_path orelse "/dev/v4l-subdev17");
            self.sensor_fd = sysOpenRdwr(sensor_path orelse "/dev/v4l-subdev34");
            self.vcm_fd = if (vcm_path) |vp| sysOpenRdwr(vp) else sysOpenRdwr("/dev/v4l-subdev35");
            self.is_gc08a8 = false;
            self.swap_rb = false;
            self.fps_mode = fps_mode;
            self.low_light_mode = (fps_mode == .fps30);
            self.low_light_streak = 0;
            self.bright_streak = 0;
            if (self.sensor_fd >= 0) {
                if (queryCtrlRange(self.sensor_fd, CID_VBLANK)) |vr| {
                    self.vblank_min = vr.min;
                    self.vblank_max = vr.max;
                    if (fps_mode == .fps30) {
                        const vb30 = @min(vr.max, vr.min + 1600);
                        _ = setCtrl(self.sensor_fd, CID_VBLANK, vb30);
                    } else {
                        _ = setCtrl(self.sensor_fd, CID_VBLANK, vr.min);
                    }
                } else {
                    self.vblank_min = 38;
                    self.vblank_max = 38;
                }
                if (queryCtrlRange(self.sensor_fd, CID_EXPOSURE)) |er| {
                    self.exp_min = @max(1, er.min);
                    self.exp_max = @max(self.exp_min, er.max);
                    self.exp_max_60 = self.exp_max;
                } else {
                    self.exp_min = 4;
                    self.exp_max = 1590;
                    self.exp_max_60 = 1590;
                }
            } else {
                self.exp_min = 4;
                self.exp_max = 1590;
                self.exp_max_60 = 1590;
            }
            self.gain_min = 128;
            self.gain_max = 1984;
            self.unity_gain = 128.0;
            self.line_duration_us = 10.4107;
        } else {
            // Front GC08A8 + VFE1 (no VCM)
            self.vfe_fd = sysOpenRdwr(vfe_path orelse "/dev/v4l-subdev21");
            self.sensor_fd = sysOpenRdwr(sensor_path orelse "/dev/v4l-subdev36");
            self.fps_mode = .fps30;
            self.vcm_fd = -1;
            self.is_gc08a8 = true;
            self.swap_rb = true;
            self.vblank_min = 100;
            self.vblank_max = 100;
            self.low_light_mode = false;
            self.low_light_streak = 0;
            self.bright_streak = 0;
            self.exp_min = 4;
            self.exp_max = 2532;
            self.exp_max_60 = 2532;
            self.gain_min = 1024;
            self.gain_max = 16384;
            self.unity_gain = 1024.0;
            self.line_duration_us = 12.96875;
        }

        if (self.vfe_fd < 0 or self.sensor_fd < 0) {
            self.stop();
            return;
        }

        self.cur_exp = getCtrl(self.sensor_fd, CID_EXPOSURE) orelse self.exp_max;
        self.cur_gain = getCtrl(self.sensor_fd, CID_ANALOGUE_GAIN) orelse self.gain_min;
        self.cur_r_gain = 1.85;
        self.cur_b_gain = 1.45;
        self.cur_shadow_lift = 0.20;
        self.cur_contrast = 0.06;
        self.last_glut_lift = self.cur_shadow_lift;
        self.last_abf = -1;
        self.frame_count = 0;
        self.last_ae_write_ms = 0;

        // Reset WB141 to neutral unity so WB is applied once in CC131 (matching libcamera)
        const wb_unity = [3]u32{ 1024, 1024, 1024 };
        _ = setExtU32(self.vfe_fd, CID_WB141_GAINS, &wb_unity);

        const gain_x = @as(f64, @floatFromInt(self.cur_gain)) / self.unity_gain;
        programGlut160(self.vfe_fd, self.cur_shadow_lift, self.cur_contrast);
        programLsc502(self.vfe_fd, self.is_gc08a8, self.swap_rb);
        programCc131(self.vfe_fd, self.cur_r_gain, self.cur_b_gain, gain_x, self.is_gc08a8);
        updateAbf(self.vfe_fd, gain_x, &self.last_abf);

        const init_focus: i32 = if (self.vcm_fd >= 0) (getCtrl(self.vcm_fd, CID_FOCUS_ABS) orelse 200) else 0;
        self.af = .{
            .vcm_fd = self.vcm_fd,
            .cur_focus = init_focus,
            .last_good_focus = init_focus,
        };
        if (self.vcm_fd >= 0) self.af.initAf(false);
        self.active = true;
    }

    pub fn stop(self: *Cam3a) void {
        self.active = false;
        sysClose(self.vfe_fd);
        sysClose(self.sensor_fd);
        sysClose(self.vcm_fd);
        self.vfe_fd = -1;
        self.sensor_fd = -1;
        self.vcm_fd = -1;
    }

    /// Runs synchronously once per dequeued hardware frame (~0.2 ms).
    pub fn stepFrame(self: *Cam3a, y_ptr: ?[*]const u8, w: u32, h: u32, bpl: u32) void {
        if (!self.active) return;
        self.frame_count += 1;

        var af_scanning = false;
        if (self.vcm_fd >= 0 and self.frame_count >= 10) {
            var caf = measureHwCaf(self.vfe_fd, &self.caf_buf);
            if (!caf.valid) {
                caf = measureSwCaf(y_ptr, w, h, bpl);
            }
            self.af.stepAf(self.frame_count, caf, self.cur_exp, self.cur_gain);
            af_scanning = caf.valid and (self.af.state != .locked);
        }

        const ae_opt = measureAeBg(self.vfe_fd, &self.ae_weights, &self.ae_buf, self.swap_rb);
        if (ae_opt == null) return;
        var ae = ae_opt.?;

        const gain_x = @as(f64, @floatFromInt(self.cur_gain)) / self.unity_gain;

        // AWB (Planckian guard + CC131, 1:1 with libcamera Ife980Isp)
        if (ae.awb_w >= 4.0 and ae.r_sum > 1.0 and ae.b_sum > 1.0) {
            var r_target = std.math.clamp(ae.g_sum / ae.r_sum, 1.10, 2.65);
            var b_target = std.math.clamp(ae.g_sum / ae.b_sum, 1.05, 2.50);
            const rb_ratio = r_target / b_target;
            if (rb_ratio > 2.15) {
                r_target = b_target * 2.15;
            } else if (rb_ratio < 0.55) {
                b_target = r_target / 0.55;
            }
            const alpha: f64 = if (self.frame_count <= 4) 0.50 else 0.25;
            self.cur_r_gain = (1.0 - alpha) * self.cur_r_gain + alpha * r_target;
            self.cur_b_gain = (1.0 - alpha) * self.cur_b_gain + alpha * b_target;
            programCc131(self.vfe_fd, self.cur_r_gain, self.cur_b_gain, gain_x, self.is_gc08a8);
        }

        // Adaptive GLUT160 (every 4 frames, 1:1 with libcamera Ife980Isp)
        if ((self.frame_count % 4) == 0 and ae.cell_y_count >= 16) {
            const ys = ae.cell_ys[0..ae.cell_y_count];
            sortF64(ys);
            const p50 = @max(50.0, ys[ys.len / 2]);
            const p95 = ys[(ys.len * 95) / 100];
            const dr_ratio = p95 / p50;
            const target_lift = std.math.clamp(0.15 + (dr_ratio - 2.0) * 0.25 + ae.sat_frac * 6.0, 0.12, 1.45);
            const target_contrast: f64 = if (dr_ratio > 3.2) 0.04 else 0.10;
            self.cur_shadow_lift = 0.80 * self.cur_shadow_lift + 0.20 * target_lift;
            self.cur_contrast = 0.80 * self.cur_contrast + 0.20 * target_contrast;
            if (self.last_glut_lift < 0.0 or @abs(self.cur_shadow_lift - self.last_glut_lift) >= 0.03) {
                programGlut160(self.vfe_fd, self.cur_shadow_lift, self.cur_contrast);
                self.last_glut_lift = self.cur_shadow_lift;
            }
        }

        // AEC (1:1 with libcamera Ife980Isp + 100ms settle cooldown + atomic exp/gain write)
        const now_ms = monotonicMs();
        if (!af_scanning and (self.frame_count % 2) == 0 and (now_ms -| self.last_ae_write_ms) >= 100) {
            var y_target: f64 = 2200.0;
            if (ae.sat_frac > 0.015) {
                const backoff = @max(0.45, 1.0 - (ae.sat_frac - 0.015) * 8.0);
                y_target *= backoff;
            }
            const ratio = y_target / ae.y_mean;
            if (ratio < 0.94 or ratio > 1.06) {
                const step = std.math.clamp(std.math.pow(f64, ratio, 0.5), 0.70, 1.45);
                const total_exp = @as(f64, @floatFromInt(self.cur_exp)) * gain_x * step;

                var new_exp: i32 = @intFromFloat(std.math.clamp(@round(total_exp), @as(f64, @floatFromInt(self.exp_min)), @as(f64, @floatFromInt(self.exp_max))));
                const exp_us = @as(f64, @floatFromInt(new_exp)) * self.line_duration_us;
                if (exp_us >= 10000.0) {
                    const half_cycles = @max(1.0, @floor(exp_us / 10000.0));
                    const snapped: i32 = @intFromFloat(@round((half_cycles * 10000.0) / self.line_duration_us));
                    new_exp = std.math.clamp(snapped, self.exp_min, self.exp_max);
                }

                const min_gain_x = @as(f64, @floatFromInt(self.gain_min)) / self.unity_gain;
                const max_gain_x = @as(f64, @floatFromInt(self.gain_max)) / self.unity_gain;
                const new_gain_x = std.math.clamp(total_exp / @as(f64, @floatFromInt(@max(1, new_exp))), min_gain_x, max_gain_x);
                const new_gain: i32 = @intFromFloat(std.math.clamp(@round(new_gain_x * self.unity_gain), @as(f64, @floatFromInt(self.gain_min)), @as(f64, @floatFromInt(self.gain_max))));

                if ((new_exp != self.cur_exp or new_gain != self.cur_gain) and setExpGainAtomic(self.sensor_fd, new_exp, new_gain)) {
                    self.cur_exp = new_exp;
                    self.cur_gain = new_gain;
                    self.last_ae_write_ms = now_ms;
                    updateAbf(self.vfe_fd, @as(f64, @floatFromInt(self.cur_gain)) / self.unity_gain, &self.last_abf);
                }

                // Dynamic 60 <-> 30 fps VBLANK for rear OV13B10
                if (!self.is_gc08a8 and self.fps_mode == .auto and self.vblank_max > self.vblank_min + 1200) {
                    const eff_gain_x = @as(f64, @floatFromInt(self.cur_gain)) / self.unity_gain;
                    if (!self.low_light_mode) {
                        if (eff_gain_x >= 6.0 and self.cur_exp >= 900) {
                            self.low_light_streak +|= 1;
                            if (self.low_light_streak >= 3) {
                                const vblank_30 = @min(self.vblank_min + 1600, self.vblank_max);
                                if (setCtrl(self.sensor_fd, CID_VBLANK, vblank_30)) {
                                    if (queryCtrlRange(self.sensor_fd, CID_EXPOSURE)) |er| {
                                        self.exp_max = @max(self.exp_min, er.max);
                                    } else {
                                        self.exp_max = self.exp_max_60 + 1600;
                                    }
                                    self.low_light_mode = true;
                                    self.low_light_streak = 0;
                                    self.bright_streak = 0;
                                }
                            }
                        } else {
                            self.low_light_streak = 0;
                        }
                    } else {
                        if (eff_gain_x <= 1.5 and self.cur_exp <= 1000) {
                            self.bright_streak +|= 1;
                            if (self.bright_streak >= 6) {
                                if (setCtrl(self.sensor_fd, CID_VBLANK, self.vblank_min)) {
                                    if (queryCtrlRange(self.sensor_fd, CID_EXPOSURE)) |er| {
                                        self.exp_max = @max(self.exp_min, er.max);
                                    } else {
                                        self.exp_max = self.exp_max_60;
                                    }
                                    self.low_light_mode = false;
                                    self.low_light_streak = 0;
                                    self.bright_streak = 0;
                                }
                            }
                        } else {
                            self.bright_streak = 0;
                        }
                    }
                }
            }
        }
    }
};
