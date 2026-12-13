const std = @import("std");
const linux = std.os.linux;

// Verified on aarch64 Linux kernel headers (<linux/media.h>, <linux/v4l2-subdev.h>)
const MEDIA_IOC_ENUM_ENTITIES: u32 = 0xc1007c01;
const MEDIA_IOC_ENUM_LINKS: u32 = 0xc0287c02;
const MEDIA_IOC_SETUP_LINK: u32 = 0xc0347c03;
const VIDIOC_SUBDEV_S_FMT: u32 = 0xc0585605;

const MEDIA_ENT_ID_FLAG_NEXT: u32 = 1 << 31;
const MEDIA_LNK_FL_ENABLED: u32 = 1 << 0;
const MEDIA_LNK_FL_IMMUTABLE: u32 = 1 << 1;

const V4L2_SUBDEV_FORMAT_ACTIVE: u32 = 1;
const V4L2_FIELD_NONE: u32 = 1;

const MEDIA_BUS_FMT_SBGGR10_1X10: u32 = 0x3007;
const MEDIA_BUS_FMT_SRGGB10_1X10: u32 = 0x300f;
const MEDIA_BUS_FMT_YUYV8_1_5X8: u32 = 0x2004;

const MediaEntityDesc = extern struct {
    id: u32,
    name: [32]u8,
    type: u32,
    revision: u32,
    flags: u32,
    group_id: u32,
    pads: u16,
    links: u16,
    reserved: [4]u32,
    dev_major: u32,
    dev_minor: u32,
    raw_tail: [176]u8,
};

const MediaPadDesc = extern struct {
    entity: u32,
    index: u16,
    _pad: u16 = 0,
    flags: u32,
    reserved: [2]u32 = .{ 0, 0 },
};

const MediaLinkDesc = extern struct {
    source: MediaPadDesc,
    sink: MediaPadDesc,
    flags: u32,
    reserved: [2]u32 = .{ 0, 0 },
};

const MediaLinksEnum = extern struct {
    entity: u32,
    _pad0: u32 = 0,
    pads: ?[*]MediaPadDesc,
    links: ?[*]MediaLinkDesc,
    reserved: [4]u32 = .{ 0, 0, 0, 0 },
};

const V4l2MbusFramefmt = extern struct {
    width: u32,
    height: u32,
    code: u32,
    field: u32,
    colorspace: u32,
    ycbcr_enc: u16,
    quantization: u16,
    xfer_func: u16,
    flags: u16,
    reserved: [10]u16,
};

const V4l2SubdevFormat = extern struct {
    which: u32,
    pad: u32,
    format: V4l2MbusFramefmt,
    stream: u32,
    reserved: [7]u32,
};

comptime {
    if (@sizeOf(MediaEntityDesc) != 256) @compileError("MediaEntityDesc size mismatch");
    if (@offsetOf(MediaEntityDesc, "dev_major") != 72) @compileError("MediaEntityDesc dev_major offset mismatch");
    if (@sizeOf(MediaPadDesc) != 20) @compileError("MediaPadDesc size mismatch");
    if (@sizeOf(MediaLinkDesc) != 52) @compileError("MediaLinkDesc size mismatch");
    if (@sizeOf(MediaLinksEnum) != 40) @compileError("MediaLinksEnum size mismatch");
    if (@sizeOf(V4l2SubdevFormat) != 88) @compileError("V4l2SubdevFormat size mismatch");
    if (@offsetOf(V4l2SubdevFormat, "format") != 8) @compileError("V4l2SubdevFormat format offset mismatch");
}

pub const EntityRef = struct {
    id: u32 = 0,
    major: u32 = 0,
    minor: u32 = 0,
    pads: u16 = 0,
    links: u16 = 0,

    pub fn valid(self: EntityRef) bool {
        return self.id != 0;
    }
};

pub const CamNodes = struct {
    valid: bool = false,
    video_minor: u32 = 0,
    sensor: EntityRef = .{},
    csiphy: EntityRef = .{},
    csid: EntityRef = .{},
    vfe_pix: EntityRef = .{},
    vcm: EntityRef = .{},
};

pub const Topology = struct {
    discovered: bool = false,
    rear: CamNodes = .{},
    front: CamNodes = .{},
};

fn rawIoctl(fd: i32, req: u32, arg: usize) i32 {
    const rc = linux.syscall3(.ioctl, @bitCast(@as(isize, fd)), req, arg);
    const signed: isize = @bitCast(rc);
    if (signed < 0 and signed >= -4095) return -1;
    return @intCast(signed);
}

fn openRdwr(path: [*:0]const u8) i32 {
    const rc = linux.openat(linux.AT.FDCWD, path, .{ .ACCMODE = .RDWR, .CLOEXEC = true }, 0);
    const s: isize = @bitCast(rc);
    if (s < 0) return -1;
    return @intCast(s);
}

fn nameSlice(raw: *const [32]u8) []const u8 {
    var n: usize = 0;
    while (n < 32 and raw[n] != 0) : (n += 1) {}
    return raw[0..n];
}

fn startsWith(s: []const u8, prefix: []const u8) bool {
    return s.len >= prefix.len and std.mem.eql(u8, s[0..prefix.len], prefix);
}

pub fn resolveDevPath(major: u32, minor: u32, out_buf: *[64]u8) ?[*:0]const u8 {
    if (major == 0) return null;
    var sys_path: [64]u8 = undefined;
    const sp = std.fmt.bufPrint(sys_path[0 .. sys_path.len - 1], "/sys/dev/char/{d}:{d}/uevent", .{ major, minor }) catch return null;
    sys_path[sp.len] = 0;
    const fd_rc = linux.openat(linux.AT.FDCWD, @ptrCast(&sys_path), .{ .ACCMODE = .RDONLY, .CLOEXEC = true }, 0);
    const fd_s: isize = @bitCast(fd_rc);
    if (fd_s < 0) return null;
    const fd: i32 = @intCast(fd_s);
    defer _ = linux.close(fd);

    var ubuf: [512]u8 = undefined;
    const n_rc = linux.read(fd, &ubuf, ubuf.len);
    const n_s: isize = @bitCast(n_rc);
    if (n_s <= 0) return null;
    const text = ubuf[0..@intCast(n_s)];

    var pos: usize = 0;
    while (pos < text.len) {
        var end = pos;
        while (end < text.len and text[end] != '\n') : (end += 1) {}
        const line = text[pos..end];
        pos = if (end < text.len) end + 1 else text.len;
        if (startsWith(line, "DEVNAME=")) {
            const devname = line[8..];
            const dp = std.fmt.bufPrint(out_buf[0 .. out_buf.len - 1], "/dev/{s}", .{devname}) catch return null;
            out_buf[dp.len] = 0;
            return @ptrCast(out_buf);
        }
    }
    return null;
}

fn findLinkedSink(media_fd: i32, src: EntityRef) ?u32 {
    if (!src.valid() or src.links == 0 or src.links > 32 or src.pads > 16) return null;
    var pads_buf: [16]MediaPadDesc = undefined;
    var links_buf: [32]MediaLinkDesc = undefined;
    var le: MediaLinksEnum = .{
        .entity = src.id,
        .pads = if (src.pads > 0) &pads_buf else null,
        .links = &links_buf,
    };
    if (rawIoctl(media_fd, MEDIA_IOC_ENUM_LINKS, @intFromPtr(&le)) < 0) return null;
    for (0..src.links) |i| {
        if (links_buf[i].source.entity == src.id) {
            return links_buf[i].sink.entity;
        }
    }
    return null;
}

pub fn discover() Topology {
    var topo: Topology = .{};
    const mfd = openRdwr("/dev/media0");
    if (mfd < 0) return topo;
    defer _ = linux.close(mfd);

    var csiphys: [8]EntityRef = @splat(.{});
    var csiphy_count: usize = 0;
    var csid0: EntityRef = .{};
    var csid1: EntityRef = .{};
    var vfe0_pix: EntityRef = .{};
    var vfe1_pix: EntityRef = .{};
    var vfe0_vid: EntityRef = .{};
    var vfe1_vid: EntityRef = .{};
    var rear_sensor: EntityRef = .{};
    var front_sensor: EntityRef = .{};
    var vcm: EntityRef = .{};

    var ent: MediaEntityDesc = std.mem.zeroes(MediaEntityDesc);
    ent.id = MEDIA_ENT_ID_FLAG_NEXT;
    while (rawIoctl(mfd, MEDIA_IOC_ENUM_ENTITIES, @intFromPtr(&ent)) == 0) {
        const nm = nameSlice(&ent.name);
        const ref: EntityRef = .{
            .id = ent.id,
            .major = ent.dev_major,
            .minor = ent.dev_minor,
            .pads = ent.pads,
            .links = ent.links,
        };
        if (startsWith(nm, "ov13b10")) {
            rear_sensor = ref;
        } else if (startsWith(nm, "gc08a8")) {
            front_sensor = ref;
        } else if (startsWith(nm, "dw9807")) {
            vcm = ref;
        } else if (startsWith(nm, "msm_csiphy")) {
            if (csiphy_count < csiphys.len) {
                csiphys[csiphy_count] = ref;
                csiphy_count += 1;
            }
        } else if (std.mem.eql(u8, nm, "msm_csid0")) {
            csid0 = ref;
        } else if (std.mem.eql(u8, nm, "msm_csid1")) {
            csid1 = ref;
        } else if (std.mem.eql(u8, nm, "msm_vfe0_pix")) {
            vfe0_pix = ref;
        } else if (std.mem.eql(u8, nm, "msm_vfe1_pix")) {
            vfe1_pix = ref;
        } else if (std.mem.eql(u8, nm, "msm_vfe0_video3")) {
            vfe0_vid = ref;
        } else if (std.mem.eql(u8, nm, "msm_vfe1_video3")) {
            vfe1_vid = ref;
        }
        const next_id = ent.id | MEDIA_ENT_ID_FLAG_NEXT;
        ent = std.mem.zeroes(MediaEntityDesc);
        ent.id = next_id;
    }

    if (rear_sensor.valid() and csid0.valid() and vfe0_pix.valid() and vfe0_vid.valid()) {
        var r_phy: EntityRef = .{};
        if (findLinkedSink(mfd, rear_sensor)) |phy_id| {
            for (csiphys[0..csiphy_count]) |p| {
                if (p.id == phy_id) {
                    r_phy = p;
                    break;
                }
            }
        }
        if (r_phy.valid()) {
            topo.rear = .{
                .valid = true,
                .video_minor = vfe0_vid.minor,
                .sensor = rear_sensor,
                .csiphy = r_phy,
                .csid = csid0,
                .vfe_pix = vfe0_pix,
                .vcm = vcm,
            };
        }
    }

    if (front_sensor.valid() and csid1.valid() and vfe1_pix.valid() and vfe1_vid.valid()) {
        var f_phy: EntityRef = .{};
        if (findLinkedSink(mfd, front_sensor)) |phy_id| {
            for (csiphys[0..csiphy_count]) |p| {
                if (p.id == phy_id) {
                    f_phy = p;
                    break;
                }
            }
        }
        if (f_phy.valid()) {
            topo.front = .{
                .valid = true,
                .video_minor = vfe1_vid.minor,
                .sensor = front_sensor,
                .csiphy = f_phy,
                .csid = csid1,
                .vfe_pix = vfe1_pix,
                .vcm = .{},
            };
        }
    }

    topo.discovered = topo.rear.valid or topo.front.valid;
    return topo;
}

fn setupLink(media_fd: i32, src_ent: u32, src_pad: u16, sink_ent: u32, sink_pad: u16, enable: bool) bool {
    var link: MediaLinkDesc = std.mem.zeroes(MediaLinkDesc);
    link.source.entity = src_ent;
    link.source.index = src_pad;
    link.sink.entity = sink_ent;
    link.sink.index = sink_pad;
    link.flags = if (enable) MEDIA_LNK_FL_ENABLED else 0;
    return rawIoctl(media_fd, MEDIA_IOC_SETUP_LINK, @intFromPtr(&link)) == 0;
}

fn disableStaleCsidLinks(media_fd: i32, csid: EntityRef) void {
    if (!csid.valid() or csid.links == 0 or csid.links > 64 or csid.pads > 16) return;
    var pads_buf: [16]MediaPadDesc = undefined;
    var links_buf: [64]MediaLinkDesc = undefined;
    var le: MediaLinksEnum = .{
        .entity = csid.id,
        .pads = &pads_buf,
        .links = &links_buf,
    };
    if (rawIoctl(media_fd, MEDIA_IOC_ENUM_LINKS, @intFromPtr(&le)) < 0) return;
    for (0..csid.links) |i| {
        const l = links_buf[i];
        if ((l.flags & MEDIA_LNK_FL_ENABLED) != 0 and (l.flags & MEDIA_LNK_FL_IMMUTABLE) == 0 and l.source.index != 5) {
            _ = setupLink(media_fd, l.source.entity, l.source.index, l.sink.entity, l.sink.index, false);
        }
    }
}

fn setSubdevFmt(ent: EntityRef, pad: u32, w: u32, h: u32, code: u32) bool {
    var path_buf: [64]u8 = undefined;
    const p = resolveDevPath(ent.major, ent.minor, &path_buf) orelse return false;
    const fd = openRdwr(p);
    if (fd < 0) return false;
    defer _ = linux.close(fd);

    var fmt: V4l2SubdevFormat = std.mem.zeroes(V4l2SubdevFormat);
    fmt.which = V4L2_SUBDEV_FORMAT_ACTIVE;
    fmt.pad = pad;
    fmt.format.width = w;
    fmt.format.height = h;
    fmt.format.code = code;
    fmt.format.field = V4L2_FIELD_NONE;
    return rawIoctl(fd, VIDIOC_SUBDEV_S_FMT, @intFromPtr(&fmt)) == 0;
}

pub fn ensureRouted(nodes: CamNodes, is_rear: bool, out_w: u32, out_h: u32) bool {
    if (!nodes.valid) return false;
    const mfd = openRdwr("/dev/media0");
    if (mfd < 0) return false;
    defer _ = linux.close(mfd);

    var sens_w: u32 = 3264;
    var sens_h: u32 = 2448;
    var bayer_code: u32 = MEDIA_BUS_FMT_SRGGB10_1X10;
    if (is_rear) {
        bayer_code = MEDIA_BUS_FMT_SBGGR10_1X10;
        if (out_w * 3 <= out_h * 4 + 64) {
            sens_w = 2104;
            sens_h = 1560;
        } else {
            sens_w = 2080;
            sens_h = 1170;
        }
    }

    disableStaleCsidLinks(mfd, nodes.csid);
    _ = setupLink(mfd, nodes.csiphy.id, 1, nodes.csid.id, 0, true);
    _ = setupLink(mfd, nodes.csid.id, 5, nodes.vfe_pix.id, 0, true);

    _ = setSubdevFmt(nodes.sensor, 0, sens_w, sens_h, bayer_code);
    _ = setSubdevFmt(nodes.csiphy, 0, sens_w, sens_h, bayer_code);
    _ = setSubdevFmt(nodes.csiphy, 1, sens_w, sens_h, bayer_code);
    _ = setSubdevFmt(nodes.csid, 0, sens_w, sens_h, bayer_code);
    _ = setSubdevFmt(nodes.csid, 5, sens_w, sens_h, bayer_code);
    _ = setSubdevFmt(nodes.vfe_pix, 0, sens_w, sens_h, bayer_code);
    return setSubdevFmt(nodes.vfe_pix, 1, out_w, out_h, MEDIA_BUS_FMT_YUYV8_1_5X8);
}
