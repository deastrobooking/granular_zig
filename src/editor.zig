pub const Edit = struct { id: u32, value: i32 };
const std = @import("std");
const ctrl = @import("controls.zig");
const Id = ctrl.Id;
const project = @import("project.zig");
const Instance = @import("plugin.zig").Instance;
const Screen = @import("screen.zig");
const Editor = @This();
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
const titles = [_][]const u8{ "Cloud", "Beats", "Pitch", "Motion", "Rack", "FX" };
const colors = [_]u32{ blue, hot, violet, mint, gold, blue };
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
    p.hold.store(false, .release);
}
pub fn press(e: *Editor, p: *Instance, x: i32, y: i32, right: bool) void {
    e.finish(p);
    e.mx = x;
    e.my = y;
    e.right = right;
    e.message = "";
    const before = p.edit.pattern;
    e.draw(p);
    e.mx = -1;
    e.my = -1;
    if (!std.meta.eql(before, p.edit.pattern)) p.publish();
}
pub fn loaded(e: *Editor, p: *Instance, i: usize, sample: *project.Sample) void {
    p.edit.replace(i, sample);
    if (i == 16) {
        set(p, .source, 6);
        e.previous = 0;
    } else p.edit.pattern.pads[i].sound = 16;
    p.publish();
    e.message = "Sample loaded";
}
fn play(e: *Editor, p: *Instance, i: usize) void {
    if (e.swap) {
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
            if (down) e.play(p, i);
            return true;
        }
    };
    return false;
}
fn wave(e: *Editor, p: *Instance) void {
    const s = &e.screen;
    const source = index(val(p, .source));
    const pcm = p.edit.texture(source);
    if (e.previous != @intFromPtr(pcm.ptr)) {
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
        const active = @min(d, 960 - d) <= radius;
        if (active) s.rect(x + 20, 93, 1, 148, 0x112d43);
        if (i % 60 == 0) s.rect(x + 20, 93, 1, 148, edge);
        s.rect(x + 20, 166 - pair[1], 1, 1 + pair[0] + pair[1], if (active) blue else 0x35618a);
    }
    for (&p.status.dots, 0..) |*dot, i| {
        const n = dot.load(.monotonic);
        if (n == 0) continue;
        const x = 20 + @divTrunc(int(n - 1) * 960, 10000);
        const y = 121 + int(i * 47 % 92);
        s.chunk(x - 3, y - 3, 7, 7, if (i % 2 == 0) violet else blue);
        s.rect(x - 1, y - 1, 3, 3, white);
    }
    s.rect(20 + cursor, 93, 2, 148, white);
    const title = if (source == 6) if (p.edit.samples[16]) |b| std.mem.sliceTo(&b.name, 0) else "Load a sample" else ctrl.specs[@backingInt(Id.source)].labels.?[source];
    s.text(32, 73, mint, title);
    s.tiny(647, 77, muted, "Tap to burst   /   X position   /   Y spray");
    if (e.hit(20, 92, 960, 160)) {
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
    for (titles, 0..) |t, i| if (e.button(20 + int(i) * 161, 306, 155, 34, t, e.tab == i, colors[i])) {
        e.tab = i;
    };
    switch (e.tab) {
        0 => e.cloud(p),
        1 => e.beats(p),
        2 => e.pitch(p),
        3 => e.motion(p),
        4 => e.rack(p),
        else => e.effects(p),
    }
    s.rect(20, 685, 960, 1, edge);
    if (e.button(20, 701, 78, 28, if (e.arm) "Pick" else "Save", e.arm, mint)) e.arm = !e.arm;
    for (0..8) |i| {
        const used = p.bank.used & bit(i) != 0;
        if (e.button(108 + int(i) * 38, 701, 33, 28, num(&buf, i + 1), used, violet)) {
            if (e.right) {
                p.bank.used &= ~bit(i);
                p.publish();
            } else if (e.arm) {
                p.bank.slots[i] = p.capture();
                p.bank.used |= bit(i);
                p.publish();
                e.arm = false;
            } else if (used) {
                p.restore(&p.bank.slots[i]);
                p.publish();
            }
        }
    }
    if (e.button(423, 701, 98, 28, "Mutate", false, gold)) {
        for ([_]Id{ .position, .spray, .size, .density, .scan, .reverse, .width, .scatter, .cutoff, .rate1, .rate2, .reverb, .delay }) |id| set(p, id, int(e.rng.pick(85)) + 5);
    }
    s.tiny(544, 711, muted, if (e.message.len > 0) e.message else if (val(p, .host) != 0) "Host sync   /   Play MIDI or start transport with Cloud or Beats" else "Free clock   /   Cloud and Beats run independently of the host");
}
fn cloud(e: *Editor, p: *Instance) void {
    e.section(357, "01   /   Source", mint);
    e.control(p, .source, 20, 375, 230, mint);
    if (e.button(256, 375, 151, 46, "Load sound", false, mint)) e.open = 16;
    if (e.button(413, 375, 124, 46, "Forget", false, muted)) {
        p.edit.replace(16, null);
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
    e.screen.tiny(198, 657, muted, "Right-click sliders to reset   /   Right-click choices to go back   /   Rhythm loop follows Beats");
}
fn slice(e: *Editor, p: *Instance, mode: enum { all, zone, grab }) void {
    const data = p.edit.texture(index(val(p, .source)));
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
    for (0..count) |i| {
        const dest = if (mode == .grab) e.selected else i;
        const len = span / count;
        const b = project.Sample.create(len) catch {
            e.message = "Out of memory";
            return;
        };
        @memcpy(b.pcm, data[start + i * len ..][0..len]);
        _ = std.fmt.bufPrint(&b.name, "Chop {d}", .{i + 1}) catch unreachable;
        const fade = @min(176, len / 4);
        for (0..fade) |j| for ([_]usize{ j, len - j - 1 }) |t| for (&b.pcm[t]) |*v| {
            v.* = @intCast(@divTrunc(int(v.*) * int(j), int(fade)));
        };
        p.edit.replace(dest, b);
        p.edit.pattern.pads[dest].sound = if (mode == .grab) 16 else 17;
        p.edit.pattern.pads[dest].decay = 100;
    }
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
        const name = if (pad.sound >= 16) if (p.edit.samples[i]) |b| std.mem.sliceTo(&b.name, 0) else "Empty" else project.names[pad.sound];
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
    e.screen.tiny(20, 666, muted, "Toggle notes above the tabs   /   Chord seq edits the selected bar and follows Beats");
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
    e.row(p, 382, &.{ .cutoff, .drive, .level }, blue);
    e.section(459, "02   /   Stereo sends", violet);
    e.row(p, 480, &.{ .reverb, .delay, .time, .echo }, violet);
    e.section(557, "03   /   Beat repeat and output", mint);
    e.row(p, 578, &.{ .stutter, .feedback, .retrigger, .drums, .master, .bypass }, mint);
    e.screen.tiny(20, 652, muted, "Hold Repeat or T to capture a slice of the mix   /   Program repeats on the Beats page");
}
