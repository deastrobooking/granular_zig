pub const Edit = struct { id: u32, value: i32 };
const std = @import("std");
const ctrl = @import("controls.zig");
const Id = ctrl.Id;
const project = @import("project.zig");
const Instance = @import("plugin.zig").Instance;
const Screen = @import("screen.zig");
const Editor = @This();
const analysis = @import("analysis.zig");
const blue = 0x54caff;
const mint = 0x68edbb;
const hot = 0xff678a;
const violet = 0xbfa9ff;
const gold = 0xffc268;
const white = 0xe6efff;
const muted = 0x99abc7;
const bg = 0x090d18;
const panel = 0x151e30;
const edge = 0x293652;
const titles = [_][]const u8{ "Cloud", "Beats", "Pitch", "Motion", "Rack", "FX", "Slices", "Steps", "Bank" };
const colors = [_]u32{ blue, hot, violet, mint, gold, blue, mint, hot, violet };
fn int(v: anytype) i32 {
    return @intCast(v);
}
fn index(v: anytype) usize {
    return @intCast(v);
}
fn bit(i: usize) u32 {
    return @as(u32, 1) << @intCast(i);
}
fn num(buf: []u8, n: anytype) []const u8 {
    return std.fmt.bufPrint(buf, "{d}", .{n}) catch "";
}
fn val(p: *Instance, id: Id) i32 {
    return p.get(@backingInt(id));
}
fn set(p: *Instance, id: Id, v: i32) void {
    p.set(@backingInt(id), v, false);
}
const wave_drag = 200;
const Drag = struct { x: i32, width: i32, min: i32, max: i32, id: usize };
screen: Screen = .{},
tab: usize = 0,
selected: usize = 0,
bar: usize = 0,
arm: bool = false,
full: bool = true,
pending: ?*project.Sample = null,
destination: usize = 16,
cut: [17]usize = @splat(0),
source_ptr: usize = 0,
wave_source: usize = 0,
rename: ?usize = null,
draft: [24]u8 = @splat(0),
zoom: usize = 1,
view_start: usize = 0,
part: usize = 0,
boundary: usize = 1,
step: usize = 0,
prev_len: usize = 0,
record: bool = false,
swap: bool = false,
open: ?usize = null,
message: []const u8 = "",
rng: @import("engine.zig").Random = .{},
mx: i32 = -1,
my: i32 = -1,
right: bool = false,
drag: ?Drag = null,
peaks: [960][2]i32 = @splat(.{ 0, 0 }),
previous: usize = 0,
fn hit(e: *Editor, x: i32, y: i32, w: i32, h: i32) bool {
    return e.mx >= x and e.my >= y and e.mx < x + w and e.my < y + h;
}
fn small(e: *Editor, x: i32, y: i32, color: u32, str: []const u8) void {
    e.screen.tiny(x - int(str.len) * 3, y - 3, color, str);
}
fn button(e: *Editor, x: i32, y: i32, w: i32, h: i32, text: []const u8, lit: bool, color: u32) bool {
    const s = &e.screen;
    s.chunk(x, y, w, h, if (lit) color else edge);
    if (!lit) s.chunk(x + 1, y + 1, w - 2, h - 2, panel);
    const ink = if (lit) bg else color;
    if (w >= int(text.len) * 12 + 10 and h >= 28 and w != 85 and w != 33) s.center(x + @divTrunc(w, 2), y + @divTrunc(h, 2), ink, text) else e.small(x + @divTrunc(w, 2), y + @divTrunc(h, 2), ink, text);
    return e.hit(x, y, w, h);
}
fn toggle(e: *Editor, p: *Instance, id: Id, x: i32, w: i32, color: u32) void {
    const v = val(p, id);
    if (e.button(x, 15, w, 36, ctrl.specs[@backingInt(id)].name, v != 0, color)) set(p, id, 1 - v);
}
fn readout(id: Id, v: i32, buf: []u8) []const u8 {
    const x = @as(f32, @floatFromInt(v)) * 0.01;
    if (id == .sample_root) return std.fmt.bufPrint(buf, "{s}{d}", .{ ctrl.notes[index(v) % 12], @divTrunc(v, 12) - 1 }) catch "";
    const ms: f32 = switch (id) {
        .size => 10 * @exp2(5.643856 * x),
        .attack, .decay, .release => 2 * @exp2(10.96578 * x),
        .time => 50 + 1200 * x,
        else => 0,
    };
    if (ms > 0) return std.fmt.bufPrint(buf, "{d}ms", .{@as(u32, @intFromFloat(@round(ms)))}) catch "";
    return switch (id) {
        .density => std.fmt.bufPrint(buf, "{d}/s", .{@as(u32, @intFromFloat(@round(2 * @exp2(5.906891 * x))))}) catch "",
        .cutoff => std.fmt.bufPrint(buf, "{d}Hz", .{@as(u32, @intFromFloat(@round(200 * @exp2(6.643856 * x))))}) catch "",
        .rate1, .rate2 => std.fmt.bufPrint(buf, "{d:.2}Hz", .{@as(f32, 0.02) * @exp2(9.22882 * x)}) catch "",
        .speed => std.fmt.bufPrint(buf, "{d:.2}x", .{x}) catch "",
        .tap => num(buf, 3 + @divTrunc(v * 22, 100)),
        else => num(buf, v),
    };
}
fn slider(e: *Editor, p: *Instance, id: usize, x: i32, y: i32, w: i32, name: []const u8, v: i32, min: i32, max: i32, color: u32) void {
    const s = &e.screen;
    s.chunk(x, y, w, 46, panel);
    var buf: [32]u8 = undefined;
    const str = if (id < ctrl.specs.len) readout(@fromBackingInt(@intCast(id)), v, &buf) else num(&buf, v);
    if (w < 100) {
        e.small(x + @divTrunc(w, 2), y + 8, muted, name);
        e.small(x + @divTrunc(w, 2), y + 20, white, str);
    } else {
        s.tiny(x + 10, y + 8, muted, name);
        if (int(name.len) * 6 + int(str.len) * 12 + 26 > w) s.tiny(x + w - 9 - int(str.len) * 6, y + 8, white, str) else s.text(x + w - 10 - int(str.len) * 12, y + 6, white, str);
    }
    const f = @divTrunc((w - 22) * (v - min), max - min);
    const start = if (min < 0) @divTrunc(w - 22, 2) else 0;
    s.rect(x + 11, y + 31, w - 22, 3, edge);
    s.rect(x + 11 + @min(f, start), y + 31, @intCast(@abs(f - start)), 3, color);
    s.chunk(x + 8 + f, y + 26, 6, 13, color);
    if (e.hit(x, y, w, 46)) {
        if (e.right and id < ctrl.specs.len) {
            p.set(id, ctrl.specs[id].initial, false);
            return;
        }
        e.drag = .{ .x = x + 11, .width = w - 22, .min = min, .max = max, .id = id };
        e.move(p, e.mx, e.my);
    }
}
fn control(e: *Editor, p: *Instance, id: Id, x: i32, y: i32, w: i32, color: u32) void {
    const i = @backingInt(id);
    const spec = ctrl.specs[i];
    const v = p.get(i);
    if (spec.labels) |labels| {
        const s = &e.screen;
        s.chunk(x, y, w, 46, panel);
        s.tiny(x + 10, y + 7, muted, spec.name);
        const str = labels[index(v)];
        if (int(str.len) * 12 < w - 28) s.text(x + 10, y + 23, color, str) else s.tiny(x + 10, y + 26, color, str);
        s.tiny(x + w - 15, y + 26, color, ">");
        if (e.hit(x, y, w, 46)) set(p, id, @mod(v + if (e.right) @as(i32, -1) else 1, spec.max + 1));
    } else e.slider(p, i, x, y, w, spec.name, v, spec.min, spec.max, color);
}
fn row(e: *Editor, p: *Instance, y: i32, ids: []const Id, color: u32) void {
    const spacing = @divTrunc(966, int(ids.len));
    for (ids, 0..) |id, i| e.control(p, id, 20 + int(i) * spacing, y, spacing - 6, color);
}
pub fn move(e: *Editor, p: *Instance, x: i32, y: i32) void {
    const d = e.drag orelse return;
    const v = d.min + @divTrunc(std.math.clamp(x - d.x, 0, d.width) * (d.max - d.min) + @divTrunc(d.width, 2), d.width);
    if (d.id == 201) {
        const frame = e.view_start + index(std.math.clamp(x - 20, 0, 960)) * e.prev_len / 960;
        const j = e.boundary;
        if (e.cut[16] < 32 or e.wave_source != val(p, .source)) return;
        e.cut[j] = std.math.clamp(frame, e.cut[j - 1] + 1, e.cut[j + 1] - 1);
        e.keepCuts(p);
        p.publish();
        return;
    }
    if (d.id == wave_drag) {
        const offset = @divTrunc(int(p.status.offset.load(.monotonic)) + 50, 100);
        set(p, .position, @mod(v - offset, 100));
        set(p, .spray, @divTrunc(std.math.clamp(252 - y, 0, 160) * 100, 160));
        return;
    }
    if (d.id < ctrl.specs.len) {
        p.set(d.id, v, true);
        return;
    }
    const pat = &p.edit.pattern;
    const pad = &pat.pads[e.selected];
    switch (d.id) {
        130 => p.edit.extra.regions[e.selected].fade = @intCast(v),
        131 => {
            p.edit.extra.locks[e.step].position = @intCast(v);
            p.edit.extra.locks[e.step].mask |= 1;
        },
        132 => {
            p.edit.extra.locks[e.step].size = @intCast(v);
            p.edit.extra.locks[e.step].mask |= 2;
        },
        133 => {
            p.edit.extra.locks[e.step].pitch = @intCast(v);
            p.edit.extra.locks[e.step].mask |= 4;
        },
        100 => pad.level = @intCast(v),
        101 => pad.pitch = @intCast(v),
        102 => pad.decay = @intCast(v),
        103 => pad.pan = @intCast(v),
        104 => pad.send = @intCast(v),
        110...117 => pat.cv[d.id - 110] = @intCast(v),
        120...129 => pat.amount[d.id - 120] = @intCast(v),
        else => {},
    }
    p.publish();
}
pub fn finish(e: *Editor, p: *Instance) void {
    e.drag = null;
    p.finish();
    p.history.commit(p);
    p.hold.store(false, .release);
}
pub fn press(e: *Editor, p: *Instance, x: i32, y: i32, right: bool) void {
    e.finish(p);
    e.rename = null;
    e.mx = x;
    e.my = y;
    e.right = right;
    e.message = "";
    if (e.pending) |sample| {
        if (e.hit(715, 701, 125, 28)) {
            e.pending = null;
            e.loaded(p, e.destination, sample);
        } else if (e.hit(850, 701, 130, 28)) {
            e.pending = null;
            sample.release();
        }
        e.mx = -1;
        e.my = -1;
        return;
    }
    if (e.hit(540, 701, 84, 28) or e.hit(632, 701, 84, 28)) {
        p.history.travel(p, x >= 632);
        e.previous = 0;
        e.mx = -1;
        e.my = -1;
        return;
    }
    p.history.begin(p);
    const before = p.edit.pattern;
    const extra = p.edit.extra;
    e.draw(p);
    e.mx = -1;
    e.my = -1;
    if (!std.meta.eql(before, p.edit.pattern) or !std.meta.eql(extra, p.edit.extra)) p.publish();
    if (e.drag == null) p.history.commit(p);
}
pub fn loaded(e: *Editor, p: *Instance, i: usize, sample: *project.Sample) void {
    p.history.begin(p);
    defer p.history.commit(p);
    p.edit.replace(i, sample);
    if (i == 16) {
        set(p, .source, 6);
        set(p, .sample_root, 60);
        set(p, .fine, 0);
        e.source_ptr = 0;
        p.edit.extra.cuts = .{};
        e.previous = 0;
    } else {
        p.edit.pattern.pads[i].sound = 16;
        p.edit.extra.regions[i] = .{};
    }
    p.publish();
    e.message = "Sample loaded";
}
fn play(e: *Editor, p: *Instance, i: usize) void {
    if (e.swap) {
        std.mem.swap(project.Region, &p.edit.extra.regions[i], &p.edit.extra.regions[e.selected]);
        std.mem.swap(project.Pad, &p.edit.pattern.pads[i], &p.edit.pattern.pads[e.selected]);
        std.mem.swap(?*project.Sample, &p.edit.samples[i], &p.edit.samples[e.selected]);
        e.swap = false;
        p.publish();
    }
    e.selected = i;
    _ = p.pads.fetchOr(bit(i), .release);
    const step = p.status.step.load(.monotonic);
    if (e.record and step >= 0) {
        p.edit.pattern.pads[i].steps[index(step)] = 1;
        p.publish();
    }
}
pub fn key(e: *Editor, p: *Instance, k: u16, down: bool) bool {
    if (k == 17) {
        p.hold.store(down, .release);
        return true;
    }
    if (e.tab == 1) for ([_]u16{ 6, 7, 8, 9, 0, 1, 2, 3, 12, 13, 14, 15, 18, 19, 20, 21 }, 0..) |code, i| {
        if (code == k) {
            if (down and e.pending == null) {
                e.finish(p);
                p.history.begin(p);
                e.play(p, i);
                p.history.commit(p);
            }
            return true;
        }
    };
    return false;
}
fn keepCuts(e: *Editor, p: *Instance) void {
    p.edit.extra.cuts.source = @intCast(e.wave_source);
    for (&p.edit.extra.cuts.points, e.cut) |*d, v| d.* = @intCast(v);
}
fn wave(e: *Editor, p: *Instance) void {
    const s = &e.screen;
    const source = index(val(p, .source));
    const data = p.edit.texture(source);
    e.wave_source = source;
    if (e.source_ptr != @intFromPtr(data.ptr) or e.cut[16] != data.len) {
        e.source_ptr = @intFromPtr(data.ptr);
        e.part = 0;
        e.zoom = 1;
        e.view_start = 0;
    }
    const saved = &p.edit.extra.cuts;
    if (saved.source == source and saved.points[16] == data.len) {
        for (&e.cut, saved.points) |*dest, frame| dest.* = frame;
    } else e.cut = analysis.markers(data, false);
    const editing = e.tab == 6 and data.len >= 32;
    const width = if (editing) data.len / e.zoom else data.len;
    const start = if (editing) @min(e.view_start, data.len - width) else 0;
    const pcm = data[start..][0..width];
    if (e.previous != @intFromPtr(pcm.ptr) or e.prev_len != pcm.len) {
        e.prev_len = pcm.len;
        e.previous = @intFromPtr(pcm.ptr);
        for (&e.peaks, 0..) |*pair, i| {
            var lo: i32 = 0;
            var hi: i32 = 0;
            for (pcm[i * pcm.len / 960 .. (i + 1) * pcm.len / 960]) |frame| {
                lo = @min(lo, frame[0]);
                hi = @max(hi, frame[0]);
            }
            pair.* = .{ @divTrunc(-lo * 72, 32768), @divTrunc(hi * 72, 32768) };
        }
    }
    s.rect(20, 65, 960, 188, 0x0e1626);
    const cursor = @divTrunc(int(p.status.pos.load(.monotonic)) * 960, 10000);
    const radius = @divTrunc(val(p, .spray) * 480, 100);
    for (e.peaks, 0..) |pair, i| {
        const x = int(i);
        const d = @abs(x - cursor);
        const frame = start + i * width / 960;
        const active = if (editing) frame >= e.cut[e.part] and frame < e.cut[e.part + 1] else @min(d, 960 - d) <= radius;
        if (active) s.rect(x + 20, 93, 1, 148, 0x112d43);
        if (i % 60 == 0) s.rect(x + 20, 93, 1, 148, edge);
        s.rect(x + 20, 166 - pair[1], 1, 1 + pair[0] + pair[1], if (active) blue else 0x35618a);
    }
    if (editing) {
        for (e.cut, 0..) |frame, i| {
            if (frame < start or frame >= start + width) continue;
            const x = 20 + int((frame - start) * 960 / width);
            s.rect(x, 93, 2, 149, if (i == e.part or i == e.part + 1) mint else violet);
            s.rect(x, 93, 6, 7, white);
        }
        if (e.hit(20, 92, 960, 160)) {
            const frame = start + index(e.mx - 20) * width / 960;
            for (0..16) |i| if (frame >= e.cut[i] and frame < e.cut[i + 1]) {
                e.part = i;
                break;
            };
            e.boundary = std.math.clamp(if (frame - e.cut[e.part] < e.cut[e.part + 1] - frame) e.part else e.part + 1, 1, 15);
            if (e.right) e.listen(p) else e.drag = .{ .id = 201, .x = 20, .width = 960, .min = 0, .max = 100 };
        }
    } else {
        for (&p.status.dots, 0..) |*dot, i| {
            const n = dot.load(.monotonic);
            if (n == 0) continue;
            const x = 20 + @divTrunc(int(n - 1) * 960, 10000);
            const y = 121 + int(i * 47 % 92);
            s.chunk(x - 3, y - 3, 7, 7, if (i % 2 == 0) violet else blue);
            s.rect(x - 1, y - 1, 3, 3, white);
        }
        s.rect(20 + cursor, 93, 2, 148, white);
    }
    const title = if (source == 6) if (p.edit.samples[16]) |b| std.mem.sliceTo(&b.name, 0) else "Load a sample" else ctrl.specs[@backingInt(Id.source)].labels.?[source];
    s.text(32, 73, mint, title);
    s.tiny(603, 77, muted, if (editing) "Drag nearest cut   /   Right-click a slice to hear it" else "Tap to burst   /   X position   /   Y spray");
    if (!editing and e.hit(20, 92, 960, 160)) {
        e.drag = .{ .id = wave_drag, .min = 0, .max = 100, .width = 960, .x = 20 };
        e.move(p, e.mx, e.my);
        _ = p.pads.fetchOr(65536, .release);
    }
    const scale = index(val(p, .scale));
    const n = int(project.scales[scale].len) * 4 + 1;
    const pat = &p.edit.pattern;
    const keys = if (val(p, .lock) != 0) &pat.prog[e.bar] else &pat.keys;
    const live = p.status.keys.load(.monotonic);
    for (0..index(n)) |k| {
        const x = @divTrunc(int(k) * 960, n);
        const w = @divTrunc((int(k) + 1) * 960, n) - x;
        const note = project.midi(scale, index(val(p, .root)), k);
        if (e.button(20 + x, 261, w - 2, 29, ctrl.notes[note % 12], keys.* & bit(k) != 0, violet)) keys.* ^= bit(k);
        if (live & bit(k) != 0) s.rect(20 + x, 292, w - 2, 2, blue);
    }
}
fn section(e: *Editor, y: i32, text: []const u8, color: u32) void {
    e.screen.tiny(20, y, color, text);
    const left = 32 + int(text.len) * 6;
    e.screen.rect(left, y + 3, 980 - left, 1, edge);
}
pub fn draw(e: *Editor, p: *Instance) void {
    const s = &e.screen;
    @memset(&s.pixels, bg);
    for ([_]i32{ 6, 14, 22, 32, 18, 26, 14, 8 }, 0..) |h, i| s.chunk(20 + int(i) * 5, 33 - @divTrunc(h, 2), 3, h, blue);
    s.text(71, 19, white, "G R A I N");
    s.tiny(72, 40, muted, "GRANULAR SYNTH");
    e.toggle(p, .cloud, 209, 95, blue);
    e.toggle(p, .beats, 310, 95, hot);
    e.toggle(p, .host, 411, 131, mint);
    var buf: [32]u8 = undefined;
    s.text(566, 20, white, num(&buf, p.status.tempo.load(.monotonic)));
    s.tiny(568, 40, muted, "BPM");
    if (e.button(633, 15, 100, 36, "Repeat", p.hold.load(.monotonic), violet)) p.hold.store(true, .release);
    e.control(p, .master, 751, 10, 194, mint);
    const peak = int(p.status.peak.load(.monotonic));
    for (0..10) |i| s.rect(956, 50 - int(i) * 4, 24, 3, if (int(i) * 10 < peak) if (i >= 8) hot else mint else edge);
    e.wave(p);
    for (titles, 0..) |t, i| if (e.button(20 + int(i) * 107, 306, 103, 34, t, e.tab == i, colors[i])) {
        e.tab = i;
    };
    switch (e.tab) {
        0 => e.cloud(p),
        1 => e.beats(p),
        2 => e.pitch(p),
        3 => e.motion(p),
        4 => e.rack(p),
        5 => e.effects(p),
        6 => e.slices(p),
        7 => e.steps(p),
        else => e.bankPage(p),
    }
    s.rect(20, 685, 960, 1, edge);
    if (e.pending) |sample| {
        var text: [96]u8 = undefined;
        s.text(20, 708, mint, std.fmt.bufPrint(&text, "{s}  {d:.2}s  {s}", .{ std.mem.sliceTo(&sample.name, 0), @as(f32, @floatFromInt(sample.pcm.len)) / 44100, if (sample.trimmed) @as([]const u8, "TRIMMED") else "READY" }) catch "");
        _ = e.button(715, 701, 125, 28, "Import", true, mint);
        _ = e.button(850, 701, 130, 28, "Cancel", false, hot);
        return;
    }
    if (e.button(20, 701, 78, 28, if (e.arm) "Pick" else "Save", e.arm, mint)) e.arm = !e.arm;
    for (0..8) |i| {
        const used = p.bank.used & bit(i) != 0;
        if (e.button(108 + int(i) * 38, 701, 33, 28, num(&buf, i + 1), used, violet)) {
            if (e.right) {
                p.clearSlot(i);
                p.publish();
            } else if (e.arm) {
                p.storeSlot(i, e.full);
                p.publish();
                e.arm = false;
            } else if (used) {
                p.recallSlot(i);
                p.publish();
            }
        }
    }
    if (e.button(423, 701, 98, 28, "Mutate", false, gold)) {
        for ([_]Id{ .position, .spray, .size, .density, .scan, .reverse, .width, .scatter, .cutoff, .rate1, .rate2, .reverb, .delay }) |id| set(p, id, int(e.rng.pick(85)) + 5);
    }
    _ = e.button(540, 701, 84, 28, "Undo", p.history.cursor > 0, blue);
    _ = e.button(632, 701, 84, 28, "Redo", p.history.cursor < p.history.len, blue);
    s.tiny(735, 711, muted, if (e.message.len != 0) e.message else if (e.full) "Save mode   /   Full sound" else "Save mode   /   Shared kit");
}
fn cloud(e: *Editor, p: *Instance) void {
    e.section(357, "01   /   Source", mint);
    e.control(p, .source, 20, 375, 230, mint);
    if (e.button(256, 375, 151, 46, "Load sound", false, mint)) e.open = 16;
    if (e.button(413, 375, 124, 46, "Forget", false, muted)) {
        p.edit.replace(16, null);
        p.edit.extra.cuts = .{};
        set(p, .sample_root, 60);
        set(p, .fine, 0);
        set(p, .source, 0);
        p.publish();
    }
    e.control(p, .level, 543, 375, 220, mint);
    e.control(p, .tap, 769, 375, 211, mint);
    e.section(438, "02   /   Grain cloud", blue);
    e.row(p, 455, &.{ .position, .spray, .size, .density, .scan, .freeze }, blue);
    e.row(p, 507, &.{ .fade_in, .fade_out, .reverse, .width, .transpose, .scatter }, blue);
    e.section(572, "03   /   Time stretch and rhythm", violet);
    e.row(p, 590, &.{ .stretch, .speed, .fit, .loop, .length, .grid, .seed }, violet);
    if (e.button(20, 647, 158, 26, "Clean stretch", false, violet)) {
        for ([_]Id{ .stretch, .mode, .transpose, .scatter, .spray, .size, .density, .fade_in, .fade_out, .reverse, .position }, [_]i32{ 1, 1, 0, 0, 2, 55, 82, 50, 50, 0, 0 }) |id, v| set(p, id, v);
    }
    e.screen.tiny(198, 657, muted, "Right-click sliders to reset   /   Right-click choices to go back   /   Rhythm loop follows clock");
}
fn slice(e: *Editor, p: *Instance, mode: enum { all, zone, grab }) void {
    const source = index(val(p, .source));
    const data = p.edit.texture(source);
    if (data.len < 32) {
        e.message = "Load a longer source";
        return;
    }
    const center = index(p.status.pos.load(.monotonic)) * data.len / 10000;
    const count: usize = if (mode == .grab) 1 else 16;
    const span = switch (mode) {
        .all => data.len,
        .zone => data.len * @max(34, index(val(p, .spray))) / 100,
        .grab => @min(30870, data.len / 2),
    };
    const start = @min(data.len - span, center -| (if (mode == .grab) 0 else span / 2));
    if (span < count) {
        e.message = "Source too short";
        return;
    }
    for (0..count) |i| p.edit.assign(if (mode == .grab) e.selected else i, source, start + i * span / count, start + (i + 1) * span / count, mode != .grab);
    p.publish();
}
fn beats(e: *Editor, p: *Instance) void {
    const s = &e.screen;
    const pat = &p.edit.pattern;
    var buf: [32]u8 = undefined;
    const now = p.status.step.load(.monotonic);
    for (&pat.pads, 0..) |*pad, i| {
        const x = 20 + int(i % 4) * 91;
        const y = 355 + int(3 - i / 4) * 46;
        const name = if (pad.sound == 17 or p.edit.extra.regions[i].source < 6) std.fmt.bufPrint(&buf, "Slice {d}", .{i + 1}) catch "Slice" else if (pad.sound >= 16) if (p.edit.samples[i]) |b| std.mem.sliceTo(&b.name, 0) else "Empty" else project.names[pad.sound];
        if (e.button(x, y, 85, 40, name[0..@min(12, name.len)], i == e.selected, if (pad.mute != 0) muted else hot)) e.play(p, i);
        if (now >= 0 and pad.steps[index(now)] != 0) s.rect(x, y + 37, 85, 3, white);
    }
    const pad = &pat.pads[e.selected];
    s.text(394, 356, hot, "Pad");
    s.text(445, 356, white, num(&buf, e.selected + 1));
    s.tiny(493, 360, muted, "Click for hit and accent   /   Right-click for ratchets");
    if (e.button(904, 351, 76, 24, "Record", e.record, hot)) e.record = !e.record;
    for (0..16) |i| {
        const x = 394 + int(i) * 37;
        const v = pad.steps[i];
        if (e.button(x, 382, 33, 32, num(&buf, i + 1), v != 0, if (v == 2) gold else if (v == 1) hot else muted)) {
            if (e.right) {
                pad.rat[i] = pad.rat[i] % 4 + 1;
                pad.steps[i] = @max(1, v);
            } else pad.steps[i] = (v + 1) % 3;
        }
        for (0..pad.rat[i]) |j| s.rect(x + 2 + int(j) * 7, 417, 5, 3, if (now == int(i)) white else if (v > 0) hot else edge);
        if (now == int(i)) s.rect(x, 377, 33, 3, white);
    }
    for ([_][]const u8{ "Clear", "Fill 4", "Dice", "<", ">", "New beat", "Clear all" }, 0..) |name, i| {
        if (e.button(394 + int(i) * 84, 430, 80, 24, name, false, hot)) switch (i) {
            0 => pad.steps = @splat(0),
            1 => {
                for (0..4) |j| pad.steps[j * 4] = 1;
            },
            2 => {
                for (&pad.steps) |*v| v.* = if (e.rng.next() < 0.28) @intCast(1 + e.rng.pick(2)) else 0;
            },
            3, 4 => {
                const old = pad.*;
                for (0..16) |j| {
                    const k = (j + @as(usize, if (i == 3) 1 else 15)) % 16;
                    pad.steps[j] = old.steps[k];
                    pad.rat[j] = old.rat[k];
                }
            },
            else => {
                for (&pat.pads) |*v| {
                    v.steps = @splat(0);
                    v.rat = @splat(1);
                }
                if (i == 5) for (0..16) |j| {
                    if (j % 4 == 0 or e.rng.next() < 0.12) pat.pads[0].steps[j] = 2;
                    if (j % 8 == 4) pat.pads[1 + e.rng.pick(2)].steps[j] = 1;
                    if (j % 2 == 0 or e.rng.next() < 0.25) pat.pads[4 + e.rng.pick(2)].steps[j] = 1;
                    if (e.rng.next() < 0.22) pat.pads[6 + e.rng.pick(10)].steps[j] = 1;
                };
            },
        };
    }
    for ([_][]const u8{ "Load pad", "Grab", "Restore", "Swap", "Chop 16", "Chop zone", "Sequence", "Kit reset", "Mute", "Hold T" }, 0..) |name, i| {
        if (e.button(394 + int(i % 5) * 118, 463 + int(i / 5) * 30, 113, 26, name, (i == 3 and e.swap) or (i == 8 and pad.mute != 0), mint)) switch (i) {
            0 => e.open = e.selected,
            1 => e.slice(p, .grab),
            2 => {
                p.edit.extra.regions[e.selected] = .{};
                pad.sound = @intCast(e.selected);
                p.edit.replace(e.selected, null);
                p.publish();
            },
            3 => e.swap = !e.swap,
            4 => e.slice(p, .all),
            5 => e.slice(p, .zone),
            6 => {
                for (&pat.pads, 0..) |*v, j| {
                    v.steps = @splat(0);
                    v.steps[j] = 1;
                }
            },
            7 => {
                for (&pat.pads, 0..) |*v, j| {
                    p.edit.extra.regions[j] = .{};
                    v.* = project.Pad.init(j);
                    p.edit.replace(j, null);
                }
                p.publish();
            },
            8 => pad.mute ^= 1,
            else => p.hold.store(true, .release),
        };
    }
    for ([_][]const u8{ "Level", "Pitch", "Decay", "Pan", "FX send" }, [_]i32{ pad.level, pad.pitch, pad.decay, pad.pan, pad.send }, [_]i32{ 0, -24, 5, -100, 0 }, [_]i32{ 150, 24, 100, 100, 100 }, 0..) |name, v, min, max, i| e.slider(p, 100 + i, 20 + int(i) * 121, 542, 115, name, v, min, max, hot);
    e.control(p, .bpm, 625, 542, 114, gold);
    e.control(p, .swing, 745, 542, 114, gold);
    e.control(p, .drums, 865, 542, 115, gold);
    for ([_]*[16]u8{ &pat.gate, &pat.repeat }, 0..) |lane, j| {
        const y = 602 + int(j) * 37;
        s.text(20, y + 7, if (j == 0) gold else violet, if (j == 0) "Gate" else "Stutter");
        for (lane, 0..) |*v, i| if (e.button(116 + int(i) * 54, y, 50, 28, num(&buf, i + 1), v.* != 0, if (now == int(i)) white else if (j == 0) gold else violet)) {
            v.* ^= 1;
        };
    }
}
fn pitch(e: *Editor, p: *Instance) void {
    const pat = &p.edit.pattern;
    const n = project.scales[index(val(p, .scale))].len;
    e.section(360, "01   /   Scale and grain pitch", violet);
    e.row(p, 380, &.{ .root, .scale, .mode, .transpose, .scatter }, violet);
    e.section(448, "02   /   Harmony", blue);
    e.row(p, 468, &.{ .chord, .drift, .lock, .span }, blue);
    var buf: [32]u8 = undefined;
    for (0..8) |i| {
        const x = 20 + int(i) * 121;
        if (e.button(x, 539, 113, 38, num(&buf, i + 1), e.bar == i, violet)) e.bar = i;
        if (p.status.bar.load(.monotonic) == int(i)) e.screen.rect(x, 533, 113, 3, white);
        const b: u8 = @intCast(bit(i));
        if (e.button(x, 582, 113, 20, if (pat.bars & b != 0) "In loop" else "Skip", pat.bars & b != 0, blue) and pat.bars != b) pat.bars ^= b;
    }
    const keys = if (val(p, .lock) != 0) &pat.prog[e.bar] else &pat.keys;
    if (e.button(20, 620, 161, 30, "New chord", false, violet)) keys.* = project.chord(n, e.rng.pick(n), e.rng.next() < 0.65);
    if (e.button(190, 620, 123, 30, "Clear", false, muted)) keys.* = 0;
    if (e.button(322, 620, 171, 30, "Progression", false, violet)) {
        for (&pat.prog, 0..) |*mask, i| mask.* = project.chord(n, if (i == 0) 0 else e.rng.pick(n), e.rng.next() < 0.6);
        set(p, .lock, 1);
    }
    if (e.button(502, 620, 133, 30, "Solo bar", false, blue)) pat.bars = @intCast(bit(e.bar));
    if (e.button(644, 620, 133, 30, "All bars", false, blue)) pat.bars = 255;
    e.screen.tiny(20, 666, muted, "Toggle notes above the tabs   /   Chord seq edits the selected bar and follows clock");
}
fn motion(e: *Editor, p: *Instance) void {
    for (0..2) |i| {
        const y = 359 + int(i) * 151;
        const col: u32 = if (i == 0) blue else hot;
        e.section(y, if (i == 0) "LFO 1" else "LFO 2", col);
        e.row(p, y + 19, if (i == 0) &.{ .target1, .shape1, .sync1, .rate1, .depth1 } else &.{ .target2, .shape2, .sync2, .rate2, .depth2 }, col);
        const shape = val(p, if (i == 0) .shape1 else .shape2);
        for (0..960) |j| {
            const t = @as(f32, @floatFromInt(j % 240)) / 240;
            const a: f32 = switch (shape) {
                0 => @sin(std.math.tau * t),
                1 => 1 - 4 * @abs(@mod(t + 0.25, 1) - 0.5),
                2 => if (t < 0.5) 1 else -1,
                3 => 2 * @mod(t + 0.5, 1) - 1,
                else => @sin(@as(f32, @floatFromInt(j / 240)) * 37 + 1) * (if (shape == 4) 1 else 1 - @exp(-3 * t)),
            };
            const amp = @as(f32, @floatFromInt(val(p, if (i == 0) .depth1 else .depth2))) * 0.3;
            const x = 20 + int(j);
            const height: i32 = @intFromFloat(a * amp);
            e.screen.rect(x, y + 105 - @max(0, height), 1, 1 + int(@abs(height)), edge);
            e.screen.rect(x, y + 105 - height, 1, 2, col);
        }
    }
}
fn rack(e: *Editor, p: *Instance) void {
    e.row(p, 354, &.{ .attack, .decay, .sustain, .release, .trigger, .vca, .gate }, gold);
    e.row(p, 406, &.{ .random, .slew, .cv, .ratchet, .max, .stutter, .feedback, .retrigger }, hot);
    const pat = &p.edit.pattern;
    var buf: [32]u8 = undefined;
    for (pat.cv, 0..) |v, i| e.slider(p, 110 + i, 20 + int(i) * 121, 458, 115, std.fmt.bufPrint(&buf, "CV {d}", .{i + 1}) catch "", v, -100, 100, violet);
    for ([_][]const u8{ "LFO 1", "LFO 2", "ENV", "RND", "STEP" }, 0..) |name, i| e.screen.tiny(20, 523 + int(i) * 19, muted, name);
    for (ctrl.targets[0..10], 0..) |name, i| {
        const x = 91 + int(i) * 89;
        for (0..5) |j| {
            const b: u8 = @intCast(bit(j));
            if (e.button(x, 518 + int(j) * 19, 83, 16, if (pat.routes[i] & b == 0) "+" else "X", pat.routes[i] & b != 0, colors[j])) pat.routes[i] ^= b;
        }
        e.slider(p, 120 + i, x, 620, 83, name, pat.amount[i], -100, 100, mint);
    }
}
fn effects(e: *Editor, p: *Instance) void {
    e.section(361, "01   /   Cloud tone", blue);
    e.row(p, 382, &.{ .cutoff, .drive, .level, .window, .quantize }, blue);
    e.section(459, "02   /   Stereo sends", violet);
    e.row(p, 480, &.{ .reverb, .delay, .time, .division, .echo }, violet);
    e.section(557, "03   /   Beat repeat and output", mint);
    e.row(p, 578, &.{ .stutter, .feedback, .retrigger, .drums, .master, .bypass }, mint);
    e.screen.tiny(20, 652, muted, "Hold Repeat or T to capture a slice of the mix   /   Program repeats on the Beats page");
}

fn listen(e: *Editor, p: *Instance) void {
    p.preview.store((@as(u64, e.cut[e.part]) << 32) | e.cut[e.part + 1], .release);
}
fn slices(e: *Editor, p: *Instance) void {
    const source = e.wave_source;
    const data = p.edit.texture(source);
    var buf: [64]u8 = undefined;
    e.section(354, "01   /   Recording and tuning", mint);
    e.control(p, .source, 20, 371, 185, mint);
    if (e.button(211, 371, 117, 46, "Import", false, mint)) e.open = 16;
    e.control(p, .sample_root, 334, 371, 185, mint);
    e.control(p, .fine, 525, 371, 165, mint);
    if (e.button(696, 371, 138, 46, "Detect", false, mint)) {
        if (analysis.pitch(data)) |note| {
            set(p, .sample_root, @intFromFloat(@round(note)));
            set(p, .fine, @intFromFloat(@round((@round(note) - note) * 100)));
            e.message = "Tuned to recording";
        } else e.message = "Pitch uncertain / tuning unchanged";
    }
    e.screen.text(852, 387, white, std.fmt.bufPrint(&buf, "{d:.2} s", .{@as(f32, @floatFromInt(data.len)) / 44100}) catch "");
    if (data.len < 32) {
        e.screen.text(20, 470, muted, "Load a recording or choose a factory source");
        return;
    }
    e.section(433, "02   /   Cut markers", blue);
    if (e.button(20, 451, 115, 34, "Equal", false, blue)) {
        e.cut = analysis.markers(data, false);
        e.keepCuts(p);
    }
    if (e.button(141, 451, 138, 34, "Transient", false, blue)) {
        e.cut = analysis.markers(data, true);
        e.keepCuts(p);
    }
    if (e.button(285, 451, 120, 34, std.fmt.bufPrint(&buf, "Zoom {d}x", .{e.zoom}) catch "", e.zoom != 1, blue)) {
        e.zoom = if (e.zoom == 16) 1 else e.zoom * 2;
        const w = data.len / e.zoom;
        e.view_start = @min(data.len - w, (e.cut[e.part] + e.cut[e.part + 1]) / 2 -| w / 2);
    }
    if (e.button(411, 451, 48, 34, "<", false, blue)) e.view_start -|= data.len / e.zoom / 2;
    if (e.button(465, 451, 48, 34, ">", false, blue)) e.view_start = @min(data.len - data.len / e.zoom, e.view_start + data.len / e.zoom / 2);
    if (e.button(519, 451, 128, 34, "Listen", false, blue)) e.listen(p);
    if (e.button(653, 451, 160, 34, "To pad", false, mint)) {
        if (p.edit.extra.regions[e.selected].protected != 0) e.message = "Pad protected" else p.edit.assign(e.selected, source, e.cut[e.part], e.cut[e.part + 1], true);
    }
    if (e.button(819, 451, 161, 34, "Apply all", false, mint)) {
        for (0..16) |i| p.edit.assign(i, source, e.cut[i], e.cut[i + 1], true);
        e.message = "Updated unprotected pads";
    }
    e.screen.text(20, 503, blue, "Slice");
    e.screen.text(20, 545, hot, "Pad");
    for (0..16) |i| {
        const x = 111 + int(i) * 54;
        if (e.button(x, 495, 50, 34, num(&buf, i + 1), i == e.part, blue)) {
            e.part = i;
            const w = data.len / e.zoom;
            e.view_start = @min(data.len - w, (e.cut[i] + e.cut[i + 1]) / 2 -| w / 2);
            e.listen(p);
        }
        if (e.button(x, 537, 50, 34, num(&buf, i + 1), i == e.selected, hot)) {
            e.selected = i;
            if (e.right) p.edit.extra.regions[i].protected ^= 1 else _ = p.pads.fetchOr(bit(i), .release);
        }
        if (p.edit.extra.regions[i].protected != 0) e.screen.rect(x, 570, 50, 3, gold);
    }
    const r = &p.edit.extra.regions[e.selected];
    e.slider(p, 130, 20, 589, 210, "Fade ms", r.fade, 0, 100, hot);
    if (e.button(236, 589, 144, 46, "Reverse", r.reverse != 0, hot)) r.reverse ^= 1;
    if (e.button(386, 589, 144, 46, "Protect", r.protected != 0, gold)) r.protected ^= 1;
    e.screen.text(552, 604, white, std.fmt.bufPrint(&buf, "Slice {d}  /  {d} ms    Pad {d}", .{ e.part + 1, (e.cut[e.part + 1] - e.cut[e.part]) * 1000 / 44100, e.selected + 1 }) catch "");
    e.screen.tiny(20, 653, muted, "Choose a slice and destination pad   /   To pad assigns one slice   /   Right-click pads to protect from chopping");
}
fn steps(e: *Editor, p: *Instance) void {
    e.section(355, "01   /   Sequencer", hot);
    e.row(p, 374, &.{ .beats, .pad_mute, .loop, .grid, .length, .seed }, hot);
    e.section(442, "02   /   Cloud step locks", violet);
    var buf: [16]u8 = undefined;
    for (&p.edit.extra.locks, 0..) |*lock, i| {
        const x = 20 + int(i) * 60;
        if (e.button(x, 465, 55, 36, num(&buf, i + 1), e.step == i, violet)) {
            if (e.right) lock.* = .{} else e.step = i;
        }
        if (p.status.step.load(.monotonic) == int(i)) e.screen.rect(x, 460, 55, 2, white);
        for (0..4) |k| e.screen.rect(x + int(k) * 14, 505, 12, 4, if (lock.mask & bit(k) != 0) mint else edge);
    }
    const lock = &p.edit.extra.locks[e.step];
    e.slider(p, 131, 20, 530, 208, "Position", lock.position, 0, 100, blue);
    e.slider(p, 132, 234, 530, 208, "Size", lock.size, 0, 100, blue);
    e.slider(p, 133, 448, 530, 208, "Pitch", lock.pitch, -24, 24, blue);
    if (e.button(662, 530, 150, 46, if (lock.reverse != 0) "Reverse" else "Forward", lock.mask & 8 != 0, mint)) {
        lock.reverse ^= 1;
        lock.mask |= 8;
    }
    if (e.button(818, 530, 162, 46, "Clear step", false, hot)) lock.* = .{};
    for ([_][]const u8{ "Position", "Size", "Pitch", "Direction" }, 0..) |name, i| {
        const mask: u8 = @intCast(bit(i));
        if (e.button(20 + int(i) * 214, 583, if (i == 3) 150 else 208, 28, name, lock.mask & mask != 0, mint)) lock.mask ^= mask;
    }
    if (e.button(818, 583, 162, 28, "Preview", false, violet)) p.preview_step.store(@intCast(e.step), .release);
    e.screen.tiny(20, 633, muted, "Locks affect rhythm loop grains and cloud pad hits. Toggle a field below each control or right-click a step to clear it.");
    e.screen.tiny(20, 656, muted, "Mute sequence stops pad triggers. Chords, modulation, and Fit continue to follow the clock.");
}
pub fn typeName(e: *Editor, p: *Instance, ch: u8) void {
    const i = e.rename orelse return;
    const n = std.mem.sliceTo(&e.draft, 0).len;
    switch (ch) {
        27 => e.rename = null,
        13, 10 => {
            e.rename = null;
            if (n != 0 and p.bank.used & bit(i) != 0) {
                p.history.begin(p);
                p.bank.names[i] = e.draft;
                p.publish();
                p.history.commit(p);
            }
        },
        8, 127 => if (n != 0) {
            e.draft[n - 1] = 0;
        },
        32...126 => if (n < 18) {
            e.draft[n] = ch;
        },
        else => {},
    }
}
fn bankPage(e: *Editor, p: *Instance) void {
    e.section(357, "01   /   Save mode", mint);
    if (e.button(20, 378, 189, 38, "Full sound", e.full, mint)) e.full = true;
    if (e.button(215, 378, 189, 38, "Shared kit", !e.full, mint)) e.full = false;
    e.screen.tiny(430, 393, muted, if (e.full) "Save audio, kit, sequence and controls together" else "Keep the current recording and pad sounds on recall");
    for (0..8) |i| {
        const x = 20 + int(i % 2) * 484;
        const y = 432 + int(i / 2) * 57;
        const used = p.bank.used & bit(i) != 0;
        if (used and e.hit(x + 40, y, 235, 50)) {
            e.rename = i;
            e.draft = @splat(0);
        }
        const typing = e.rename == i;
        const name = std.mem.sliceTo(if (typing) &e.draft else &p.bank.names[i], 0);
        var buf: [32]u8 = undefined;
        e.screen.chunk(x, y, 476, 50, panel);
        e.screen.text(x + 12, y + 18, violet, num(&buf, i + 1));
        e.screen.text(x + 44, y + 7, if (typing) mint else white, if (typing and name.len == 0) "Type a name" else if (!used) "Empty" else if (name.len == 0) "Sample" else name[0..@min(19, name.len)]);
        e.screen.tiny(x + 44, y + 31, muted, if (typing) "Enter to save   /   Esc to cancel" else if (!used) "Available" else if (p.bank.full & bit(i) != 0) "Full sound" else "Shared kit");
        if (e.button(x + 285, y + 7, 83, 36, "Store", false, mint)) {
            p.storeSlot(i, e.full);
            p.publish();
        }
        if (e.button(x + 375, y + 7, 94, 36, "Recall", used, violet) and used) {
            p.recallSlot(i);
            p.publish();
        }
    }
    e.screen.tiny(20, 664, muted, "Click a slot name to rename it. Right-click a number below to clear it. Undo restores overwritten slots.");
}
