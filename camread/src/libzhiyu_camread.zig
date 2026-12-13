const std = @import("std");
const linux = std.os.linux;
const cfg_mod = @import("config.zig");
const route_mod = @import("media_route.zig");
const isp3a_mod = @import("ife980_3a_core.zig");

extern "c" fn __errno_location() *c_int;

// V4L2 ioctl numbers (aarch64 Linux, verified against <linux/videodev2.h>)
const VIDIOC_QUERYCAP: u32 = 0x80685600;
const VIDIOC_ENUM_FMT: u32 = 0xc0405602;
const VIDIOC_G_FMT: u32 = 0xc0d05604;
const VIDIOC_S_FMT: u32 = 0xc0d05605;
const VIDIOC_REQBUFS: u32 = 0xc0145608;
const VIDIOC_QUERYBUF: u32 = 0xc0585609;
const VIDIOC_QBUF: u32 = 0xc058560f;
const VIDIOC_DQBUF: u32 = 0xc0585611;
const VIDIOC_STREAMON: u32 = 0x40045612;
const VIDIOC_STREAMOFF: u32 = 0x40045613;
const VIDIOC_G_PARM: u32 = 0xc0cc5615;
const VIDIOC_S_PARM: u32 = 0xc0cc5616;
const VIDIOC_ENUMINPUT: u32 = 0xc050561a;
const VIDIOC_G_INPUT: u32 = 0x80045626;
const VIDIOC_S_INPUT: u32 = 0xc0045627;
const VIDIOC_TRY_FMT: u32 = 0xc0d05640;
const VIDIOC_ENUM_FRAMESIZES: u32 = 0xc02c564a;
const VIDIOC_ENUM_FRAMEINTERVALS: u32 = 0xc034564b;

const V4L2_BUF_TYPE_VIDEO_CAPTURE: u32 = 1;
const V4L2_BUF_TYPE_VIDEO_CAPTURE_MPLANE: u32 = 9;

const V4L2_CAP_VIDEO_CAPTURE: u32 = 0x00000001;
const V4L2_CAP_EXT_PIX_FORMAT: u32 = 0x00200000;
const V4L2_CAP_STREAMING: u32 = 0x04000000;
const V4L2_CAP_DEVICE_CAPS: u32 = 0x80000000;

const V4L2_PIX_FMT_NV12: u32 = 0x3231564e;
const V4L2_PIX_FMT_YUYV: u32 = 0x56595559;
const V4L2_FIELD_NONE: u32 = 1;
const V4L2_FRMSIZE_TYPE_DISCRETE: u32 = 1;
const V4L2_FRMIVAL_TYPE_DISCRETE: u32 = 1;
const V4L2_CAP_TIMEPERFRAME: u32 = 0x1000;
const V4L2_INPUT_TYPE_CAMERA: u32 = 2;

const PROT_READ: c_int = 0x1;
const PROT_WRITE: c_int = 0x2;
const MAP_SHARED: c_int = 0x01;
const MAP_PRIVATE: c_int = 0x02;
const MAP_ANONYMOUS: c_int = 0x20;

const V4l2Capability = extern struct {
    driver: [16]u8,
    card: [32]u8,
    bus_info: [32]u8,
    version: u32,
    capabilities: u32,
    device_caps: u32,
    reserved: [3]u32,
};

const V4l2FmtDesc = extern struct {
    index: u32,
    type: u32,
    flags: u32,
    description: [32]u8,
    pixelformat: u32,
    mbus_code: u32,
    reserved: [3]u32,
};

const V4l2PixFormat = extern struct {
    width: u32,
    height: u32,
    pixelformat: u32,
    field: u32,
    bytesperline: u32,
    sizeimage: u32,
    colorspace: u32,
    priv: u32,
    flags: u32,
    ycbcr_enc: u32,
    quantization: u32,
    xfer_func: u32,
};

const V4l2PlanePixFormat = extern struct {
    sizeimage: u32,
    bytesperline: u32,
    reserved: [6]u16,
};

const V4l2PixFormatMplane = extern struct {
    width: u32,
    height: u32,
    pixelformat: u32,
    field: u32,
    colorspace: u32,
    plane_fmt: [8]V4l2PlanePixFormat,
    num_planes: u8,
    flags: u8,
    ycbcr_enc: u8,
    quantization: u8,
    xfer_func: u8,
    reserved: [7]u8,
};

const V4l2Format = extern struct {
    type: u32,
    _pad: u32 = 0,
    fmt: extern union {
        pix: V4l2PixFormat,
        pix_mp: V4l2PixFormatMplane,
        raw_data: [200]u8,
    },
};

const V4l2RequestBuffers = extern struct {
    count: u32,
    type: u32,
    memory: u32,
    capabilities: u32,
    flags: u8,
    reserved: [3]u8,
};

const Timeval = extern struct {
    tv_sec: i64,
    tv_usec: i64,
};

const V4l2Timecode = extern struct {
    type: u32,
    flags: u32,
    frames: u8,
    seconds: u8,
    minutes: u8,
    hours: u8,
    userbits: [4]u8,
};

const V4l2Plane = extern struct {
    bytesused: u32,
    length: u32,
    m: extern union {
        mem_offset: u32,
        userptr: usize,
        fd: i32,
    },
    data_offset: u32,
    reserved: [11]u32,
};

const V4l2Buffer = extern struct {
    index: u32,
    type: u32,
    bytesused: u32,
    flags: u32,
    field: u32,
    timestamp: Timeval,
    timecode: V4l2Timecode,
    sequence: u32,
    memory: u32,
    m: extern union {
        offset: u32,
        userptr: usize,
        planes: ?[*]V4l2Plane,
        fd: i32,
    },
    length: u32,
    reserved2: u32,
    request_fd: i32,
};

const V4l2Fract = extern struct {
    numerator: u32,
    denominator: u32,
};

const V4l2FrmSizeEnum = extern struct {
    index: u32,
    pixel_format: u32,
    type: u32,
    discrete_width: u32,
    discrete_height: u32,
    _pad: [4]u32,
    reserved: [2]u32,
};

const V4l2FrmIvalEnum = extern struct {
    index: u32,
    pixel_format: u32,
    width: u32,
    height: u32,
    type: u32,
    discrete: V4l2Fract,
    _pad: [4]u32,
    reserved: [2]u32,
};

const V4l2CaptureParm = extern struct {
    capability: u32,
    capturemode: u32,
    timeperframe: V4l2Fract,
    extendedmode: u32,
    readbuffers: u32,
    reserved: [4]u32,
};

const V4l2StreamParm = extern struct {
    type: u32,
    parm: extern union {
        capture: V4l2CaptureParm,
        raw_data: [200]u8,
    },
};

const V4l2Input = extern struct {
    index: u32,
    name: [32]u8,
    type: u32,
    audioset: u32,
    tuner: u32,
    std: u64,
    status: u32,
    capabilities: u32,
    reserved: [3]u32,
};

comptime {
    if (@sizeOf(V4l2Capability) != 104) @compileError("V4l2Capability size mismatch");
    if (@sizeOf(V4l2FmtDesc) != 64) @compileError("V4l2FmtDesc size mismatch");
    if (@sizeOf(V4l2PixFormat) != 48) @compileError("V4l2PixFormat size mismatch");
    if (@sizeOf(V4l2PlanePixFormat) != 20) @compileError("V4l2PlanePixFormat size mismatch");
    if (@sizeOf(V4l2PixFormatMplane) != 192) @compileError("V4l2PixFormatMplane size mismatch");
    if (@sizeOf(V4l2Format) != 208) @compileError("V4l2Format size mismatch");
    if (@sizeOf(V4l2RequestBuffers) != 20) @compileError("V4l2RequestBuffers size mismatch");
    if (@sizeOf(V4l2Plane) != 64) @compileError("V4l2Plane size mismatch");
    if (@sizeOf(V4l2Buffer) != 88) @compileError("V4l2Buffer size mismatch");
    if (@sizeOf(V4l2FrmSizeEnum) != 44) @compileError("V4l2FrmSizeEnum size mismatch");
    if (@sizeOf(V4l2FrmIvalEnum) != 52) @compileError("V4l2FrmIvalEnum size mismatch");
    if (@sizeOf(V4l2StreamParm) != 204) @compileError("V4l2StreamParm size mismatch");
    if (@sizeOf(V4l2Input) != 80) @compileError("V4l2Input size mismatch");
}

const MAX_BUFS = 16;
const APP_OFFSET_STRIDE: u32 = 0x01000000; // 16 MB page-aligned synthetic offset per slot (supports up to 1080p/4K YUYV)

const AutoPreset = struct { w: u32, h: u32 };
const AUTO_PRESETS = [_]AutoPreset{
    .{ .w = 1280, .h = 720 },
    .{ .w = 1920, .h = 1080 },
    .{ .w = 960, .h = 540 },
    .{ .w = 640, .h = 480 },
};

const BufSlot = struct {
    kern_offset: u32 = 0,
    kern_len: u32 = 0,
    kern_ptr: ?[*]u8 = null,
    app_offset: u32 = 0,
    app_len: usize = 0,
    app_ptr: ?[*]u8 = null,
};

const CamState = struct {
    width: u32 = 1280,
    height: u32 = 720,
    bpl: u32 = 1280,
    routed: bool = false,
    slots: [MAX_BUFS]BufSlot = @splat(.{}),
    isp3a: isp3a_mod.Cam3a = .{},
};

var g_lock = std.atomic.Value(u32).init(0);
var g_topo: route_mod.Topology = .{};
var g_cams: [2]CamState = .{ .{}, .{} }; // 0 = rear, 1 = front

fn lockAcquire() void {
    while (g_lock.cmpxchgWeak(0, 1, .acquire, .monotonic) != null) {
        std.atomic.spinLoopHint();
    }
}
fn lockRelease() void {
    g_lock.store(0, .release);
}

fn ensureTopo() route_mod.Topology {
    lockAcquire();
    const have = g_topo.discovered;
    const snap = g_topo;
    lockRelease();
    if (have) return snap;

    const fresh = route_mod.discover();
    if (fresh.discovered) {
        lockAcquire();
        g_topo = fresh;
        lockRelease();
    }
    return fresh;
}

/// Returns 0 for rear camera capture node, 1 for front camera capture node, else null.
fn targetCamIdx(fd: c_int) ?usize {
    if (fd < 0) return null;
    var stx: linux.Statx = undefined;
    const rc = linux.statx(fd, "", linux.AT.EMPTY_PATH, .{ .TYPE = true }, &stx);
    const signed: isize = @bitCast(rc);
    if (signed < 0) return null;
    if ((stx.mode & linux.S.IFMT) != linux.S.IFCHR) return null;
    if (stx.rdev_major != 81) return null;

    const topo = ensureTopo();
    const rear_minor: u32 = if (topo.rear.valid) topo.rear.video_minor else 3;
    const front_minor: u32 = if (topo.front.valid) topo.front.video_minor else 7;
    if (stx.rdev_minor == rear_minor) return 0;
    if (stx.rdev_minor == front_minor) return 1;
    return null;
}

/// ARM64 NEON NV12 -> YUYV conversion (~0.3 ms for 1280x720 on Oryon).
fn nv12ToYuyv(src: [*]const u8, src_len: usize, dst: [*]u8, dst_len: usize, w: u32, h: u32, bpl: u32) void {
    const stride: usize = if (bpl >= w) @as(usize, bpl) else @as(usize, w);
    const y_plane_bytes: usize = stride * @as(usize, h);
    const uv_plane_bytes: usize = stride * (@as(usize, h) / 2);
    const out_bytes: usize = @as(usize, w) * @as(usize, h) * 2;
    if (w == 0 or h == 0 or y_plane_bytes + uv_plane_bytes > src_len or out_bytes > dst_len) return;

    const uv_base = src + y_plane_bytes;
    const width: usize = @as(usize, w);
    const height: usize = @as(usize, h);

    const V16 = @Vector(16, u8);
    const lo_mask = [16]i32{ 0, -1, 1, -2, 2, -3, 3, -4, 4, -5, 5, -6, 6, -7, 7, -8 };
    const hi_mask = [16]i32{ 8, -9, 9, -10, 10, -11, 11, -12, 12, -13, 13, -14, 14, -15, 15, -16 };

    var y: usize = 0;
    while (y < height) : (y += 1) {
        const y_row = src + y * stride;
        const uv_row = uv_base + (y >> 1) * stride;
        const d_row = dst + y * width * 2;
        var x: usize = 0;
        while (x + 16 <= width) : (x += 16) {
            const yv: V16 = y_row[x..][0..16].*;
            const uvv: V16 = uv_row[x..][0..16].*;
            const out_lo: V16 = @shuffle(u8, yv, uvv, lo_mask);
            const out_hi: V16 = @shuffle(u8, yv, uvv, hi_mask);
            d_row[x * 2 ..][0..16].* = out_lo;
            d_row[x * 2 + 16 ..][0..16].* = out_hi;
        }
        while (x + 1 < width) : (x += 2) {
            d_row[x * 2 + 0] = y_row[x];
            d_row[x * 2 + 1] = uv_row[x];
            d_row[x * 2 + 2] = y_row[x + 1];
            d_row[x * 2 + 3] = uv_row[x + 1];
        }
    }
}

fn rawIoctl(fd: c_int, req: c_ulong, arg: usize) c_int {
    const rc = linux.syscall3(.ioctl, @bitCast(@as(isize, fd)), req, arg);
    const signed: isize = @bitCast(rc);
    if (signed < 0 and signed >= -4095) {
        __errno_location().* = @intCast(-signed);
        return -1;
    }
    return @intCast(signed);
}

fn rawMmap(addr: ?*anyopaque, length: usize, prot: c_int, flags: c_int, fd: c_int, offset: i64) ?*anyopaque {
    const rc = linux.syscall6(
        .mmap,
        @intFromPtr(addr),
        length,
        @bitCast(@as(isize, prot)),
        @bitCast(@as(isize, flags)),
        @bitCast(@as(isize, fd)),
        @bitCast(@as(isize, offset)),
    );
    const signed: isize = @bitCast(rc);
    if (signed < 0 and signed >= -4095) {
        __errno_location().* = @intCast(-signed);
        return @ptrFromInt(std.math.maxInt(usize));
    }
    return @ptrFromInt(rc);
}

fn rawMunmap(addr: ?*anyopaque, length: usize) c_int {
    const rc = linux.syscall2(.munmap, @intFromPtr(addr), length);
    const signed: isize = @bitCast(rc);
    if (signed < 0 and signed >= -4095) {
        __errno_location().* = @intCast(-signed);
        return -1;
    }
    return 0;
}

fn setErr(code: c_int) c_int {
    __errno_location().* = code;
    return -1;
}

const EINVAL: c_int = 22;

fn copyStr(dst: []u8, src: []const u8) void {
    @memset(dst, 0);
    const n = @min(dst.len - 1, src.len);
    @memcpy(dst[0..n], src[0..n]);
}

fn getKernelMplaneFmt(fd: c_int) ?V4l2PixFormatMplane {
    var mp: V4l2Format = std.mem.zeroes(V4l2Format);
    mp.type = V4L2_BUF_TYPE_VIDEO_CAPTURE_MPLANE;
    if (rawIoctl(fd, VIDIOC_G_FMT, @intFromPtr(&mp)) < 0) return null;
    return mp.fmt.pix_mp;
}

fn mpToPixYuyv(mp: V4l2PixFormatMplane) V4l2PixFormat {
    return .{
        .width = mp.width,
        .height = mp.height,
        .pixelformat = V4L2_PIX_FMT_YUYV,
        .field = if (mp.field == 0) V4L2_FIELD_NONE else mp.field,
        .bytesperline = mp.width * 2,
        .sizeimage = mp.width * mp.height * 2,
        .colorspace = mp.colorspace,
        .priv = 0,
        .flags = mp.flags,
        .ycbcr_enc = mp.ycbcr_enc,
        .quantization = mp.quantization,
        .xfer_func = mp.xfer_func,
    };
}

fn unmapCamSlots(cam: *CamState) void {
    for (&cam.slots) |*s| {
        if (s.kern_ptr) |kp| {
            _ = rawMunmap(@ptrCast(kp), s.kern_len);
        }
        s.* = .{};
    }
}

fn pickTargetSize(ccfg: cfg_mod.CamConfig, req_w: u32, req_h: u32) struct { w: u32, h: u32 } {
    if (!ccfg.auto_size) {
        return .{ .w = ccfg.width, .h = ccfg.height };
    }
    if (req_w == 0 or req_h == 0) {
        return .{ .w = 1280, .h = 720 };
    }
    // Snap to valid even dimensions supported by VFE980 FD downscaler
    const w = std.math.clamp(req_w, 320, 1920) & ~@as(u32, 1);
    const h = std.math.clamp(req_h, 240, 1080) & ~@as(u32, 1);
    return .{ .w = w, .h = h };
}

fn reportedFps(is_rear: bool, ccfg: cfg_mod.CamConfig) u32 {
    if (!is_rear) return 30;
    return switch (ccfg.fps_mode) {
        .fps30 => 30,
        .fps60, .auto => 60,
    };
}

fn handleMmap(addr: ?*anyopaque, length: usize, prot: c_int, flags: c_int, fd: c_int, offset: i64) ?*anyopaque {
    const cidx = targetCamIdx(fd) orelse {
        return rawMmap(addr, length, prot, flags, fd, offset);
    };

    const off32: u32 = @truncate(@as(u64, @bitCast(offset)));
    lockAcquire();
    const cam = &g_cams[cidx];
    var slot_idx: ?usize = null;
    for (cam.slots, 0..) |s, idx| {
        if (s.kern_len > 0 and s.app_offset == off32) {
            slot_idx = idx;
            break;
        }
    }
    const idx = slot_idx orelse {
        lockRelease();
        return rawMmap(addr, length, prot, flags, fd, offset);
    };
    const kern_len = cam.slots[idx].kern_len;
    const kern_off = cam.slots[idx].kern_offset;
    lockRelease();

    const kp = rawMmap(null, kern_len, PROT_READ | PROT_WRITE, MAP_SHARED, fd, @intCast(kern_off));
    if (@intFromPtr(kp) == std.math.maxInt(usize)) return kp;

    const ap = rawMmap(addr, length, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);
    if (@intFromPtr(ap) == std.math.maxInt(usize)) {
        _ = rawMunmap(kp, kern_len);
        return ap;
    }

    lockAcquire();
    g_cams[cidx].slots[idx].kern_ptr = @ptrCast(kp.?);
    g_cams[cidx].slots[idx].app_ptr = @ptrCast(ap.?);
    g_cams[cidx].slots[idx].app_len = length;
    lockRelease();

    return ap;
}

pub export fn mmap(addr: ?*anyopaque, length: usize, prot: c_int, flags: c_int, fd: c_int, offset: i64) callconv(.c) ?*anyopaque {
    return handleMmap(addr, length, prot, flags, fd, offset);
}

pub export fn mmap64(addr: ?*anyopaque, length: usize, prot: c_int, flags: c_int, fd: c_int, offset: i64) callconv(.c) ?*anyopaque {
    return handleMmap(addr, length, prot, flags, fd, offset);
}

pub export fn munmap(addr: ?*anyopaque, length: usize) callconv(.c) c_int {
    if (addr != null) {
        var kern_to_unmap: ?[*]u8 = null;
        var kern_len: usize = 0;
        lockAcquire();
        for (&g_cams) |*cam| {
            for (&cam.slots) |*s| {
                if (s.app_ptr != null and @intFromPtr(s.app_ptr.?) == @intFromPtr(addr.?)) {
                    kern_to_unmap = s.kern_ptr;
                    kern_len = s.kern_len;
                    s.kern_ptr = null;
                    s.app_ptr = null;
                    break;
                }
            }
        }
        lockRelease();
        if (kern_to_unmap) |kp| {
            _ = rawMunmap(@ptrCast(kp), kern_len);
        }
    }
    return rawMunmap(addr, length);
}

pub export fn ioctl(fd: c_int, request: c_ulong, arg: ?*anyopaque) callconv(.c) c_int {
    const cmd: u32 = @truncate(request);

    if (((cmd >> 8) & 0xff) != 0x56) {
        return rawIoctl(fd, request, @intFromPtr(arg));
    }

    const cidx = targetCamIdx(fd) orelse {
        return rawIoctl(fd, request, @intFromPtr(arg));
    };
    const is_rear = (cidx == 0);

    const ptr = @intFromPtr(arg);
    if (ptr == 0) return rawIoctl(fd, cmd, 0);

    switch (cmd) {
        VIDIOC_QUERYCAP => {
            const rc = rawIoctl(fd, cmd, ptr);
            if (rc < 0) return rc;
            const cap: *V4l2Capability = @ptrCast(@alignCast(arg.?));
            if (is_rear) {
                copyStr(&cap.card, "Zhiyu Rear Camera (OV13B10)");
                copyStr(&cap.bus_info, "platform:qcom-camss-rear");
            } else {
                copyStr(&cap.card, "Zhiyu Front Camera (GC08A8)");
                copyStr(&cap.bus_info, "platform:qcom-camss-front");
            }
            const splane_caps = V4L2_CAP_VIDEO_CAPTURE | V4L2_CAP_EXT_PIX_FORMAT | V4L2_CAP_STREAMING;
            cap.capabilities = splane_caps | V4L2_CAP_DEVICE_CAPS;
            cap.device_caps = splane_caps;
            return 0;
        },

        VIDIOC_ENUM_FMT => {
            const f: *V4l2FmtDesc = @ptrCast(@alignCast(arg.?));
            if (f.type != V4L2_BUF_TYPE_VIDEO_CAPTURE) return rawIoctl(fd, cmd, ptr);
            if (f.index != 0) return setErr(EINVAL);
            f.flags = 0;
            copyStr(&f.description, "YUYV 4:2:2");
            f.pixelformat = V4L2_PIX_FMT_YUYV;
            f.mbus_code = 0;
            return 0;
        },

        VIDIOC_ENUM_FRAMESIZES => {
            const fs: *V4l2FrmSizeEnum = @ptrCast(@alignCast(arg.?));
            if (fs.pixel_format != 0 and fs.pixel_format != V4L2_PIX_FMT_YUYV) return setErr(EINVAL);
            const ucfg = cfg_mod.load();
            const ccfg = if (is_rear) ucfg.rear else ucfg.front;
            if (!ccfg.auto_size) {
                if (fs.index != 0) return setErr(EINVAL);
                fs.type = V4L2_FRMSIZE_TYPE_DISCRETE;
                fs.discrete_width = ccfg.width;
                fs.discrete_height = ccfg.height;
                return 0;
            }
            if (fs.index >= AUTO_PRESETS.len) return setErr(EINVAL);
            fs.type = V4L2_FRMSIZE_TYPE_DISCRETE;
            fs.discrete_width = AUTO_PRESETS[fs.index].w;
            fs.discrete_height = AUTO_PRESETS[fs.index].h;
            return 0;
        },

        VIDIOC_ENUM_FRAMEINTERVALS => {
            const fi: *V4l2FrmIvalEnum = @ptrCast(@alignCast(arg.?));
            const ucfg = cfg_mod.load();
            const ccfg = if (is_rear) ucfg.rear else ucfg.front;
            if (is_rear and ccfg.fps_mode == .auto) {
                if (fi.index == 0) {
                    fi.type = V4L2_FRMIVAL_TYPE_DISCRETE;
                    fi.discrete = .{ .numerator = 1, .denominator = 60 };
                    return 0;
                } else if (fi.index == 1) {
                    fi.type = V4L2_FRMIVAL_TYPE_DISCRETE;
                    fi.discrete = .{ .numerator = 1, .denominator = 30 };
                    return 0;
                }
                return setErr(EINVAL);
            }
            if (fi.index != 0) return setErr(EINVAL);
            fi.type = V4L2_FRMIVAL_TYPE_DISCRETE;
            fi.discrete = .{ .numerator = 1, .denominator = reportedFps(is_rear, ccfg) };
            return 0;
        },

        VIDIOC_G_PARM, VIDIOC_S_PARM => {
            const sp: *V4l2StreamParm = @ptrCast(@alignCast(arg.?));
            if (sp.type == V4L2_BUF_TYPE_VIDEO_CAPTURE) {
                const ucfg = cfg_mod.load();
                const ccfg = if (is_rear) ucfg.rear else ucfg.front;
                sp.parm.capture = .{
                    .capability = V4L2_CAP_TIMEPERFRAME,
                    .capturemode = 0,
                    .timeperframe = .{ .numerator = 1, .denominator = reportedFps(is_rear, ccfg) },
                    .extendedmode = 0,
                    .readbuffers = 4,
                    .reserved = .{ 0, 0, 0, 0 },
                };
                return 0;
            }
            return rawIoctl(fd, cmd, ptr);
        },

        VIDIOC_ENUMINPUT => {
            const inp: *V4l2Input = @ptrCast(@alignCast(arg.?));
            if (inp.index != 0) return setErr(EINVAL);
            @memset(std.mem.asBytes(inp), 0);
            inp.index = 0;
            copyStr(&inp.name, if (is_rear) "Rear Camera" else "Front Camera");
            inp.type = V4L2_INPUT_TYPE_CAMERA;
            return 0;
        },

        VIDIOC_G_INPUT => {
            const p: *c_int = @ptrCast(@alignCast(arg.?));
            p.* = 0;
            return 0;
        },

        VIDIOC_S_INPUT => {
            const p: *c_int = @ptrCast(@alignCast(arg.?));
            if (p.* != 0) return setErr(EINVAL);
            return 0;
        },

        VIDIOC_G_FMT => {
            const f: *V4l2Format = @ptrCast(@alignCast(arg.?));
            if (f.type != V4L2_BUF_TYPE_VIDEO_CAPTURE) return rawIoctl(fd, cmd, ptr);
            const mp = getKernelMplaneFmt(fd) orelse return -1;
            lockAcquire();
            g_cams[cidx].width = mp.width;
            g_cams[cidx].height = mp.height;
            g_cams[cidx].bpl = mp.plane_fmt[0].bytesperline;
            lockRelease();
            f.fmt.pix = mpToPixYuyv(mp);
            return 0;
        },

        VIDIOC_S_FMT, VIDIOC_TRY_FMT => {
            const f: *V4l2Format = @ptrCast(@alignCast(arg.?));
            if (f.type != V4L2_BUF_TYPE_VIDEO_CAPTURE) return rawIoctl(fd, cmd, ptr);
            const ucfg = cfg_mod.load();
            const ccfg = if (is_rear) ucfg.rear else ucfg.front;
            const sz = pickTargetSize(ccfg, f.fmt.pix.width, f.fmt.pix.height);

            // Auto-configure media0 links + full-FOV sensor/VFE pad formats before kernel S_FMT
            if (cmd == VIDIOC_S_FMT) {
                const topo = ensureTopo();
                const nodes = if (is_rear) topo.rear else topo.front;
                if (nodes.valid) {
                    _ = route_mod.ensureRouted(nodes, is_rear, sz.w, sz.h);
                }
            }

            const cur = getKernelMplaneFmt(fd) orelse return -1;
            var mp_req: V4l2Format = std.mem.zeroes(V4l2Format);
            mp_req.type = V4L2_BUF_TYPE_VIDEO_CAPTURE_MPLANE;
            mp_req.fmt.pix_mp = cur;
            mp_req.fmt.pix_mp.width = sz.w;
            mp_req.fmt.pix_mp.height = sz.h;
            mp_req.fmt.pix_mp.pixelformat = V4L2_PIX_FMT_NV12;
            mp_req.fmt.pix_mp.num_planes = 1;
            const rc = rawIoctl(fd, cmd, @intFromPtr(&mp_req));
            if (rc < 0) return rc;
            if (cmd == VIDIOC_S_FMT) {
                lockAcquire();
                g_cams[cidx].width = mp_req.fmt.pix_mp.width;
                g_cams[cidx].height = mp_req.fmt.pix_mp.height;
                g_cams[cidx].bpl = mp_req.fmt.pix_mp.plane_fmt[0].bytesperline;
                g_cams[cidx].routed = true;
                lockRelease();
            }
            f.fmt.pix = mpToPixYuyv(mp_req.fmt.pix_mp);
            return 0;
        },

        VIDIOC_REQBUFS => {
            const rb: *V4l2RequestBuffers = @ptrCast(@alignCast(arg.?));
            if (rb.type != V4L2_BUF_TYPE_VIDEO_CAPTURE) return rawIoctl(fd, cmd, ptr);
            lockAcquire();
            unmapCamSlots(&g_cams[cidx]);
            lockRelease();
            rb.type = V4L2_BUF_TYPE_VIDEO_CAPTURE_MPLANE;
            const rc = rawIoctl(fd, cmd, ptr);
            rb.type = V4L2_BUF_TYPE_VIDEO_CAPTURE;
            return rc;
        },

        VIDIOC_QUERYBUF, VIDIOC_QBUF, VIDIOC_DQBUF => {
            const b: *V4l2Buffer = @ptrCast(@alignCast(arg.?));
            if (b.type != V4L2_BUF_TYPE_VIDEO_CAPTURE) return rawIoctl(fd, cmd, ptr);

            var plane: V4l2Plane = std.mem.zeroes(V4l2Plane);
            if (cmd == VIDIOC_QBUF and b.index < MAX_BUFS) {
                lockAcquire();
                const s = g_cams[cidx].slots[b.index];
                lockRelease();
                plane.length = s.kern_len;
                plane.bytesused = 0;
                plane.m.mem_offset = s.kern_offset;
            } else {
                plane.length = b.length;
                plane.bytesused = b.bytesused;
                plane.m.mem_offset = b.m.offset;
            }

            var mp_b: V4l2Buffer = b.*;
            mp_b.type = V4L2_BUF_TYPE_VIDEO_CAPTURE_MPLANE;
            mp_b.length = 1;
            mp_b.m.planes = @ptrCast(&plane);

            const rc = rawIoctl(fd, cmd, @intFromPtr(&mp_b));
            if (rc < 0) return rc;

            lockAcquire();
            const cam = &g_cams[cidx];
            const yuyv_size: u32 = cam.width * cam.height * 2;
            const w = cam.width;
            const h = cam.height;
            const bpl = cam.bpl;

            const idx = mp_b.index;
            var app_off: u32 = idx * APP_OFFSET_STRIDE;
            var kp_opt: ?[*]u8 = null;
            var klen: usize = 0;
            var ap_opt: ?[*]u8 = null;
            var alen: usize = 0;

            if (cmd == VIDIOC_QUERYBUF and idx < MAX_BUFS) {
                cam.slots[idx].kern_offset = plane.m.mem_offset;
                cam.slots[idx].kern_len = plane.length;
                cam.slots[idx].app_offset = app_off;
            } else if (cmd == VIDIOC_DQBUF and idx < MAX_BUFS) {
                const s = cam.slots[idx];
                app_off = s.app_offset;
                kp_opt = s.kern_ptr;
                klen = s.kern_len;
                ap_opt = s.app_ptr;
                alen = s.app_len;
            }
            lockRelease();

            if (cmd == VIDIOC_DQBUF) {
                if (kp_opt) |kp| {
                    if (ap_opt) |ap| {
                        nv12ToYuyv(kp, klen, ap, alen, w, h, bpl);
                    }
                }
                lockAcquire();
                g_cams[cidx].isp3a.stepFrame(kp_opt, w, h, bpl);
                lockRelease();
            }

            b.index = mp_b.index;
            b.flags = mp_b.flags;
            b.field = mp_b.field;
            b.timestamp = mp_b.timestamp;
            b.timecode = mp_b.timecode;
            b.sequence = mp_b.sequence;
            b.memory = mp_b.memory;
            b.bytesused = if (cmd == VIDIOC_DQBUF) yuyv_size else 0;
            b.length = yuyv_size;
            b.m.offset = app_off;
            return 0;
        },

        VIDIOC_STREAMON => {
            const t: *u32 = @ptrCast(@alignCast(arg.?));
            if (t.* != V4L2_BUF_TYPE_VIDEO_CAPTURE) return rawIoctl(fd, cmd, ptr);

            const ucfg = cfg_mod.load();
            const ccfg = if (is_rear) ucfg.rear else ucfg.front;
            const topo = ensureTopo();
            const nodes = if (is_rear) topo.rear else topo.front;

            lockAcquire();
            const was_routed = g_cams[cidx].routed;
            const cur_w = g_cams[cidx].width;
            const cur_h = g_cams[cidx].height;
            lockRelease();

            if (!was_routed and nodes.valid) {
                _ = route_mod.ensureRouted(nodes, is_rear, cur_w, cur_h);
            }

            var mp_t: u32 = V4L2_BUF_TYPE_VIDEO_CAPTURE_MPLANE;
            const rc = rawIoctl(fd, cmd, @intFromPtr(&mp_t));
            if (rc >= 0) {
                var vfe_buf: [64]u8 = undefined;
                var sens_buf: [64]u8 = undefined;
                var vcm_buf: [64]u8 = undefined;
                const vfe_p = if (nodes.valid) route_mod.resolveDevPath(nodes.vfe_pix.major, nodes.vfe_pix.minor, &vfe_buf) else null;
                const sens_p = if (nodes.valid) route_mod.resolveDevPath(nodes.sensor.major, nodes.sensor.minor, &sens_buf) else null;
                const vcm_p = if (nodes.valid and nodes.vcm.valid()) route_mod.resolveDevPath(nodes.vcm.major, nodes.vcm.minor, &vcm_buf) else null;

                lockAcquire();
                g_cams[cidx].isp3a.start(is_rear, vfe_p, sens_p, vcm_p, ccfg.fps_mode);
                lockRelease();
            }
            return rc;
        },

        VIDIOC_STREAMOFF => {
            const t: *u32 = @ptrCast(@alignCast(arg.?));
            if (t.* != V4L2_BUF_TYPE_VIDEO_CAPTURE) return rawIoctl(fd, cmd, ptr);
            lockAcquire();
            g_cams[cidx].isp3a.stop();
            g_cams[cidx].routed = false;
            lockRelease();
            var mp_t: u32 = V4L2_BUF_TYPE_VIDEO_CAPTURE_MPLANE;
            return rawIoctl(fd, cmd, @intFromPtr(&mp_t));
        },

        else => return rawIoctl(fd, request, ptr),
    }
}
