const std = @import("std");
const ctrl = @import("controls.zig");
pub const Pcm = [2]i16;
pub const Frames = []align(1) const Pcm;
pub const factory = blk: {
    var data: [21]Frames = undefined;
    for (0..21) |i| {
        const bytes = @embedFile(std.fmt.comptimePrint("assets/{d}.pcm", .{i}));
        data[i] = @ptrCast(bytes[0..bytes.len]);
    }
    break :blk data;
};
pub const names = [_][]const u8{ "Kick", "Snare", "Clap", "Rim", "Closed hat", "Open hat", "Maracas", "Cymbal", "Low tom", "Mid tom", "Hi tom", "Cowbell", "Low conga", "Hi conga", "Claves", "Cloud" };
pub const scales = [_][]const u8{
    &.{ 0, 1, 3, 5, 7, 8, 10 }, &.{ 0, 1, 3, 5, 6, 8, 10 }, &.{ 0, 2, 3, 5, 7, 8, 11 }, &.{ 0, 1, 4, 5, 7, 8, 10 }, &.{ 0, 1, 4, 5, 7, 8, 11 },
    &.{ 0, 2, 3, 7, 8 },        &.{ 0, 1, 5, 6, 10 },       &.{ 0, 1, 5, 7, 10 },       &.{ 0, 2, 3, 5, 7, 8, 10 }, &.{ 0, 2, 3, 5, 7, 9, 10 },
    &.{ 0, 2, 4, 6, 7, 9, 11 },
};
pub fn midi(scale: usize, root: usize, deg: usize) usize {
    const s = scales[scale];
    return 36 + root + s[deg % s.len] + 12 * (deg / s.len);
}
pub fn chord(n: usize, r: usize, extra: bool) u32 {
    const step: usize = if (n == 7) 2 else 1;
    var mask: u32 = 0;
    for (0..@as(usize, if (extra) 4 else 3)) |i| mask |= @as(u32, 1) << @intCast(n + r % n + step * i);
    return mask;
}
/// A loose chord for "new chord": a triad on a likely degree, often with one or two colour notes.
pub fn randomChord(n: usize, r: anytype) u32 {
    const seven = n == 7;
    const roots: []const usize = if (seven) &.{ 0, 0, 0, 1, 3, 5, 6, 4 } else &.{ 0, 0, 1, 3 };
    const step: usize = if (seven) 2 else 1;
    const root = roots[r.pick(roots.len)] + n * (if (r.next() < 0.3) @as(usize, 2) else 1);
    var degrees = [_]usize{ root, root + step, root + 2 * step, root, root };
    if (r.next() < 0.7) degrees[3] = root + if (seven) ([_]usize{ 6, 1, 8, 7 })[r.pick(4)] else ([_]usize{ 3, n + 1, n })[r.pick(3)];
    if (r.next() < 0.35) degrees[4] = root + n + ([_]usize{ 2 * step, step, 1 })[r.pick(3)];
    if (r.next() < 0.4) degrees[0] -= n;
    return degreeMask(n, &degrees);
}
fn degreeMask(n: usize, degrees: []const usize) u32 {
    var mask: u32 = 0;
    for (degrees) |d| if (d <= 4 * n) {
        mask |= @as(u32, 1) << @intCast(d);
    };
    return mask;
}
/// Eight chords following a progression that suits the scale.
pub fn progression(n: usize, r: anytype) [8]u32 {
    const long = [_][8]u8{ .{ 0, 0, 5, 5, 3, 3, 4, 4 }, .{ 0, 5, 3, 4, 0, 5, 3, 6 }, .{ 0, 1, 0, 6, 5, 6, 1, 0 }, .{ 0, 3, 0, 4, 5, 3, 1, 0 }, .{ 0, 6, 5, 6, 0, 6, 5, 4 }, .{ 0, 0, 1, 1, 5, 5, 6, 6 } };
    const short = [_][8]u8{ .{ 0, 0, 3, 3, 1, 1, 4, 0 }, .{ 0, 1, 3, 1, 0, 4, 3, 1 }, .{ 0, 2, 0, 3, 1, 3, 4, 0 } };
    const roots = if (n == 7) long[r.pick(long.len)] else short[r.pick(short.len)];
    const step: usize = if (n == 7) 2 else 1;
    var out: [8]u32 = undefined;
    for (&out, roots) |*mask, degree| {
        const root = degree % n + n;
        var degrees = [_]usize{ root, root + step, root + 2 * step, root };
        if (r.next() < 0.6) degrees[3] = root + if (n == 7) @as(usize, 6) else 3;
        if (r.next() < 0.3) degrees[0] -= n;
        mask.* = degreeMask(n, &degrees);
    }
    return out;
}
/// Names the chord from its lowest note, for example "Em7". Empty when no notes are held.
pub fn chordName(mask: u32, scale: usize, root: usize, buf: []u8) []const u8 {
    if (mask == 0) return "";
    const base = midi(scale, root, @ctz(mask));
    var has: [12]bool = @splat(false);
    for (0..32) |d| if (mask & (@as(u32, 1) << @intCast(d)) != 0) {
        has[(midi(scale, root, d) - base) % 12] = true;
    };
    const minor = has[3];
    const major = !minor and has[4];
    const quality: []const u8 = if (minor) if (has[6] and !has[7]) "dim" else "m" else if (major) if (has[8] and !has[7]) "+" else "" else if (has[2]) "sus2" else if (has[5]) "sus4" else "5";
    const seventh: []const u8 = if (has[10]) "7" else if (has[11]) "maj7" else "";
    return std.fmt.bufPrint(buf, "{s}{s}{s}", .{ ctrl.notes[base % 12], quality, seventh }) catch "";
}
// All disk fields have fixed widths. Audio is 44.1 kHz signed stereo PCM.
pub const Pad = extern struct {
    sound: u8, // 0..14 kit, 15 cloud, 16 user sample, 17 choked slice
    level: u8,
    pitch: i8 = 0,
    decay: u8 = 100,
    pan: i8 = 0,
    send: u8,
    mute: u8 = 0,
    steps: [16]u8 = @splat(0),
    rat: [16]u8 = @splat(1),
    pub fn init(i: usize) Pad {
        const levels = [_]u8{ 95, 75, 70, 60, 45, 42, 40, 38, 80, 78, 75, 50, 70, 68, 55, 90 };
        const sends = [_]u8{ 0, 12, 18, 10, 5, 8, 8, 30, 15, 15, 15, 12, 15, 15, 20, 0 };
        return .{ .sound = @intCast(i), .level = levels[i], .send = sends[i], .decay = if (i == 15) 50 else 100 };
    }
};
pub const Pattern = extern struct {
    keys: u32 = chord(7, 0, true),
    prog: [8]u32 = blk: {
        var a: [8]u32 = undefined;
        for ([_]usize{ 0, 0, 5, 5, 3, 3, 4, 4 }, 0..) |r, i| a[i] = chord(7, r, i % 2 == 0);
        break :blk a;
    },
    pads: [16]Pad = blk: {
        var p: [16]Pad = undefined;
        for (&p, 0..) |*pad, i| pad.* = Pad.init(i);
        p[0].steps[0] = 2;
        p[0].steps[10] = 1;
        p[1].steps[4] = 1;
        p[1].steps[12] = 1;
        for (0..7) |i| p[4].steps[i * 2] = if (i % 2 == 0) 2 else 1;
        p[5].steps[14] = 1;
        p[15].steps[6] = 1;
        break :blk p;
    },
    bars: u8 = 255,
    gate: [16]u8 = .{ 1, 0, 0, 1, 0, 0, 1, 0, 1, 0, 0, 1, 0, 1, 1, 0 },
    repeat: [16]u8 = @splat(0),
    cv: [8]i8 = .{ 60, -20, 90, -70, 30, 0, -50, 80 },
    routes: [10]u8 = @splat(0),
    amount: [10]i8 = .{ 50, 50, 50, 50, 50, 50, 35, 50, 50, 50 },
    reserved: [3]u8 = @splat(0),
    pub fn valid(p: *const Pattern) bool {
        if (p.bars == 0) return false;
        for (p.pads) |pad| {
            if (pad.sound > 17 or pad.level > 150 or @abs(pad.pitch) > 24 or pad.decay < 5 or pad.decay > 100 or @abs(pad.pan) > 100 or pad.send > 100 or pad.mute > 1) return false;
            for (pad.steps, pad.rat) |v, r| if (v > 2 or r < 1 or r > 4) return false;
        }
        for (p.gate, p.repeat) |g, r| if (g > 1 or r > 1) return false;
        for (p.cv) |v| if (@abs(v) > 100) return false;
        for (p.amount) |v| if (@abs(v) > 100) return false;
        return true;
    }
};
// End is exclusive. A zero end selects the entire pad sample.
// Source 0..5 references immutable factory PCM, 6 the retained pad sample.
pub const Region = extern struct {
    start: u32 = 0,
    end: u32 = 0,
    source: u8 = 6,
    reverse: u8 = 0,
    fade: u8 = 0,
    protected: u8 = 0,
};
pub const Lock = extern struct {
    mask: u8 = 0,
    position: u8 = 0,
    size: u8 = 60,
    pitch: i8 = 0,
    reverse: u8 = 0,
};
pub const Cuts = extern struct {
    source: u32 = 7,
    points: [17]u32 = @splat(0),
};
pub const Extras = extern struct {
    cuts: Cuts = .{},
    regions: [16]Region = @splat(.{}),
    locks: [16]Lock = @splat(.{}),
    pub fn valid(x: *const Extras) bool {
        const cuts = &x.cuts;
        if (cuts.source > 7 or cuts.points[0] != 0 or cuts.points[16] > 60 * 44100) return false;
        if (cuts.source < 7) for (1..17) |i| {
            if (cuts.points[i] <= cuts.points[i - 1]) return false;
        };
        for (x.regions) |r| if (r.source > 6 or r.protected > 1 or r.reverse > 1 or r.fade > 100 or r.end > 44100 * 60 or (if (r.end == 0) r.start != 0 else r.start >= r.end)) return false;
        for (x.locks) |l| if (l.mask > 15 or l.position > 100 or l.size > 100 or @abs(l.pitch) > 24 or l.reverse > 1) return false;
        return true;
    }
};
pub const Patch = extern struct {
    extra: Extras = .{},
    values: ctrl.Values = ctrl.defaults,
    pattern: Pattern = .{},
    pub fn valid(s: *const Patch) bool {
        for (s.values, ctrl.specs) |v, spec| if (v < spec.min or v > spec.max) return false;
        return s.pattern.valid() and s.extra.valid();
    }
};
pub const Samples = [17]?*Sample;
pub fn retain(samples: Samples) Samples {
    for (samples) |sample| if (sample) |b| {
        b.refs += 1;
    };
    return samples;
}
pub fn releaseAll(samples: *Samples) void {
    for (samples) |*sample| {
        if (sample.*) |b| b.release();
        sample.* = null;
    }
}
pub const Bank = struct {
    slots: [8]Patch = @splat(.{}),
    used: u32 = 0,
    full: u32 = 0,
    names: [8][24]u8 = @splat(@splat(0)),
    audio: [8]Samples = @splat(@splat(null)),
    pub fn clear(b: *Bank) void {
        for (&b.audio) |*a| releaseAll(a);
    }
};

pub const alloc = std.heap.page_allocator;
pub const Sample = struct {
    refs: usize = 1,
    trimmed: bool = false,
    pcm: []Pcm,
    name: [32]u8 = @splat(0),
    pub fn create(n: usize) !*Sample {
        const s = try alloc.create(Sample);
        errdefer alloc.destroy(s);
        s.* = .{ .pcm = try alloc.alloc(Pcm, n) };
        return s;
    }
    pub fn release(s: *Sample) void {
        s.refs -= 1;
        if (s.refs == 0) {
            alloc.free(s.pcm);
            alloc.destroy(s);
        }
    }
};
pub const Snapshot = struct {
    pattern: Pattern = .{},
    extra: Extras = .{},
    samples: Samples = @splat(null),
    pub fn padFrames(s: *const Snapshot, i: usize) Frames {
        const sound = s.pattern.pads[i].sound;
        if (sound < 15) return factory[6 + sound];
        if (sound == 15) return &.{};
        const r = s.extra.regions[i];
        const data: Frames = if (r.source < 6) factory[r.source] else (s.samples[i] orelse return &.{}).pcm;
        if (r.end == 0) return data;
        if (r.end > data.len or r.start >= r.end) return &.{};
        return data[r.start..r.end];
    }
    pub fn assign(s: *Snapshot, i: usize, source: usize, start: usize, end: usize, choke: bool) void {
        const old = s.extra.regions[i];
        if (old.protected != 0 or start >= end or end > s.texture(source).len) return;
        const b = if (source == 6) s.samples[16] else null;
        if (b) |sample| sample.refs += 1;
        s.replace(i, b);
        s.pattern.pads[i].sound = if (choke) 17 else 16;
        s.pattern.pads[i].decay = 100;
        s.extra.regions[i] = .{ .source = @intCast(source), .start = @intCast(start), .end = @intCast(end), .fade = if (old.end == 0) 4 else old.fade, .reverse = old.reverse };
    }
    pub fn replace(s: *Snapshot, i: usize, new: ?*Sample) void {
        if (s.samples[i]) |old| old.release();
        s.samples[i] = new;
    }
    pub fn clear(s: *Snapshot) void {
        for (0..17) |i| s.replace(i, null);
    }
    pub fn texture(s: *const Snapshot, i: usize) Frames {
        if (i < 6) return factory[i];
        return if (s.samples[16]) |sample| sample.pcm else &.{};
    }
};
// Producer and consumer each own one slot. Only the main thread changes
// reference counts, and can reclaim an old slot only after the block ends.
pub const Exchange = struct {
    slots: [3]Snapshot = @splat(.{}),
    front: u8 = 0,
    back: u8 = 1,
    middle: std.atomic.Value(u8) = .init(2),
    pub fn publish(x: *Exchange, s: *const Snapshot) void {
        const slot = &x.slots[x.back];
        slot.clear();
        slot.* = s.*;
        _ = retain(slot.samples);
        x.back = x.middle.swap(x.back | 4, .acq_rel) & 3;
    }
    pub fn take(x: *Exchange) *const Snapshot {
        if (x.middle.load(.acquire) & 4 != 0) x.front = x.middle.swap(x.front, .acq_rel) & 3;
        return &x.slots[x.front];
    }
};
