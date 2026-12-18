//! The whole interface in immediate mode. Drawing a control also handles the
//! pointer for it, so a press runs one extra pass with `act` set.
pub const Edit = struct { id: u32, value: i32 };
const std = @import("std");
const ctrl = @import("controls.zig");
const Id = ctrl.Id;
const project = @import("project.zig");
const Instance = @import("plugin.zig").Instance;
const Screen = @import("screen.zig");
const Engine = @import("engine.zig");
const Editor = @This();
const analysis = @import("analysis.zig");
const share = @import("share.zig");

const ground = 0x07060a;
const line = 0x2e2740;
const well = 0x13101c;
const border = 0x3a3150;
const rim = 0x4a4063;
const faint = 0x8a81aa;
const dim = 0xa49bc4;
const label = 0xcbc3e8;
const ink = 0xf3efff;
const dark = 0x0b0a10;
const violet = 0xb49bff;
const blue = 0x4fc3ff;
const mint = 0x7dfbe1;
const hot = 0xff4d78;
const rose = 0xff6f8f;
const amber = 0xffb347;
const lime = 0xc6ff4d;
const green = 0x4dff9a;
const yellow = 0xffe14d;
const mist = 0xd8d0f0;
const titles = [_][]const u8{ "Cloud", "Beats", "Pitch", "Motion", "Rack", "FX", "Slices", "Steps", "Bank" };
const colors = [_]u32{ blue, amber, violet, lime, mint, mist, green, rose, ink };
const hints = [_][]const u8{
    "drag the waveform: left/right = position, up/down = spray · tap = burst · drop audio on it to load",
    "click a step: on → accent → off · shift-click = accent · Z-V A-F Q-R 1-4 play pads, shift = accent",
    "click a chord to edit it with the note keys · click its dot to add or skip it · double-click = loop only that chord",
    "click a menu to choose · scroll to step through it · a synced LFO follows the clock",
    "click a jack to patch a source into that cloud input · the knob sets how far it moves, negative inverts",
    "hold shift+T or HOLD REPEAT to capture and repeat a slice of the mix",
    "click a slice, then a pad · right-click the waveform to hear a slice · right-click a pad to protect it",
    "step locks change rhythm loop grains and cloud pad hits · right-click a step to clear its locks",
    "click a name to rename the slot · right-click a number above to clear it · undo restores overwritten slots",
};
const sources = [_]u32{ blue, rose, amber, lime, violet };
const pad_keys = [_][]const u8{ "Z", "X", "C", "V", "A", "S", "D", "F", "Q", "W", "E", "R", "1", "2", "3", "4" };

const stage_x = 16;
const stage_y = 86;
const stage_w = 1088;
const stage_h = 166;
const stage_mid = stage_y + stage_h / 2;
const dock = 350;
const pads_x = 26;
const pad_pitch = 72;
const pads_y = 374;
const steps_x = 336;

fn int(v: anytype) i32 {
    return @intCast(v);
}
fn index(v: anytype) usize {
    return @intCast(v);
}
fn fl(v: anytype) f32 {
    return @floatFromInt(v);
}
fn bit(i: usize) u32 {
    return @as(u32, 1) << @intCast(i);
}
fn print(buf: []u8, comptime fmt: []const u8, args: anytype) []const u8 {
    return std.fmt.bufPrint(buf, fmt, args) catch "";
}
fn val(p: *Instance, id: Id) i32 {
    return p.get(@backingInt(id));
}
fn set(p: *Instance, id: Id, v: i32) void {
    p.set(@backingInt(id), v, false);
}

const Drag = struct {
    kind: enum { knob, wave, cut, cv },
    id: usize = 0,
    x: i32,
    y: i32,
    // Knobs accumulate motion, so shift can change the speed in the middle of a drag.
    value: f32 = 0,
};
const Menu = struct { id: usize, x: i32, y: i32, w: i32, items: []const []const u8 };
const share_menu = 1000;
const share_items = [_][]const u8{ "Copy this setup", "Copy all slots", "Paste a code" };
/// Work that needs the system clipboard. The platform view carries it out after a press.
pub const Clip = enum { none, copy, copy_all, paste };

screen: Screen = .{},
tab: usize = 0,
selected: usize = 0,
bar: usize = 0,
follow: bool = false,
arm: bool = false,
full: bool = true,
slot: ?usize = null,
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
clip: Clip = .none,
message: []const u8 = "",
message_buf: [96]u8 = undefined,
message_age: u32 = 0,
rng: Engine.Random = .{},
act: enum { none, click, scroll } = .none,
mx: i32 = -1,
my: i32 = -1,
right: bool = false,
wheel: i32 = 0,
// The platform view sets these before it reports an event.
shift: bool = false,
double: bool = false,
hover_x: i32 = -1,
hover_y: i32 = -1,
focus: ?usize = null,
drag: ?Drag = null,
menu: ?Menu = null,
peaks: [stage_w * Screen.scale][2]i16 = @splat(.{ 0, 0 }),
previous: usize = 0,
// Values that fade between frames.
lit_pads: [16]u8 = @splat(0),
lit_keys: [29]u8 = @splat(0),
key_order: [29]u32 = @splat(0),
key_count: u32 = 0,
pulse: f32 = 0,
trace: [2][128]i16 = @splat(@splat(0)),

pub fn deinit(e: *Editor) void {
    e.screen.deinit();
}
pub fn say(e: *Editor, comptime fmt: []const u8, args: anytype) void {
    e.message = print(&e.message_buf, fmt, args);
    e.message_age = 0;
}
fn inside(px: i32, py: i32, x: i32, y: i32, w: i32, h: i32) bool {
    return px >= x and py >= y and px < x + w and py < y + h;
}
fn hit(e: *Editor, x: i32, y: i32, w: i32, h: i32) bool {
    return e.act == .click and inside(e.mx, e.my, x, y, w, h);
}
fn hover(e: *Editor, x: i32, y: i32, w: i32, h: i32) bool {
    return e.menu == null and e.drag == null and inside(e.hover_x, e.hover_y, x, y, w, h);
}

// Controls ---------------------------------------------------------------
const pad_level = 100;
const cv_first = 110;
const amount_first = 120;
const fade_id = 130;
const lock_first = 131;
const Field = struct { name: []const u8, min: i32, max: i32, initial: i32, value: i32 };
/// Host parameters and pattern values share one set of knobs. Pattern values start at 100.
fn field(e: *Editor, p: *Instance, id: usize) Field {
    if (id < ctrl.specs.len) {
        const s = ctrl.specs[id];
        return .{ .name = caption(@fromBackingInt(@intCast(id))), .min = s.min, .max = s.max, .initial = s.initial, .value = p.get(id) };
    }
    const pat = &p.edit.pattern;
    const pad = &pat.pads[e.selected];
    const fresh = project.Pad.init(e.selected);
    const lock = &p.edit.extra.locks[e.step];
    return switch (id) {
        100 => .{ .name = "level", .min = 0, .max = 150, .initial = fresh.level, .value = pad.level },
        101 => .{ .name = "tune", .min = -24, .max = 24, .initial = 0, .value = pad.pitch },
        102 => .{ .name = "decay", .min = 5, .max = 100, .initial = fresh.decay, .value = pad.decay },
        103 => .{ .name = "pan", .min = -100, .max = 100, .initial = 0, .value = pad.pan },
        104 => .{ .name = "fx send", .min = 0, .max = 100, .initial = fresh.send, .value = pad.send },
        cv_first...cv_first + 7 => .{ .name = "", .min = -100, .max = 100, .initial = 0, .value = pat.cv[id - cv_first] },
        amount_first...amount_first + 9 => .{ .name = "", .min = -100, .max = 100, .initial = if (id == amount_first + 6) 35 else 50, .value = pat.amount[id - amount_first] },
        fade_id => .{ .name = "fade", .min = 0, .max = 100, .initial = 4, .value = p.edit.extra.regions[e.selected].fade },
        lock_first => .{ .name = "position", .min = 0, .max = 100, .initial = 0, .value = lock.position },
        lock_first + 1 => .{ .name = "grain size", .min = 0, .max = 100, .initial = 60, .value = lock.size },
        else => .{ .name = "pitch", .min = -24, .max = 24, .initial = 0, .value = lock.pitch },
    };
}
fn store(e: *Editor, p: *Instance, id: usize, v: i32, dragging: bool) void {
    if (id < ctrl.specs.len) return p.set(id, v, dragging);
    const pat = &p.edit.pattern;
    const pad = &pat.pads[e.selected];
    const lock = &p.edit.extra.locks[e.step];
    switch (id) {
        100 => pad.level = @intCast(v),
        101 => pad.pitch = @intCast(v),
        102 => pad.decay = @intCast(v),
        103 => pad.pan = @intCast(v),
        104 => pad.send = @intCast(v),
        cv_first...cv_first + 7 => pat.cv[id - cv_first] = @intCast(v),
        amount_first...amount_first + 9 => pat.amount[id - amount_first] = @intCast(v),
        fade_id => p.edit.extra.regions[e.selected].fade = @intCast(v),
        lock_first => lock.position = @intCast(v),
        lock_first + 1 => lock.size = @intCast(v),
        else => lock.pitch = @intCast(v),
    }
    if (id >= lock_first) lock.mask |= @intCast(bit(id - lock_first));
    p.publish();
}
/// Knobs sit under a group title, so most names can be short.
fn caption(id: Id) []const u8 {
    return switch (id) {
        .bypass => "bypass",
        .master => "master",
        .beats => "beats",
        .source => "source",
        .position => "position",
        .spray => "spray",
        .size => "grain size",
        .density => "density",
        .scan => "scan",
        .freeze => "freeze",
        .tap => "tap burst",
        .reverse => "reverse",
        .width => "width",
        .fade_in => "fade in",
        .fade_out => "fade out",
        .level => "level",
        .stretch => "stretch",
        .speed => "speed",
        .fit => "fit to",
        .loop => "lock to loop",
        .grid => "grid",
        .length => "loop length",
        .seed => "loop seed",
        .bpm => "tempo",
        .swing => "swing",
        .drums => "beat level",
        .root => "root",
        .scale => "scale",
        .mode => "pitch",
        .transpose => "transpose",
        .scatter => "scatter",
        .drift => "note drift",
        .chord => "chord every",
        .lock => "lock to beat",
        .span => "bars per chord",
        .vca => "VCA",
        .gate => "gate length",
        .attack => "attack",
        .decay => "decay",
        .sustain => "sustain",
        .release => "release",
        .trigger => "trigger",
        .random, .cv => "clock",
        .slew => "slew",
        .stutter => "repeat",
        .feedback => "repeat level",
        .retrigger => "retrig",
        .ratchet => "chance",
        .max => "max",
        .target1, .target2 => "target",
        .shape1, .shape2 => "shape",
        .sync1, .sync2 => "sync",
        .rate1, .rate2 => "rate",
        .depth1, .depth2 => "depth",
        .cutoff => "lowpass",
        .drive => "drive",
        .reverb => "reverb",
        .delay => "delay",
        .time => "delay time",
        .echo => "feedback",
        .pad_mute => "mute beats",
        .sample_root => "sample root",
        .fine => "fine tune",
        .window => "window",
        .quantize => "scatter to",
        .division => "delay sync",
        else => ctrl.specs[@backingInt(id)].name,
    };
}
fn sizeMs(v: i32) f32 {
    return 10 * @exp2(5.643856 * fl(v) * 0.01);
}
fn time(buf: []u8, ms: f32) []const u8 {
    return if (ms < 1000) print(buf, "{d:.0}ms", .{ms}) else print(buf, "{d:.2}s", .{ms / 1000});
}
fn semitones(buf: []u8, v: i32) []const u8 {
    return print(buf, "{s}{d}st", .{ if (v > 0) "+" else "", v });
}
fn readout(p: *Instance, id: usize, v: i32, buf: []u8) []const u8 {
    const x = fl(v) * 0.01;
    if (id >= ctrl.specs.len) return switch (id) {
        101, lock_first + 2 => semitones(buf, v),
        102 => if (v == 100) "full" else print(buf, "{d}%", .{v}),
        103 => if (v == 0) "C" else print(buf, "{s}{d}", .{ if (v < 0) "L" else "R", @abs(v) }),
        amount_first...amount_first + 9 => print(buf, "{s}{d}", .{ if (v > 0) "+" else "", v }),
        fade_id => print(buf, "{d}ms", .{v}),
        lock_first + 1 => time(buf, sizeMs(v)),
        else => print(buf, "{d}%", .{v}),
    };
    const which: Id = @fromBackingInt(@intCast(id));
    return switch (which) {
        .sample_root => print(buf, "{s}{d}", .{ ctrl.notes[index(v) % 12], @divTrunc(v, 12) - 1 }),
        .size => time(buf, sizeMs(v)),
        .fade_in, .fade_out => time(buf, x * sizeMs(val(p, .size))),
        .attack, .decay, .release => time(buf, 2 * @exp2(10.96578 * x)),
        .time => time(buf, 50 + 1200 * x),
        .density => print(buf, "{d:.0}/s", .{2 * @exp2(5.906891 * x)}),
        .cutoff => blk: {
            const hz = 200 * @exp2(6.643856 * x);
            break :blk if (hz < 1000) print(buf, "{d:.0}Hz", .{hz}) else print(buf, "{d:.1}k", .{hz / 1000});
        },
        .rate1, .rate2 => blk: {
            const sy = val(p, if (which == .rate1) .sync1 else .sync2);
            if (sy != 0) break :blk ctrl.specs[@backingInt(Id.sync1)].labels.?[index(sy)];
            const hz = 0.02 * @exp2(9.22882 * x);
            break :blk if (hz >= 1) print(buf, "{d:.1}Hz", .{hz}) else print(buf, "{d:.1}s", .{1 / hz});
        },
        .speed => if (v == 0) "stopped" else print(buf, "{s}{d:.2}×", .{ if (v < 0) "←" else "", @abs(x) }),
        .scan => if (v == 0) "still" else print(buf, "{s} {d}", .{ if (v > 0) "→" else "←", @abs(v) }),
        .feedback => if (v == 100) "hold" else print(buf, "{d}%", .{v}),
        .tap => print(buf, "{d}", .{3 + @divTrunc(v * 22, 100)}),
        .transpose => semitones(buf, v),
        .fine => print(buf, "{s}{d}c", .{ if (v > 0) "+" else "", v }),
        .max => print(buf, "×{d}", .{v}),
        .bpm, .seed => print(buf, "{d}", .{v}),
        else => print(buf, "{d}%", .{v}),
    };
}
const cell = 72;
fn knob(e: *Editor, p: *Instance, id: usize, x: i32, y: i32, w: i32, color: u32) void {
    const s = &e.screen;
    const f = e.field(p, id);
    const mid = x + @divTrunc(w, 2);
    const top = if (f.name.len == 0) y - 14 else y;
    if (f.name.len != 0) s.center(.small, mid, y + 6, label, f.name, 0);
    const span = fl(f.max - f.min);
    const from = if (f.min < 0) fl(-f.min) / span else 0;
    s.knob(mid, top + 36, false, from, fl(f.value - f.min) / span, 0x2c2640, color);
    var buf: [32]u8 = undefined;
    const active = e.focus == id or (e.drag != null and e.drag.?.kind == .knob and e.drag.?.id == id);
    s.center(.body, mid, top + 64, if (active) color else ink, readout(p, id, f.value, &buf), 0);
    e.grip(p, id, f, x, top + 12, w, 60);
}
/// The pointer behaviour shared by every knob: drag, scroll, reset and focus.
fn grip(e: *Editor, p: *Instance, id: usize, f: Field, x: i32, y: i32, w: i32, h: i32) void {
    if (e.act == .scroll and inside(e.mx, e.my, x, y, w, h)) {
        e.nudge(p, id, e.wheel);
        e.act = .none;
    } else if (e.hit(x, y, w, h)) {
        e.focus = id;
        if (e.right or e.double) e.store(p, id, f.initial, false) else e.drag = .{ .kind = .knob, .id = id, .x = e.mx, .y = e.my, .value = fl(f.value) };
    }
}
fn nudge(e: *Editor, p: *Instance, id: usize, steps_: i32) void {
    const f = e.field(p, id);
    const size = if (e.shift) 1 else @max(1, @divTrunc(f.max - f.min, 100));
    const v = std.math.clamp(f.value + steps_ * size, f.min, f.max);
    if (v != f.value) e.store(p, id, v, false);
}
fn button(e: *Editor, x: i32, y: i32, w: i32, h: i32, text: []const u8, lit: bool, color: u32) bool {
    const s = &e.screen;
    const over = e.hover(x, y, w, h);
    s.rect(x, y, w, h, if (lit) color else if (over) color else rim);
    if (!lit) s.rect(x + 1, y + 1, w - 2, h - 2, well);
    const tone: u32 = if (lit) dark else if (over) color else ink;
    var buf: [40]u8 = undefined;
    const str = std.ascii.upperString(&buf, text[0..@min(buf.len, text.len)]);
    const spacing: i32 = if (Screen.measure(.small, str, 2) + 8 <= w) 2 else 0;
    s.center(.small, x + @divTrunc(w, 2), y + @divTrunc(h, 2), tone, str, spacing);
    return e.hit(x, y, w, h);
}
/// Cloud or Beats is on, but Host sync holds it until the DAW plays.
fn waiting(p: *Instance) bool {
    return val(p, .cloud) + val(p, .beats) != 0 and !p.status.running.load(.monotonic) and !p.solo.load(.monotonic);
}
/// Starting a part by hand always sounds, even when the DAW is stopped.
fn launch(p: *Instance, id: Id) void {
    if (val(p, id) == 0 or !waiting(p)) set(p, id, 1 - val(p, id));
    // Store this after the value, because the audio thread drops it while both parts are off.
    if (val(p, id) != 0) p.solo.store(true, .release);
}
fn toggle(e: *Editor, p: *Instance, id: Id, x: i32, y: i32, w: i32, color: u32) void {
    const v = val(p, id);
    e.screen.center(.small, x + @divTrunc(w, 2), y + 6, label, caption(id), 0);
    if (e.button(x + 5, y + 22, w - 10, 28, if (v != 0) "on" else "off", v != 0, color)) if (id == .beats and !e.right) launch(p, id) else set(p, id, if (e.right) ctrl.specs[@backingInt(id)].initial else 1 - v);
}
fn choice(e: *Editor, p: *Instance, id: Id, x: i32, y: i32, w: i32, color: u32) void {
    const s = &e.screen;
    const i = @backingInt(id);
    const spec = ctrl.specs[i];
    const labels = spec.labels.?;
    const v = p.get(i);
    s.center(.small, x + @divTrunc(w, 2), y + 6, label, caption(id), 0);
    const over = e.hover(x + 2, y + 22, w - 4, 28);
    s.rect(x + 2, y + 22, w - 4, 28, if (over) color else border);
    s.rect(x + 3, y + 23, w - 6, 26, well);
    var str = labels[index(v)];
    const fits = index(@max(1, @divTrunc((w - 26) * 2, 13)));
    if (str.len > fits) str = str[0..fits];
    s.text(.body, x + 9, y + 29, ink, str);
    s.text(.body, x + w - 14, y + 29, color, "▾");
    if (e.act == .scroll and inside(e.mx, e.my, x, y + 22, w, 28)) {
        const next = std.math.clamp(v - e.wheel, 0, spec.max);
        if (next != v) set(p, id, next);
        e.act = .none;
    } else if (e.hit(x + 2, y + 22, w - 4, 28)) {
        if (e.right) set(p, id, spec.initial) else e.menu = .{ .id = i, .x = x + 2, .y = y + 51, .w = w - 4, .items = labels };
    }
}
/// Draws a host parameter with the control that suits it.
fn control(e: *Editor, p: *Instance, id: Id, x: i32, y: i32, w: i32, color: u32) void {
    const labels = ctrl.specs[@backingInt(id)].labels orelse return e.knob(p, @backingInt(id), x, y, w, color);
    if (labels.len == 2 and std.mem.eql(u8, labels[1], "On")) e.toggle(p, id, x, y, w, color) else e.choice(p, id, x, y, w, color);
}
const Item = struct { id: Id, w: i32 = cell };
fn row(e: *Editor, p: *Instance, x: i32, y: i32, color: u32, items: []const Item) i32 {
    var left = x;
    for (items) |it| {
        e.control(p, it.id, left, y, it.w, color);
        left += it.w;
    }
    return left;
}
fn group(e: *Editor, x: i32, y: i32, w: i32, h: i32, title: []const u8, color: u32) void {
    const s = &e.screen;
    s.tint(x, y, w, h, 0xffffff, 6);
    s.frame(x, y, w, h, Screen.mix(line, color, 28, 100));
    s.rect(x, y, w, 2, color);
    var buf: [40]u8 = undefined;
    s.spaced(.small, x + 10, y + 7, color, std.ascii.upperString(&buf, title), 3);
}
fn help(e: *Editor, x: i32, y: i32, str: []const u8) void {
    e.screen.text(.small, x, y, dim, str);
}

// Events -----------------------------------------------------------------
pub fn move(e: *Editor, p: *Instance, x: i32, y: i32) void {
    const d = if (e.drag) |*d| d else return;
    switch (d.kind) {
        .knob => {
            const f = e.field(p, d.id);
            const travel = fl(d.y - y) + fl(x - d.x) * 0.5;
            const reach: f32 = if (e.shift) 900 else 170;
            d.value = std.math.clamp(d.value + travel / reach * fl(f.max - f.min), fl(f.min), fl(f.max));
            d.x = x;
            d.y = y;
            const v: i32 = @intFromFloat(@round(d.value));
            if (v != f.value) e.store(p, d.id, v, true);
        },
        .cut => {
            const frame = e.view_start + index(std.math.clamp(x - stage_x, 0, stage_w)) * e.prev_len / stage_w;
            const j = e.boundary;
            if (e.cut[16] < 32 or e.wave_source != val(p, .source)) return;
            e.cut[j] = std.math.clamp(frame, e.cut[j - 1] + 1, e.cut[j + 1] - 1);
            e.keepCuts(p);
            p.publish();
        },
        .wave => {
            const offset = @divTrunc(int(p.status.offset.load(.monotonic)) + 50, 100);
            const at = @divTrunc(std.math.clamp(x - stage_x, 0, stage_w) * 100 + stage_w / 2, stage_w);
            set(p, .position, @mod(at - offset, 100));
            set(p, .spray, @divTrunc(std.math.clamp(stage_y + stage_h - y, 0, stage_h) * 100, stage_h));
        },
        .cv => e.store(p, d.id, std.math.clamp(@divTrunc((d.y - y) * 100, 60), -100, 100), true),
    }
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
    e.message = "";
    e.mx = x;
    e.my = y;
    e.right = right;
    defer {
        e.act = .none;
        e.double = false;
    }
    if (e.menu) |m| {
        e.menu = null;
        const row_ = @divFloor(y - m.y, menu_row);
        if (x < m.x or x >= m.x + m.w or row_ < 0 or row_ >= m.items.len) return;
        if (m.id == share_menu) {
            e.clip = ([_]Clip{ .copy, .copy_all, .paste })[index(row_)];
            return;
        }
        p.history.begin(p);
        p.set(m.id, row_, false);
        if (m.id == @backingInt(Id.source)) e.previous = 0;
        p.history.commit(p);
        return;
    }
    if (e.pending) |sample| {
        if (inside(x, y, 850, 753, 120, 25)) {
            e.pending = null;
            e.loaded(p, e.destination, sample);
        } else if (inside(x, y, 980, 753, 124, 25)) {
            e.pending = null;
            sample.release();
        }
        return;
    }
    if (inside(x, y, undo_x, 11, 50, 28) or inside(x, y, undo_x + 54, 11, 50, 28)) {
        p.history.travel(p, x >= undo_x + 54);
        e.previous = 0;
        return;
    }
    p.history.begin(p);
    const before = p.edit.pattern;
    const extra = p.edit.extra;
    e.act = .click;
    e.draw(p);
    if (!std.meta.eql(before, p.edit.pattern) or !std.meta.eql(extra, p.edit.extra)) p.publish();
    if (e.drag == null) p.history.commit(p);
}
/// Scrolling over one control stays a single undo step until something else happens.
pub fn scroll(e: *Editor, p: *Instance, x: i32, y: i32, steps_: i32) void {
    if (e.drag != null or e.pending != null or steps_ == 0) return;
    e.menu = null;
    e.mx = x;
    e.my = y;
    e.wheel = steps_;
    p.history.begin(p);
    e.act = .scroll;
    e.draw(p);
    e.act = .none;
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
        e.selected = i;
    }
    p.publish();
    e.say("loaded {s} · {d:.1}s", .{ std.mem.sliceTo(&sample.name, 0), fl(sample.pcm.len) / 44100 });
}
fn fire(p: *Instance, i: usize, velocity: f32) void {
    p.velocity[i].store(@intFromFloat(velocity * 100), .monotonic);
    _ = p.pads.fetchOr(bit(i), .release);
}
fn play(e: *Editor, p: *Instance, i: usize, velocity: f32) void {
    if (e.swap) {
        std.mem.swap(project.Region, &p.edit.extra.regions[i], &p.edit.extra.regions[e.selected]);
        std.mem.swap(project.Pad, &p.edit.pattern.pads[i], &p.edit.pattern.pads[e.selected]);
        std.mem.swap(?*project.Sample, &p.edit.samples[i], &p.edit.samples[e.selected]);
        e.swap = false;
        e.say("swapped pads {d} and {d}", .{ e.selected + 1, i + 1 });
        p.publish();
    }
    e.selected = i;
    const now = p.status.step.load(.monotonic);
    if (e.record and now >= 0) {
        // Late in a step, the player meant the next one.
        const late = p.status.late.load(.monotonic);
        const s = (index(now) + @intFromBool(late)) % 16;
        const steps_ = &p.edit.pattern.pads[i].steps;
        if (steps_[s] == 0) {
            if (late) p.skip[i].store(@intCast(s + 1), .release);
            steps_[s] = if (velocity > 0.9) 2 else 1;
            p.publish();
        }
    }
    fire(p, i, velocity);
}
pub fn key(e: *Editor, p: *Instance, k: u16, down: bool) bool {
    // DAWs play notes from the plain letters, so letter shortcuts need Shift.
    if (k == 17) {
        if (down and !e.shift or !down and !p.hold.load(.monotonic)) return false;
        p.hold.store(down, .release);
        return true;
    }
    if (e.pending != null) return false;
    if (e.tab == 1) for ([_]u16{ 6, 7, 8, 9, 0, 1, 2, 3, 12, 13, 14, 15, 18, 19, 20, 21 }, 0..) |code, i| {
        if (code == k) {
            if (down) {
                e.finish(p);
                p.history.begin(p);
                e.play(p, i, if (e.shift) 1 else 0.78);
                p.history.commit(p);
            }
            return true;
        }
    };
    const arrow: i32 = switch (k) {
        124, 126 => 1,
        123, 125 => -1,
        else => 0,
    };
    if (arrow != 0) {
        const id = e.focus orelse return false;
        if (down) {
            p.history.begin(p);
            e.nudge(p, id, arrow);
        }
        return true;
    }
    const slot = std.mem.findScalar(u16, &.{ 18, 19, 20, 21, 23, 22, 26, 28 }, k);
    // Space stays with the host, where it starts the transport.
    const known = slot != null or k == 36 or e.shift and (k == 35 or k == 3 or k == 5 or k == 15);
    if (!known or !down) return known;
    e.finish(p);
    p.history.begin(p);
    defer p.history.commit(p);
    if (slot) |i| {
        if (e.shift) e.saveSlot(p, i) else e.loadSlot(p, i);
    } else switch (k) {
        36 => launch(p, .beats),
        35 => launch(p, .cloud),
        3 => set(p, .freeze, 1 - val(p, .freeze)),
        5 => e.newChord(p),
        else => e.mutate(p),
    }
    return true;
}
fn saveSlot(e: *Editor, p: *Instance, i: usize) void {
    p.storeSlot(i, e.full);
    p.publish();
    e.arm = false;
    e.slot = i;
    e.say("saved to slot {d} · {s}", .{ i + 1, if (e.full) @as([]const u8, "full sound") else "shared kit" });
}
fn loadSlot(e: *Editor, p: *Instance, i: usize) void {
    if (p.bank.used & bit(i) == 0) return e.say("slot {d} is empty · press save, then click it", .{i + 1});
    p.recallSlot(i);
    p.publish();
    e.slot = i;
    e.previous = 0;
    e.say("loaded slot {d} · {s}", .{ i + 1, std.mem.sliceTo(&p.bank.names[i], 0) });
}
/// Turns a pasted share code into the current setup or into bank slots.
pub fn paste(e: *Editor, p: *Instance, code: []const u8) void {
    e.finish(p);
    p.history.begin(p);
    defer p.history.commit(p);
    const result = share.load(p, code) catch {
        e.say("that code didn't work", .{});
        return;
    };
    e.previous = 0;
    switch (result) {
        .setup => |missing| {
            e.slot = null;
            e.say("{s}", .{if (missing) @as([]const u8, "code loaded · it used a recording, load that file again") else "code loaded"});
        },
        .slots => |n| e.say("imported {d} slot{s}", .{ n, if (n == 1) "" else "s" }),
    }
}

// Musical actions --------------------------------------------------------
fn degrees(p: *Instance) usize {
    return project.scales[index(val(p, .scale))].len;
}
fn heldKeys(e: *Editor, p: *Instance) *u32 {
    return if (val(p, .lock) != 0) &p.edit.pattern.prog[e.bar] else &p.edit.pattern.keys;
}
fn newChord(e: *Editor, p: *Instance) void {
    e.heldKeys(p).* = project.randomChord(degrees(p), &e.rng);
    p.publish();
}
fn pickOne(e: *Editor, items: []const i32) i32 {
    return items[e.rng.pick(items.len)];
}
fn mutate(e: *Editor, p: *Instance) void {
    const Range = struct { id: Id, lo: i32, hi: i32 };
    for ([_]Range{
        .{ .id = .root, .lo = 0, .hi = 11 },    .{ .id = .scale, .lo = 0, .hi = 10 },     .{ .id = .position, .lo = 0, .hi = 100 },
        .{ .id = .spray, .lo = 0, .hi = 60 },   .{ .id = .size, .lo = 20, .hi = 85 },     .{ .id = .density, .lo = 25, .hi = 80 },
        .{ .id = .scan, .lo = -60, .hi = 60 },  .{ .id = .scatter, .lo = 0, .hi = 70 },   .{ .id = .reverse, .lo = 0, .hi = 50 },
        .{ .id = .fade_in, .lo = 5, .hi = 60 }, .{ .id = .fade_out, .lo = 10, .hi = 70 }, .{ .id = .width, .lo = 20, .hi = 100 },
        .{ .id = .drive, .lo = 0, .hi = 50 },   .{ .id = .reverb, .lo = 30, .hi = 85 },   .{ .id = .delay, .lo = 0, .hi = 60 },
        .{ .id = .echo, .lo = 20, .hi = 70 },   .{ .id = .time, .lo = 10, .hi = 90 },     .{ .id = .shape1, .lo = 0, .hi = 5 },
        .{ .id = .shape2, .lo = 0, .hi = 5 },   .{ .id = .rate1, .lo = 5, .hi = 60 },     .{ .id = .rate2, .lo = 5, .hi = 60 },
    }) |r| set(p, r.id, r.lo + int(e.rng.pick(index(r.hi - r.lo + 1))));
    set(p, .mode, @intFromBool(e.rng.next() >= 0.75));
    set(p, .transpose, e.pickOne(&.{ 0, 0, -12, 12, -5, 7 }));
    for ([_]Id{ .target1, .target2 }, [_]Id{ .depth1, .depth2 }) |target, depth| {
        const t = e.pickOne(&.{ 0, 0, 1, 2, 3, 4, 5, 6, 7 });
        set(p, target, t);
        // A deep pitch sweep would pull every grain out of key.
        set(p, depth, if (t == 4) 2 + int(e.rng.pick(14)) else 10 + int(e.rng.pick(51)));
    }
    e.newChord(p);
    e.say("mutated everything except the beats", .{});
}
fn hits(p: *Instance, i: usize, steps_: []const u8, v: u8) void {
    for (steps_) |s| p.edit.pattern.pads[i].steps[s] = v;
}
fn newBeat(e: *Editor, p: *Instance) void {
    const pads = &p.edit.pattern.pads;
    const kicks = [_][]const u8{ &.{ 0, 8 }, &.{ 0, 10 }, &.{ 0, 6, 8 }, &.{ 0, 3, 8, 11 }, &.{ 0, 8, 9 }, &.{ 0, 7, 10 } };
    const snares = [_][]const u8{ &.{ 4, 12 }, &.{12}, &.{ 4, 12, 15 }, &.{ 4, 13 } };
    hits(p, 0, kicks[e.rng.pick(kicks.len)], 2);
    hits(p, 1, snares[e.rng.pick(snares.len)], 1);
    if (e.rng.next() < 0.45) hits(p, 2, &.{12}, 1);
    for (0..16) |s| {
        if (s % 2 == 0 and e.rng.next() < 0.85) pads[4].steps[s] = if (s % 4 == 0) 2 else 1;
        if (s % 4 == 3 and e.rng.next() < 0.3) pads[4].steps[s] = 1;
    }
    const Extra = struct { pad: usize, chance: f32, steps: []const u8 };
    for ([_]Extra{
        .{ .pad = 5, .chance = 0.5, .steps = &.{ 6, 14 } },
        .{ .pad = 12, .chance = 0.4, .steps = &.{ 3, 7, 11 } },
        .{ .pad = 13, .chance = 0.3, .steps = &.{ 6, 10, 14 } },
        .{ .pad = 11, .chance = 0.25, .steps = &.{ 2, 10 } },
        .{ .pad = 15, .chance = 0.7, .steps = &.{ 2, 6, 10, 14 } },
        .{ .pad = 14, .chance = 0.3, .steps = &.{ 3, 11, 13 } },
        .{ .pad = 3, .chance = 0.25, .steps = &.{ 5, 7, 13, 15 } },
    }) |x| if (e.rng.next() < x.chance) {
        pads[x.pad].steps[x.steps[e.rng.pick(x.steps.len)]] = 1;
    };
    if (e.rng.next() < 0.3) for (&pads[6].steps) |*v| {
        if (e.rng.next() < 0.4) v.* = 1;
    };
}
fn factoryPad(p: *Instance, i: usize) void {
    p.edit.extra.regions[i] = .{};
    p.edit.pattern.pads[i].sound = @intCast(i);
    p.edit.replace(i, null);
}
fn isSlice(p: *Instance, i: usize) bool {
    return p.edit.pattern.pads[i].sound == 17;
}
fn slice(e: *Editor, p: *Instance, mode: enum { all, zone, grab }) void {
    const source = index(val(p, .source));
    const data = p.edit.texture(source);
    if (data.len < 32) return e.say("load a longer source first", .{});
    const center = index(p.status.pos.load(.monotonic)) * data.len / 10000;
    const count: usize = if (mode == .grab) 1 else 16;
    const span = switch (mode) {
        .all => data.len,
        .zone => data.len * @max(34, index(val(p, .spray))) / 100,
        .grab => @min(30870, data.len / 2),
    };
    const start = @min(data.len - span, center -| (if (mode == .grab) 0 else span / 2));
    if (span < count) return e.say("source too short to chop", .{});
    for (0..count) |i| p.edit.assign(if (mode == .grab) e.selected else i, source, start + i * span / count, start + (i + 1) * span / count, mode != .grab);
    p.publish();
    if (mode == .grab) e.say("grabbed the playhead into pad {d}", .{e.selected + 1}) else e.say("chopped {d:.2}s into 16 pads · {d} ms each", .{ fl(span) / 44100, span * 1000 / 44100 / 16 });
}

// Stage ------------------------------------------------------------------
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
    const half = stage_h - 26;
    if (e.previous != @intFromPtr(pcm.ptr) or e.prev_len != pcm.len) {
        e.prev_len = pcm.len;
        e.previous = @intFromPtr(pcm.ptr);
        var most: i32 = 1;
        for (&e.peaks, 0..) |*pair, i| {
            var lo: i32 = 0;
            var hi: i32 = 0;
            for (pcm[i * pcm.len / e.peaks.len .. (i + 1) * pcm.len / e.peaks.len]) |frame| {
                lo = @min(lo, frame[0]);
                hi = @max(hi, frame[0]);
            }
            most = @max(most, hi, -lo);
            pair.* = .{ @intCast(@divTrunc(-lo, 2)), @intCast(@divTrunc(hi, 2)) };
        }
        // Quiet recordings still fill the stage.
        for (&e.peaks) |*pair| for (pair) |*v| {
            v.* = @intCast(@divTrunc(@as(i32, v.*) * 2 * half, most));
        };
    }
    const gate = fl(p.status.gate.load(.monotonic)) / 1000;
    for (0..stage_h) |i| {
        const d = @abs(fl(i) / stage_h * 2 - 1);
        const a = (1 - d) * (0.10 + 0.16 * e.pulse);
        s.rect(stage_x, stage_y + int(i), stage_w, 1, Screen.mix(ground, 0x3c5adc, @intFromFloat(a * 256), 256));
    }
    const cursor = @divTrunc(int(p.status.pos.load(.monotonic)) * stage_w, 10000);
    const radius = @divTrunc(val(p, .spray) * stage_w, 200);
    for (e.peaks, 0..) |pair, i| {
        const x = int(i / 2);
        const d = int(@abs(x - cursor));
        const frame = start + i * width / e.peaks.len;
        const active = if (editing) frame >= e.cut[e.part] and frame < e.cut[e.part + 1] else @min(d, stage_w - d) <= radius;
        if (active and i % 2 == 0) s.tint(stage_x + x, stage_y, 1, stage_h, blue, 20);
        const color: u32 = if (active) Screen.mix(0x2a5f86, 0x7fd6ff, @intFromFloat(64 + 192 * gate), 256) else 0x463d6b;
        s.fine(stage_x * 2 + int(i), stage_mid * 2 - pair[1], 1, 1 + pair[0] + pair[1], color);
    }
    for ([_]i32{ stage_x, stage_x + stage_w - 12 }, [_]i32{ stage_x, stage_x + stage_w - 1 }) |x, edge| for ([_]i32{ stage_y, stage_y + stage_h - 1 }, [_]i32{ stage_y, stage_y + stage_h - 12 }) |y, top| {
        s.rect(x, y, 12, 1, rim);
        s.rect(edge, top, 1, 12, rim);
    };
    for (1..20) |i| s.rect(stage_x + @divTrunc(int(i) * stage_w, 20), stage_y + stage_h - @as(i32, if (i % 5 == 0) 7 else 3), 1, if (i % 5 == 0) 7 else 3, rim);
    // One mark per step along the top, brighter where a pad will play.
    const now = p.status.step.load(.monotonic);
    for (0..16) |i| {
        var any = false;
        for (p.edit.pattern.pads) |pad| any = any or (pad.mute == 0 and pad.steps[i] != 0);
        const on = now == int(i);
        const color: u32 = if (on) amber else if (any) if (i % 4 == 0) 0x6c6590 else 0x4a4468 else 0x1e1a2b;
        s.rect(stage_x + int(i) * 68 + 2, stage_y - 8, 64, if (on) 4 else 3, color);
    }
    if (editing) {
        for (e.cut, 0..) |frame, i| {
            if (frame < start or frame > start + width) continue;
            const x = @min(stage_x + stage_w - 2, stage_x + int((frame - start) * stage_w / width));
            const near = i == e.part or i == e.part + 1;
            s.rect(x, stage_y, if (near) 2 else 1, stage_h, if (near) green else violet);
            s.rect(if (i == 16) x - 5 else x, stage_y, 7, 7, if (near) green else violet);
        }
        if (e.hit(stage_x, stage_y, stage_w, stage_h)) {
            const frame = start + index(e.mx - stage_x) * width / stage_w;
            for (0..16) |i| if (frame >= e.cut[i] and frame < e.cut[i + 1]) {
                e.part = i;
                break;
            };
            e.boundary = std.math.clamp(if (frame - e.cut[e.part] < e.cut[e.part + 1] - frame) e.part else e.part + 1, 1, 15);
            if (e.right) e.listen(p) else e.drag = .{ .kind = .cut, .x = e.mx, .y = e.my };
        }
    } else {
        s.rect(stage_x + cursor, stage_y, 1, stage_h, blue);
        for ([_]i32{ stage_y, stage_y + stage_h }) |y| s.glow(fl((stage_x + cursor) * 2 + 1), fl(y * 2), 28, blue, 0.6);
        for (&p.status.dots) |*packed_| {
            const dot: Engine.Dot = @bitCast(packed_.load(.monotonic));
            if (!dot.live) continue;
            const life = fl(dot.life) / 255;
            const age = 1 - life;
            const column = @min(e.peaks.len - 1, @as(usize, dot.pos) * e.peaks.len / 10000);
            const reach = @max(10, fl(@max(e.peaks[column][0], e.peaks[column][1])));
            const x = fl(stage_x * 2) + fl(column) + fl(dot.pan) * 0.28 * age;
            const y = fl(stage_mid * 2) + (fl(dot.height) / 128 - 1) * reach - fl(dot.semis) * age * 3.2;
            const color: u32 = if (dot.reverse) hot else if (dot.tap) violet else blue;
            s.glow(x, std.math.clamp(y, stage_y * 2 + 4, (stage_y + stage_h) * 2 - 4), 8 + 20 * life, color, 0.25 + 0.6 * life);
            s.disc(x, std.math.clamp(y, stage_y * 2 + 4, (stage_y + stage_h) * 2 - 4), 1.6, if (dot.reverse) 0xffd0dc else 0xffffff, 0.3 + 0.7 * life);
        }
        if (e.hit(stage_x, stage_y, stage_w, stage_h)) {
            e.drag = .{ .kind = .wave, .x = e.mx, .y = e.my };
            e.move(p, e.mx, e.my);
            _ = p.pads.fetchOr(65536, .release);
        }
        if (val(p, .freeze) != 0) s.spaced(.body, stage_x + 10, stage_y + 8, blue, "FROZEN", 2);
        if (data.len == 0) s.center(.value, stage_x + stage_w / 2, stage_mid, blue, "drop a sound here, or press LOAD SOUND", 0);
    }
    if (p.status.repeating.load(.monotonic)) {
        var buf: [24]u8 = undefined;
        const str = print(&buf, "REPEAT {s}", .{ctrl.specs[@backingInt(Id.stutter)].labels.?[index(val(p, .stutter))]});
        s.spaced(.body, stage_x + stage_w - 10 - Screen.measure(.body, str, 2), stage_y + 8, hot, str, 2);
        s.frame(stage_x, stage_y, stage_w, stage_h, hot);
    }
    if (e.drag) |d| if (d.kind == .wave) {
        var buf: [48]u8 = undefined;
        const str = print(&buf, "position {d}% · spray {d}%", .{ val(p, .position), val(p, .spray) });
        s.text(.small, stage_x + stage_w / 2 - 80, stage_y + 8, ink, str);
    };
}
fn sourceName(p: *Instance) []const u8 {
    const source = index(val(p, .source));
    if (source < 6) return ctrl.specs[@backingInt(Id.source)].labels.?[source];
    return if (p.edit.samples[16]) |b| std.mem.sliceTo(&b.name, 0) else "no sound loaded";
}
/// The status line above the stage.
fn status(e: *Editor, p: *Instance) void {
    var buf: [160]u8 = undefined;
    const scale = index(val(p, .scale));
    const root = index(val(p, .root));
    const mask = p.status.keys.load(.monotonic);
    var name: [16]u8 = undefined;
    var chord: []const u8 = "no notes";
    if (mask != 0) {
        chord = print(&buf, "{s} ", .{project.chordName(mask, scale, root, &name)});
        for (0..29) |k| if (mask & bit(k) != 0) {
            const n = project.midi(scale, root, k);
            chord = buf[0 .. chord.len + print(buf[chord.len..], " {s}{d}", .{ ctrl.notes[n % 12], @as(i32, @intCast(n / 12)) - 1 }).len];
        };
    }
    var x = e.fact(stage_x, "chord", chord[0..@min(chord.len, 34)]);
    const next = p.status.chord.load(.monotonic);
    const bar = p.status.bar.load(.monotonic);
    const harmony = if (val(p, .lock) != 0) blk: {
        if (bar < 0) break :blk "locked · waiting for the clock";
        const on = @popCount(p.edit.pattern.bars);
        break :blk print(&buf, "bar {d} · looping {d} of 8", .{ bar + 1, on });
    } else if (next > 0) print(&buf, "next chord in {d}s", .{next}) else "chord held";
    x = e.fact(@max(x, 296), "harmony", harmony);
    const now = p.status.step.load(.monotonic);
    var at: [16]u8 = undefined;
    const where = if (now < 0) @as([]const u8, if (waiting(p)) "waiting for play" else "stopped") else print(&at, "step {d}/16", .{now + 1});
    x = e.fact(@max(x, 542), "beats", print(&buf, "{d} bpm · {s}{s}", .{ p.status.tempo.load(.monotonic), if (now >= 0 and val(p, .beats) == 0) "clock only" else where, if (e.record) " · REC" else "" }));
    const len = fl(p.edit.texture(index(val(p, .source))).len) / 44100;
    var more: [40]u8 = undefined;
    const extra = if (val(p, .stretch) != 0) blk: {
        const fit = val(p, .fit);
        const ratio = if (fit > 0) len / (fl(bit(index(fit - 1))) * 240 / fl(@max(1, p.status.tempo.load(.monotonic)))) else fl(val(p, .speed)) * 0.01;
        break :blk print(&more, " · STRETCH {d:.2}×", .{ratio});
    } else if (val(p, .loop) != 0) print(&more, " · LOOP {s}", .{ctrl.specs[@backingInt(Id.length)].labels.?[index(val(p, .length))]}) else "";
    const title = sourceName(p);
    _ = e.fact(@max(x, 758), "cloud", print(&buf, "{s} · {d:.1}s · {d:.0}/s · {d:.0}ms{s}", .{ title[0..@min(title.len, 14)], len, 2 * @exp2(5.906891 * fl(val(p, .density)) * 0.01), sizeMs(val(p, .size)), extra }));
}
fn fact(e: *Editor, x: i32, name: []const u8, value: []const u8) i32 {
    e.screen.text(.small, x, 57, faint, name);
    const left = x + Screen.measure(.small, name, 0) + 7;
    e.screen.text(.small, left, 57, ink, value);
    return left + Screen.measure(.small, value, 0) + 18;
}
fn noteStrip(e: *Editor, p: *Instance) void {
    const s = &e.screen;
    const y = 262;
    s.rect(0, 257, Screen.width, 1, line);
    s.spaced(.small, stage_x, y + 13, dim, "NOTES", 3);
    const scale = index(val(p, .scale));
    const size = project.scales[scale].len;
    const n = int(size) * 4 + 1;
    const keys = e.heldKeys(p);
    const live = p.status.keys.load(.monotonic);
    const left = 70;
    const span = 860;
    for (0..index(n)) |k| {
        const x = left + @divTrunc(int(k) * span, n);
        const w = left + @divTrunc((int(k) + 1) * span, n) - x - 3;
        const on = keys.* & bit(k) != 0;
        const home = k % size == 0;
        const note = project.midi(scale, index(val(p, .root)), k);
        const glow = e.lit_keys[k];
        const rimmed: u32 = if (on) violet else if (home) 0x4d4468 else 0x2f2842;
        s.rect(x, y, w, 40, Screen.mix(if (e.hover(x, y, w, 40)) violet else rimmed, blue, glow, 8));
        s.rect(x + 1, y + 1, w - 2, 38, if (on) Screen.mix(violet, 0xffffff, glow, 24) else Screen.mix(0x0d0b13, blue, glow, 24));
        const tone: u32 = if (on) dark else if (home) label else faint;
        const mid = x + @divTrunc(w, 2);
        if (home) s.disc(fl(mid * 2), fl((y + 6) * 2), 4, if (on) dark else 0x8f84b3, 1);
        s.center(.small, mid, y + 18, tone, ctrl.notes[note % 12], 0);
        var buf: [4]u8 = undefined;
        s.center(.small, mid, y + 30, if (on) 0x3b3159 else 0x5e5680, print(&buf, "{d}", .{@as(i32, @intCast(note / 12)) - 1}), 0);
        if (live & bit(k) != 0) s.rect(x, y + 38, w, 2, if (on) ink else blue);
        if (e.hit(x, y, w, 40)) {
            if (!on) {
                // Nine notes would blur the chord, so the oldest one leaves.
                if (@popCount(keys.*) >= 8) {
                    var oldest: usize = 32;
                    for (0..index(n)) |j| if (keys.* & bit(j) != 0 and (oldest == 32 or e.key_order[j] < e.key_order[oldest])) {
                        oldest = j;
                    };
                    if (oldest < 32) keys.* ^= bit(oldest);
                }
                e.key_count += 1;
                e.key_order[k] = e.key_count;
                p.key.store(@intCast(note), .release);
            }
            keys.* ^= bit(k);
        }
    }
    if (e.button(936, y + 6, 100, 28, "New chord", false, violet)) e.newChord(p);
    if (e.button(1042, y + 6, 62, 28, "Clear", false, violet)) keys.* = 0;
}

// Frame ------------------------------------------------------------------
const undo_x = 862;
const menu_row = 24;
fn topBar(e: *Editor, p: *Instance) void {
    const s = &e.screen;
    s.rect(0, 0, Screen.width, 50, 0x0a090f);
    s.rect(0, 50, Screen.width, 1, line);
    s.logo(14, 12);
    var buf: [32]u8 = undefined;
    for ([_]Id{ .cloud, .beats, .host }, [_]i32{ 112, 200, 288 }, [_]i32{ 84, 84, 84 }, [_]u32{ mint, amber, mist }) |id, x, w, color| {
        const on = val(p, id) != 0;
        const name = switch (id) {
            .cloud => if (on) "■ cloud" else "▶ cloud",
            .beats => if (on) "■ beats" else "▶ beats",
            else => "host sync",
        };
        const held = on and id != .host and waiting(p);
        if (e.button(x, 9, w, 32, name, on and !held, if (held) Screen.mix(well, color, 2, 3) else color)) if (id == .host) set(p, id, 1 - val(p, id)) else launch(p, id);
        if ((!on or held) and id != .host) s.frame(x, 9, w, 32, if (held) Screen.mix(well, color, 1, 2) else color);
    }
    s.spaced(.small, 382, 19, dim, "MASTER", 2);
    const f = e.field(p, @backingInt(Id.master));
    s.knob(446, 25, true, 0, fl(f.value) / 100, 0x2c2640, mint);
    s.text(.body, 464, 18, ink, print(&buf, "{d}%", .{f.value}));
    e.grip(p, @backingInt(Id.master), f, 428, 6, 66, 40);
    const peak = int(p.status.peak.load(.monotonic));
    for (0..8) |i| s.rect(496, 39 - int(i) * 4, 10, 3, if (int(i) * 12 < peak) if (i >= 7) hot else mint else 0x1e1a2b);
    s.rect(516, 10, 1, 30, line);
    s.spaced(.small, 526, 19, dim, "PRESETS", 2);
    for (0..8) |i| {
        const x = 582 + int(i) * 28;
        const used = p.bank.used & bit(i) != 0;
        const current = e.slot == i and used;
        const over = e.hover(x, 12, 25, 26);
        s.rect(x, 12, 25, 26, if (current) ink else if (e.arm) hot else if (over) ink else if (used) 0xbdb4dc else border);
        if (!current) s.rect(x + 1, 13, 23, 24, if (used) 0x211d2b else well);
        s.center(.body, x + 12, 25, if (current) dark else if (e.arm) hot else if (used) ink else 0x6f6787, print(&buf, "{d}", .{i + 1}), 0);
        if (e.hit(x, 12, 25, 26)) {
            if (e.right) {
                p.clearSlot(i);
                p.publish();
                e.say("cleared slot {d}", .{i + 1});
            } else if (e.arm) e.saveSlot(p, i) else e.loadSlot(p, i);
        }
    }
    if (e.button(810, 11, 48, 28, if (e.arm) "pick" else "save", e.arm, hot)) {
        e.arm = !e.arm;
        if (e.arm) e.say("click a slot to save into it", .{});
    }
    _ = e.button(undo_x, 11, 50, 28, "undo", false, if (p.history.cursor > 0 or p.history.pending != null) ink else rim);
    _ = e.button(undo_x + 54, 11, 50, 28, "redo", false, if (p.history.cursor < p.history.len) ink else rim);
    if (e.button(970, 11, 56, 28, "share", false, ink)) e.menu = .{ .id = share_menu, .x = 900, .y = 42, .w = 160, .items = &share_items };
    if (e.button(1030, 11, 74, 28, "mutate", false, ink)) e.mutate(p);
}
fn tabs(e: *Editor, p: *Instance) void {
    const s = &e.screen;
    s.rect(0, 308, Screen.width, 1, line);
    s.rect(0, 340, Screen.width, 1, line);
    var x: i32 = 10;
    for (titles, colors, 0..) |title, color, i| {
        var buf: [8]u8 = undefined;
        const str = std.ascii.upperString(&buf, title);
        const dot = i < 2;
        const w = Screen.measure(.body, str, 4) + @as(i32, if (dot) 46 else 32);
        const active = e.tab == i;
        if (active) for (0..30) |k| s.rect(x, 309 + int(k), w, 1, Screen.mix(ground, color, @intCast(k), 190));
        if (active or e.hover(x, 309, w, 31)) s.rect(x, 338, w, 3, if (active) color else Screen.mix(ground, color, 1, 2));
        if (dot) {
            const on = val(p, if (i == 0) .cloud else .beats) != 0;
            if (on) s.glow(fl((x + 18) * 2), 324 * 2, 16, color, 0.7);
            s.disc(fl((x + 18) * 2), 324 * 2, 6, if (on) color else border, 1);
        }
        s.spaced(.body, x + @as(i32, if (dot) 30 else 16), 317, if (active) color else if (e.hover(x, 309, w, 31)) color else dim, str, 4);
        if (e.hit(x, 309, w, 31)) e.tab = i;
        x += w + 4;
    }
    if (e.button(976, 311, 128, 26, "hold repeat", p.hold.load(.monotonic), hot)) p.hold.store(true, .release);
}
fn footer(e: *Editor, p: *Instance) void {
    const s = &e.screen;
    s.rect(0, 751, Screen.width, 29, 0x0a090f);
    s.rect(0, 751, Screen.width, 1, line);
    if (e.pending) |sample| {
        var buf: [96]u8 = undefined;
        s.text(.body, stage_x, 758, green, print(&buf, "{s}  ·  {d:.2}s  ·  {s}", .{ std.mem.sliceTo(&sample.name, 0), fl(sample.pcm.len) / 44100, if (sample.trimmed) @as([]const u8, "trimmed to fit") else "ready" }));
        _ = e.button(850, 753, 120, 25, "import", true, green);
        _ = e.button(980, 753, 124, 25, "cancel", false, hot);
        return;
    }
    if (e.message.len != 0) s.text(.small, stage_x, 759, ink, e.message) else if (waiting(p)) s.text(.small, stage_x, 759, amber, "waiting for your DAW to play · click a dimmed button to start it now") else s.text(.small, stage_x, 759, faint, hints[e.tab]);
    const mode: []const u8 = if (e.full) "save mode · full sound" else "save mode · shared kit";
    s.text(.small, Screen.width - stage_x - Screen.measure(.small, mode, 0), 759, faint, mode);
}
fn popup(e: *Editor, p: *Instance) void {
    const m = if (e.menu) |*m| m else return;
    const s = &e.screen;
    const h = int(m.items.len) * menu_row;
    m.y = @min(m.y, 748 - h);
    s.tint(m.x + 4, m.y + 4, m.w, h, 0, 150);
    s.rect(m.x - 1, m.y - 1, m.w + 2, h + 2, rim);
    s.rect(m.x, m.y, m.w, h, 0x110e19);
    for (m.items, 0..) |item, i| {
        const y = m.y + int(i) * menu_row;
        const over = inside(e.hover_x, e.hover_y, m.x, y, m.w, menu_row);
        const current = m.id < ctrl.specs.len and p.get(m.id) == int(i);
        if (over) s.rect(m.x, y, m.w, menu_row, 0x2a2340);
        if (current) s.rect(m.x, y, 3, menu_row, violet);
        s.text(.body, m.x + 8, y + 5, if (over or current) 0xffffff else label, item);
    }
}
/// Called once per displayed frame, before drawing.
pub fn animate(e: *Editor, p: *Instance) void {
    const struck = p.status.hits.swap(0, .monotonic);
    const used = p.status.used.swap(0, .monotonic);
    for (&e.lit_pads, 0..) |*v, i| v.* = if (struck & bit(i) != 0) 4 else v.* -| 1;
    for (&e.lit_keys, 0..) |*v, i| v.* = if (used & bit(i) != 0) 6 else v.* -| 1;
    e.pulse = if (struck & 1 != 0) 1 else e.pulse * 0.78;
    for (&e.trace, 0..) |*t, i| {
        std.mem.copyForwards(i16, t[0 .. t.len - 1], t[1..]);
        t[t.len - 1] = @intCast(p.status.sources[i].load(.monotonic));
    }
    if (e.message.len != 0) {
        e.message_age += 1;
        if (e.message_age > 150) e.message = "";
    }
    const bar = p.status.bar.load(.monotonic);
    if (e.follow and bar >= 0 and e.drag == null) e.bar = index(bar);
}
pub fn draw(e: *Editor, p: *Instance) void {
    const s = &e.screen;
    if (!s.ensure()) return;
    @memset(s.pixels, ground);
    e.topBar(p);
    e.status(p);
    e.wave(p);
    e.noteStrip(p);
    e.tabs(p);
    const tone = colors[e.tab];
    for (0..205) |i| s.rect(0, 341 + int(i) * 2, Screen.width, 2, Screen.mix(0x0a090f, tone, @intCast(205 - i), 2400));
    switch (e.tab) {
        0 => e.cloud(p),
        1 => e.beats(p),
        2 => e.pitch(p),
        3 => e.motion(p),
        4 => e.rack(p),
        5 => e.effects(p),
        6 => e.slices(p),
        7 => e.locks(p),
        else => e.bankPage(p),
    }
    e.footer(p);
    e.popup(p);
}

// Pages ------------------------------------------------------------------
fn reroll(e: *Editor, p: *Instance) void {
    set(p, .seed, 1 + int(e.rng.pick(9999)));
    e.say("new loop variation", .{});
}
fn forget(e: *Editor, p: *Instance) void {
    p.edit.replace(16, null);
    p.edit.extra.cuts = .{};
    set(p, .sample_root, 60);
    set(p, .fine, 0);
    if (val(p, .source) == 6) set(p, .source, 0);
    p.publish();
    e.say("sound removed", .{});
}
fn detect(e: *Editor, p: *Instance) void {
    if (analysis.pitch(p.edit.texture(index(val(p, .source))))) |note| {
        set(p, .sample_root, @intFromFloat(@round(note)));
        set(p, .fine, @intFromFloat(@round((@round(note) - note) * 100)));
        var buf: [8]u8 = undefined;
        e.say("tuned to {s}", .{readout(p, @backingInt(Id.sample_root), @intFromFloat(@round(note)), &buf)});
    } else e.say("pitch uncertain · tuning unchanged", .{});
}
fn cloud(e: *Editor, p: *Instance) void {
    e.group(16, dock, 668, 130, "Cloud", blue);
    _ = e.row(p, 26, dock + 30, blue, &.{ .{ .id = .position }, .{ .id = .spray }, .{ .id = .size }, .{ .id = .fade_in }, .{ .id = .fade_out }, .{ .id = .density }, .{ .id = .scan }, .{ .id = .freeze }, .{ .id = .level } });
    e.group(692, dock, 236, 130, "Texture", blue);
    _ = e.row(p, 702, dock + 30, blue, &.{ .{ .id = .reverse }, .{ .id = .width }, .{ .id = .tap } });
    e.group(936, dock, 168, 130, "Pitch", violet);
    _ = e.row(p, 948, dock + 30, violet, &.{ .{ .id = .transpose }, .{ .id = .scatter } });
    const y = dock + 138;
    e.group(16, y, 434, 130, "Time stretch", blue);
    _ = e.row(p, 26, y + 28, blue, &.{ .{ .id = .stretch }, .{ .id = .speed }, .{ .id = .fit, .w = 104 } });
    if (e.button(282, y + 50, 158, 28, "Clean stretch setup", false, blue)) {
        for ([_]Id{ .stretch, .mode, .transpose, .scatter, .spray, .size, .density, .fade_in, .fade_out, .reverse, .position }, [_]i32{ 1, 1, 0, 0, 2, 55, 82, 50, 50, 0, 0 }) |id, v| set(p, id, v);
        e.say("set up for clean stretch · original pitch, smooth overlapping grains", .{});
    }
    e.help(26, y + 108, "moves through the sound at its own speed, pitch unchanged");
    e.group(458, y, 474, 130, "Rhythm loop", blue);
    _ = e.row(p, 468, y + 28, blue, &.{ .{ .id = .loop, .w = 84 }, .{ .id = .length, .w = 96 }, .{ .id = .grid, .w = 92 }, .{ .id = .seed, .w = 76 } });
    if (e.button(826, y + 50, 96, 28, "Re-roll", false, blue)) e.reroll(p);
    e.help(468, y + 108, "grains land on the grid and repeat exactly every loop length");
    e.group(940, y, 164, 130, "Grain edge", blue);
    e.control(p, .window, 950, y + 28, 144, blue);
    const low = y + 138;
    e.group(16, low, 1088, 112, "Source", green);
    const labels = ctrl.specs[@backingInt(Id.source)].labels.?;
    for (labels, 0..) |name, i| {
        const x = 26 + int(i) * 122;
        if (e.button(x, low + 34, 116, 30, name, val(p, .source) == int(i), green)) {
            if (i == 6 and p.edit.samples[16] == null) e.say("load a sound first · press LOAD SOUND or drop a file", .{}) else set(p, .source, int(i));
        }
    }
    if (e.button(888, low + 34, 118, 30, "Load sound", false, green)) e.open = 16;
    if (e.button(1012, low + 34, 82, 30, "Forget", false, green)) e.forget(p);
    var buf: [128]u8 = undefined;
    var root: [8]u8 = undefined;
    const data = p.edit.texture(index(val(p, .source)));
    e.help(26, low + 82, print(&buf, "{s} · {d:.1}s · sample root {s} · stereo · tune and cut it on the slices tab", .{ sourceName(p), fl(data.len) / 44100, readout(p, @backingInt(Id.sample_root), val(p, .sample_root), &root) }));
}
fn stepLeft(i: usize) i32 {
    return steps_x + int(i) * 33 + int(i / 4) * 4;
}
pub fn padAt(x: i32, y: i32) ?usize {
    const col = @divFloor(x - pads_x, pad_pitch);
    const line_ = @divFloor(y - pads_y, 58);
    if (col < 0 or col > 3 or line_ < 0 or line_ > 3) return null;
    return index((3 - line_) * 4 + col);
}
fn padName(p: *Instance, i: usize, buf: []u8) []const u8 {
    const pad = &p.edit.pattern.pads[i];
    if (pad.sound == 17) return print(buf, "slice {d}", .{i + 1});
    if (pad.sound < 16) {
        const name = project.names[pad.sound];
        return std.ascii.lowerString(buf, name);
    }
    const name = if (p.edit.samples[i]) |b| std.mem.sliceTo(&b.name, 0) else if (p.edit.extra.regions[i].source < 6) "grab" else "empty";
    return name;
}
fn beats(e: *Editor, p: *Instance) void {
    const s = &e.screen;
    const pat = &p.edit.pattern;
    var buf: [48]u8 = undefined;
    const now = p.status.step.load(.monotonic);
    e.group(16, dock, 302, 262, "Pads", amber);
    for (&pat.pads, 0..) |*pad, i| {
        const x = pads_x + int(i % 4) * pad_pitch;
        const y = pads_y + int(3 - i / 4) * 58;
        const chosen = i == e.selected;
        const lit: u32 = e.lit_pads[i];
        const over = e.hover(x, y, 68, 54);
        s.rect(x, y, 68, 54, if (chosen or over) amber else border);
        s.rect(x + 1, y + 1, 66, 52, Screen.mix(0x17141f, amber, lit, 4));
        if (chosen) s.frame(x + 1, y + 1, 66, 52, amber);
        const name = padName(p, i, &buf);
        const own = pad.sound >= 16;
        const tone: u32 = if (lit > 2) dark else if (pad.mute != 0) 0x5a5274 else if (own) yellow else if (pad.sound == 15) blue else label;
        s.text(.small, x + 5, y + 6, tone, name[0..@min(name.len, 10)]);
        s.text(.small, x + 57, y + 22, if (lit > 2) dark else 0x6f6787, pad_keys[i]);
        if (pad.mute != 0) s.text(.small, x + 5, y + 22, hot, "mute");
        for (pad.steps, 0..) |v, j| {
            const here = now == int(j);
            s.fine(x * 2 + 5 + int(j) * 8, (y + 44) * 2, 6, 7, if (v == 2) 0xffffff else if (v == 1) Screen.mix(0x17141f, amber, 2, 3) else if (here) rim else 0x2c2640);
        }
        // Higher on the pad plays louder.
        if (e.hit(x, y, 68, 54)) {
            if (e.right) pad.mute ^= 1 else e.play(p, i, std.math.clamp(1 - fl(e.my - y) / 54 * 0.55, 0.45, 1));
        }
    }
    const pad = &pat.pads[e.selected];
    e.group(326, dock, 560, 262, "Sequencer", amber);
    if (e.button(steps_x, dock + 48, 74, 28, "● rec", e.record, hot)) {
        e.record = !e.record;
        e.say("{s}", .{if (e.record) @as([]const u8, "record armed · play pads while the clock runs") else "record off"});
    }
    _ = e.row(p, 418, dock + 24, amber, &.{ .{ .id = .bpm }, .{ .id = .swing }, .{ .id = .drums } });
    if (e.button(656, dock + 48, 104, 28, "New beat", false, amber)) {
        for (&pat.pads) |*v| {
            v.steps = @splat(0);
            v.rat = @splat(1);
        }
        e.newBeat(p);
    }
    if (e.button(766, dock + 48, 110, 28, "Clear all", false, amber)) for (&pat.pads) |*v| {
        v.steps = @splat(0);
        v.rat = @splat(1);
    };
    s.spaced(.small, steps_x, dock + 104, label, "STEPS ·", 2);
    var name_buf: [32]u8 = undefined;
    s.text(.small, steps_x + 54, dock + 104, amber, padName(p, e.selected, &name_buf));
    for (0..16) |i| {
        const x = stepLeft(i);
        const v = pad.steps[i];
        e.lane(x, dock + 120, 46, i, if (v == 2) amber else if (v == 1) Screen.mix(0x17141f, amber, 1, 2) else 0, amber, now);
        if (e.hit(x, dock + 120, 30, 46)) pad.steps[i] = if (e.right) 0 else if (e.shift) if (v == 2) 0 else 2 else (v + 1) % 3;
        const r = pad.rat[i];
        const top = dock + 172;
        s.rect(x, top, 30, 24, if (r > 1) rose else if (i % 4 == 0) 0x5a5078 else border);
        if (r == 1) s.rect(x + 1, top + 1, 28, 22, well);
        s.center(.small, x + 15, top + 12, if (r > 1) dark else 0x6f6787, if (r > 1) print(&buf, "×{d}", .{r}) else "·", 0);
        if (e.hit(x, top, 30, 24)) pad.rat[i] = if (e.right) 1 else r % 4 + 1;
    }
    for ([_][]const u8{ "Clear row", "Quarters", "Random", "← Shift", "Shift →" }, 0..) |name, i| {
        if (e.button(steps_x + int(i) * 109, dock + 212, 104, 28, name, false, amber)) switch (i) {
            0 => pad.steps = @splat(0),
            1 => {
                const all = pad.steps[0] != 0 and pad.steps[4] != 0 and pad.steps[8] != 0 and pad.steps[12] != 0;
                for (0..4) |j| pad.steps[j * 4] = if (all) 0 else 1;
            },
            2 => for (&pad.steps) |*v| {
                v.* = if (e.rng.next() < 0.28) if (e.rng.next() < 0.3) 2 else 1 else 0;
            },
            else => {
                const old = pad.*;
                for (0..16) |j| {
                    const k = (j + @as(usize, if (i == 3) 1 else 15)) % 16;
                    pad.steps[j] = old.steps[k];
                    pad.rat[j] = old.rat[k];
                }
            },
        };
    }
    e.group(894, dock, 210, 262, "Selected pad", amber);
    for (0..5) |i| e.knob(p, pad_level + i, 901 + int(i % 3) * 65, dock + 24 + int(i / 3) * 78, 65, amber);
    s.center(.small, 1063, dock + 108, label, "mute", 0);
    if (e.button(1036, dock + 124, 54, 28, if (pad.mute != 0) "on" else "off", pad.mute != 0, amber)) pad.mute ^= 1;
    for ([_][]const u8{ "Load pad", "Grab cloud", "Swap with", "Restore" }, 0..) |name, i| {
        if (e.button(904 + int(i % 2) * 97, dock + 186 + int(i / 2) * 33, 93, 28, if (i == 2 and e.swap) "pick a pad" else name, i == 2 and e.swap, if (i == 2) yellow else amber)) switch (i) {
            0 => e.open = e.selected,
            1 => {
                e.slice(p, .grab);
                fire(p, e.selected, 0.9);
            },
            2 => e.swap = !e.swap,
            else => {
                factoryPad(p, e.selected);
                p.publish();
            },
        };
    }
    const low = dock + 270;
    e.group(16, low, 302, 126, "Chops", green);
    for ([_][]const u8{ "Chop whole", "Chop playhead", "In order", "Keep used", "Reset kit", "Edit slices" }, 0..) |name, i| {
        if (e.button(26 + int(i % 2) * 143, low + 26 + int(i / 2) * 32, 139, 28, name, false, green)) switch (i) {
            0 => e.slice(p, .all),
            1 => e.slice(p, .zone),
            2 => for (&pat.pads, 0..) |*v, j| {
                v.steps = @splat(0);
                v.steps[j] = 1;
            },
            3 => {
                var n: usize = 0;
                for (&pat.pads, 0..) |*v, j| {
                    if (!isSlice(p, j) or std.mem.findNone(u8, &v.steps, &.{0}) != null) continue;
                    const steps_ = v.steps;
                    factoryPad(p, j);
                    v.* = project.Pad.init(j);
                    v.steps = steps_;
                    n += 1;
                }
                p.publish();
                if (n == 0) e.say("no unused chops to clear", .{}) else e.say("{d} unused chops went back to drums", .{n});
            },
            4 => {
                for (&pat.pads, 0..) |*v, j| {
                    factoryPad(p, j);
                    v.* = project.Pad.init(j);
                }
                p.publish();
            },
            else => e.tab = 6,
        };
    }
    e.group(326, low, 778, 126, "Cloud gate and stutter", blue);
    for ([_]*[16]u8{ &pat.gate, &pat.repeat }, [_]u32{ blue, hot }, [_][]const u8{ "the cloud sounds on lit steps while VCA is on", "lit steps repeat a slice of the whole mix" }, 0..) |lane_, color, about, j| {
        const y = low + 23 + int(j) * 49;
        s.text(.small, steps_x, y, dim, about);
        for (lane_, 0..) |*v, i| {
            const x = stepLeft(i);
            e.lane(x, y + 15, 28, i, if (v.* != 0) color else 0, color, now);
            if (e.hit(x, y + 15, 30, 28)) {
                v.* ^= 1;
                if (j == 0) set(p, .vca, 1);
            }
        }
    }
    _ = e.row(p, 884, low + 32, blue, &.{ .{ .id = .vca, .w = 50 }, .{ .id = .gate, .w = 70 } });
    _ = e.row(p, 1004, low + 32, hot, &.{.{ .id = .stutter, .w = 92 }});
}
/// One step of any 16-step row. Zero fill means off.
fn lane(e: *Editor, x: i32, y: i32, h: i32, i: usize, fill: u32, color: u32, now: i32) void {
    const s = &e.screen;
    const here = now == int(i);
    if (here) s.rect(x - 1, y - 1, 32, h + 2, 0xffffff);
    s.rect(x, y, 30, h, if (fill != 0) fill else if (e.hover(x, y, 30, h)) color else if (i % 4 == 0) 0x5a5078 else border);
    if (fill == 0) s.rect(x + 1, y + 1, 28, h - 2, well);
    var buf: [4]u8 = undefined;
    s.center(.small, x + 15, y + h - 11, if (fill != 0) dark else if (i % 4 == 0) dim else 0x6f6787, print(&buf, "{d}", .{i + 1}), 0);
}
fn pitch(e: *Editor, p: *Instance) void {
    const s = &e.screen;
    const pat = &p.edit.pattern;
    const scale = index(val(p, .scale));
    const root = index(val(p, .root));
    e.group(16, dock, 254, 130, "Key", violet);
    _ = e.row(p, 24, dock + 30, violet, &.{ .{ .id = .root, .w = 84 }, .{ .id = .scale, .w = 154 } });
    e.group(278, dock, 200, 130, "Chords", violet);
    _ = e.row(p, 286, dock + 30, violet, &.{ .{ .id = .chord, .w = 108 }, .{ .id = .drift } });
    e.group(486, dock, 384, 130, "Grain pitch", violet);
    _ = e.row(p, 494, dock + 30, violet, &.{ .{ .id = .mode, .w = 108 }, .{ .id = .transpose }, .{ .id = .scatter }, .{ .id = .quantize, .w = 108 } });
    e.group(878, dock, 226, 130, "Recording", green);
    _ = e.row(p, 884, dock + 30, green, &.{ .{ .id = .sample_root, .w = 76 }, .{ .id = .fine, .w = 68 } });
    if (e.button(1030, dock + 52, 66, 28, "Detect", false, green)) e.detect(p);
    const y = dock + 138;
    e.group(16, y, 1088, 254, "Chord sequence · 8 bars", violet);
    const now = p.status.bar.load(.monotonic);
    for (pat.prog, 0..) |mask, i| {
        const x = 26 + int(i) * 134;
        const on = pat.bars & bit(i) != 0;
        const playing = now == int(i);
        const chosen = e.bar == i;
        s.rect(x, y + 28, 130, 112, if (chosen or playing or e.hover(x, y + 28, 130, 112)) violet else border);
        s.rect(x + 1, y + 29, 128, 110, if (playing) 0x4a3f72 else 0x100d17);
        if (chosen) s.frame(x + 1, y + 29, 128, 110, violet);
        var buf: [16]u8 = undefined;
        s.text(.small, x + 8, y + 36, if (playing) ink else 0x6f6787, print(&buf, "{d}", .{i + 1}));
        const name = project.chordName(mask, scale, root, &buf);
        s.text(.value, x + 8, y + 54, if (on) ink else 0x5a5274, if (name.len == 0) "-" else name);
        // Each note of the chord by height.
        const n = project.scales[scale].len * 4 + 1;
        for (0..n) |k| {
            const px = (x + 8) * 2 + @divTrunc(int(k) * 228, int(n));
            const lit = mask & bit(k) != 0;
            s.fine(px, (y + 132) * 2 - @as(i32, if (lit) 24 + int(k) * 2 else 4), 6, if (lit) 24 + int(k) * 2 else 4, if (!lit) 0x2c2640 else if (on) violet else 0x4a4063);
        }
        s.disc(fl((x + 116) * 2), fl((y + 42) * 2), 9, if (playing) ink else violet, 1);
        if (!on) s.disc(fl((x + 116) * 2), fl((y + 42) * 2), 6, 0x100d17, 1);
        if (e.hit(x, y + 28, 130, 112)) {
            if (inside(e.mx, e.my, x + 102, y + 29, 28, 28)) {
                if (pat.bars == bit(i)) e.say("keep at least one chord in the loop", .{}) else pat.bars ^= @intCast(bit(i));
            } else {
                e.bar = i;
                if (e.double) pat.bars = @intCast(bit(i));
            }
        }
    }
    const low = y + 156;
    _ = e.row(p, 22, low, violet, &.{ .{ .id = .lock, .w = 92 }, .{ .id = .span, .w = 104 } });
    s.center(.small, 260, low + 6, label, "follow", 0);
    if (e.button(226, low + 22, 68, 28, if (e.follow) "on" else "off", e.follow, violet)) e.follow = !e.follow;
    var x: i32 = 306;
    for ([_][]const u8{ "Loop all", "Solo", "New progression", "Random chord", "Clear chord" }, [_]i32{ 88, 66, 138, 118, 112 }, 0..) |name, w, i| {
        if (e.button(x, low + 22, w, 28, name, false, violet)) switch (i) {
            0 => pat.bars = 255,
            1 => pat.bars = @intCast(bit(e.bar)),
            2 => {
                pat.prog = project.progression(degrees(p), &e.rng);
                set(p, .lock, 1);
            },
            3 => pat.prog[e.bar] = project.randomChord(degrees(p), &e.rng),
            else => pat.prog[e.bar] = 0,
        };
        x += w + 6;
    }
    e.help(26, low + 72, "with lock to beat on, the note keys edit the outlined chord · follow keeps the outline on the chord you hear");
}
fn motion(e: *Editor, p: *Instance) void {
    const s = &e.screen;
    for (0..2) |i| {
        const x = 16 + int(i) * 548;
        const col: u32 = if (i == 0) blue else rose;
        e.group(x, dock, 540, 340, if (i == 0) "LFO 1" else "LFO 2", lime);
        const left = x + 10;
        const top = dock + 28;
        const mid = (top + 100) * 2;
        s.rect(left, top, 520, 200, line);
        s.rect(left + 1, top + 1, 518, 198, ground);
        s.rect(left + 1, top + 100, 518, 1, 0x221d2e);
        for (1..4) |k| s.rect(left + int(k) * 130, top + 1, 1, 198, 0x16121f);
        const shape = val(p, if (i == 0) .shape1 else .shape2);
        const target = val(p, if (i == 0) .target1 else .target2);
        const depth = if (target == 10) 0 else fl(val(p, if (i == 0) .depth1 else .depth2)) * 0.01;
        const amp = depth * 184;
        const live = fl(p.status.sources[i].load(.monotonic)) / 1000;
        const phase = fl(p.status.phases[i].load(.monotonic)) / 1000;
        var before: f32 = 0;
        const faded = Screen.mix(ground, col, 1, 2);
        for (0..130) |j| {
            const t = fl(j) / 129;
            const v = if (shape >= 4) fl(e.trace[i][@min(127, j)]) / 1000 else waveform(shape, t);
            if (j > 0) s.line(fl(left * 2) + fl(j - 1) * 8 + 4, fl(mid) - before * amp, fl(left * 2) + fl(j) * 8 + 4, fl(mid) - v * amp, 3.5, faded);
            before = v;
        }
        const dot = fl(left * 2) + (if (shape >= 4) 1 else phase) * 1032 + 4;
        s.glow(dot, fl(mid) - live * amp, 26, col, 0.8);
        s.disc(dot, fl(mid) - live * amp, 8, col, 1);
        _ = e.row(p, x + 12, top + 218, lime, if (i == 0)
            &.{ .{ .id = .target1, .w = 112 }, .{ .id = .shape1, .w = 130 }, .{ .id = .sync1, .w = 100 }, .{ .id = .rate1, .w = 86 }, .{ .id = .depth1, .w = 86 } }
        else
            &.{ .{ .id = .target2, .w = 112 }, .{ .id = .shape2, .w = 130 }, .{ .id = .sync2, .w = 100 }, .{ .id = .rate2, .w = 86 }, .{ .id = .depth2, .w = 86 } });
    }
    e.help(26, dock + 358, "freeze holds the position, so an LFO on position does nothing while frozen · both LFOs are also patch sources on the rack");
}
fn waveform(shape: i32, t: f32) f32 {
    return switch (shape) {
        0 => @sin(std.math.tau * t),
        1 => 1 - 4 * @abs(@mod(t + 0.25, 1) - 0.5),
        2 => if (t < 0.5) 1 else -1,
        else => 2 * @mod(t + 0.5, 1) - 1,
    };
}
fn rack(e: *Editor, p: *Instance) void {
    const s = &e.screen;
    const pat = &p.edit.pattern;
    e.group(16, dock, 498, 126, "Env · ADSR", amber);
    _ = e.row(p, 22, dock + 28, amber, &.{ .{ .id = .attack, .w = 64 }, .{ .id = .decay, .w = 64 }, .{ .id = .sustain, .w = 64 }, .{ .id = .release, .w = 64 }, .{ .id = .trigger, .w = 100 }, .{ .id = .vca, .w = 58 }, .{ .id = .gate, .w = 72 } });
    e.group(522, dock, 178, 126, "Rnd · S+H", lime);
    _ = e.row(p, 530, dock + 28, lime, &.{ .{ .id = .random, .w = 92 }, .{ .id = .slew } });
    e.group(708, dock, 144, 126, "Ratchet", mint);
    _ = e.row(p, 712, dock + 28, mint, &.{ .{ .id = .ratchet, .w = 68 }, .{ .id = .max, .w = 68 } });
    e.group(860, dock, 244, 126, "Stutter", hot);
    _ = e.row(p, 866, dock + 28, hot, &.{ .{ .id = .stutter, .w = 84 }, .{ .id = .feedback, .w = 84 }, .{ .id = .retrigger, .w = 64 } });
    const y = dock + 134;
    e.group(16, y, 252, 262, "Step · CV", violet);
    const now = if (p.status.step.load(.monotonic) >= 0) int(p.status.cv.load(.monotonic)) else -1;
    for (pat.cv, 0..) |v, i| {
        const x = 28 + int(i) * 29;
        const id = cv_first + i;
        s.rect(x, y + 30, 25, 122, if (now == int(i)) 0xffffff else if (e.hover(x, y + 30, 25, 122)) violet else border);
        s.rect(x + 1, y + 31, 23, 120, dark);
        s.rect(x + 1, y + 91, 23, 1, border);
        const h = @divTrunc(int(@abs(v)) * 58, 100);
        s.rect(x + 3, if (v > 0) y + 91 - h else y + 91, 19, @max(1, h), violet);
        if (e.act == .scroll) e.grip(p, id, e.field(p, id), x, y + 30, 25, 122) else if (e.hit(x, y + 30, 25, 122)) {
            e.focus = id;
            if (e.right or e.double) e.store(p, id, 0, false) else {
                e.drag = .{ .kind = .cv, .id = id, .x = e.mx, .y = y + 91 };
                e.move(p, e.mx, e.my);
            }
        }
    }
    e.control(p, .cv, 28, y + 166, 100, violet);
    e.help(28, y + 236, "drag a slider up or down");
    e.group(276, y, 828, 262, "Cloud · in", mint);
    for (ctrl.targets[0..10], 0..) |name, i| {
        var buf: [16]u8 = undefined;
        s.center(.small, 396 + int(i) * 73, y + 34, label, std.ascii.lowerString(&buf, name), 0);
    }
    for ([_][]const u8{ "lfo 1", "lfo 2", "env", "rnd", "step" }, sources, 0..) |name, color, j| {
        const top = y + 46 + int(j) * 26;
        const level = @min(1, @abs(fl(p.status.sources[j].load(.monotonic))) / 1000);
        s.glow(598, fl((top + 13) * 2), 18, color, level * 0.8);
        s.disc(598, fl((top + 13) * 2), 7, color, 0.25 + 0.75 * level);
        s.text(.small, 310, top + 7, color, name);
        s.rect(358, top + 13, 730, 1, 0x221d2e);
    }
    for (0..10) |i| {
        const mid = 396 + int(i) * 73;
        // A cable runs from the highest patched jack down to the amount.
        if (pat.routes[i] != 0) {
            const first: usize = @ctz(pat.routes[i]);
            s.rect(mid - 1, y + 59 + int(first) * 26, 3, 128 - int(first) * 26, Screen.mix(ground, sources[@min(4, first)], 3, 4));
        }
        for (sources, 0..) |color, j| {
            const b: u8 = @intCast(bit(j));
            const top = y + 46 + int(j) * 26;
            const on = pat.routes[i] & b != 0;
            const x = fl(mid * 2) + 1;
            const cy = fl((top + 13) * 2);
            if (on) s.glow(x, cy, 30, color, 0.5);
            s.disc(x, cy, 17, if (on or e.hover(mid - 20, top, 40, 26)) color else 0x5a5078, 1);
            s.disc(x, cy, 13, if (on) color else 0x3a3448, 1);
            s.disc(x, cy, if (on) 5 else 7, 0x05040a, 1);
            if (e.hit(mid - 36, top, 73, 26)) pat.routes[i] ^= b;
        }
        e.knob(p, amount_first + i, mid - 36, y + 186, 73, mint);
    }
}
fn effects(e: *Editor, p: *Instance) void {
    const s = &e.screen;
    e.group(16, dock, 540, 240, "Tone", mist);
    e.group(564, dock, 540, 240, "Delay and reverb", mist);
    const top = dock + 28;
    for ([_]i32{ 26, 574 }) |x| {
        s.rect(x, top, 520, 110, line);
        s.rect(x + 1, top + 1, 518, 108, ground);
    }
    // Response of the two-pole lowpass over 20 Hz to 20 kHz.
    const cut = 200 * @exp2(6.643856 * fl(val(p, .cutoff)) * 0.01);
    var before: f32 = 0;
    for (0..130) |i| {
        const ratio = 20 * @exp2(9.96578 * fl(i) / 129) / cut;
        const a = 1 - ratio * ratio;
        const db = -10 * std.math.log10(a * a + 1.5625 * ratio * ratio);
        const y = fl((top + 34) * 2) - std.math.clamp(db, -36, 6) * 4;
        const x = 52 + fl(i) * 8 + 2;
        s.fine(@intFromFloat(x), @intFromFloat(y), if (i == 129) 2 else 8, (top + 109) * 2 - @as(i32, @intFromFloat(y)), 0x0e1c28);
        if (i > 0) s.line(x - 8, before, x, y, 3.5, blue);
        before = y;
    }
    // Echoes over four seconds at the current feedback.
    const step = 15 / fl(@max(1, p.status.tempo.load(.monotonic)));
    const div = val(p, .division);
    const sec = if (div == 0) 0.05 + 1.2 * fl(val(p, .time)) * 0.01 else step * fl(bit(index(@divTrunc(div - 1, 3)))) * ([_]f32{ 2.0 / 3.0, 1, 1.5 })[index(@mod(div - 1, 3))];
    var height = fl(val(p, .delay)) * 0.01;
    const tail = fl(val(p, .reverb)) * 0.01;
    for (0..519) |i| {
        const h = tail * 70 * @exp(-fl(i) / 150);
        s.fine(1150 + int(i) * 2, (top + 108) * 2 - @as(i32, @intFromFloat(h * 2)), 2, @as(i32, @intFromFloat(h * 2)), 0x241d38);
    }
    s.rect(580, top + 18, 3, 90, ink);
    for (1..80) |i| {
        const x = 580 + @as(i32, @intFromFloat(fl(i) * sec * 126));
        if (x > 1088 or height < 0.01) break;
        const h: i32 = @intFromFloat(height * 88);
        s.rect(x, top + 108 - h, 3, h, violet);
        height *= fl(val(p, .echo)) * 0.0085;
    }
    _ = e.row(p, 38, dock + 152, mist, &.{ .{ .id = .cutoff, .w = 86 }, .{ .id = .drive, .w = 86 }, .{ .id = .level, .w = 86 }, .{ .id = .window, .w = 120 }, .{ .id = .quantize, .w = 110 } });
    _ = e.row(p, 580, dock + 152, mist, &.{ .{ .id = .reverb, .w = 94 }, .{ .id = .delay, .w = 94 }, .{ .id = .time, .w = 94 }, .{ .id = .echo, .w = 94 }, .{ .id = .division, .w = 110 } });
    const y = dock + 248;
    e.group(16, y, 540, 130, "Stutter", hot);
    _ = e.row(p, 38, y + 30, hot, &.{ .{ .id = .stutter, .w = 100 }, .{ .id = .feedback, .w = 94 }, .{ .id = .retrigger, .w = 80 } });
    if (e.button(330, y + 44, 206, 44, "Hold to stutter", p.hold.load(.monotonic), hot)) p.hold.store(true, .release);
    e.group(564, y, 540, 130, "Output", mint);
    _ = e.row(p, 580, y + 30, mint, &.{ .{ .id = .drums, .w = 94 }, .{ .id = .master, .w = 94 }, .{ .id = .bypass, .w = 84 } });
    e.help(870, y + 54, "presets never change master");
    e.help(870, y + 70, "or bypass");
}
fn listen(e: *Editor, p: *Instance) void {
    p.preview.store((@as(u64, e.cut[e.part]) << 32) | e.cut[e.part + 1], .release);
}
fn lookAt(e: *Editor, len: usize) void {
    const w = len / e.zoom;
    e.view_start = @min(len - w, (e.cut[e.part] + e.cut[e.part + 1]) / 2 -| w / 2);
}
fn slices(e: *Editor, p: *Instance) void {
    const s = &e.screen;
    const source = e.wave_source;
    const data = p.edit.texture(source);
    var buf: [96]u8 = undefined;
    e.group(16, dock, 496, 122, "Recording and tuning", green);
    _ = e.row(p, 24, dock + 26, green, &.{.{ .id = .source, .w = 128 }});
    if (e.button(158, dock + 48, 84, 28, "Import", false, green)) e.open = 16;
    _ = e.row(p, 250, dock + 26, green, &.{ .{ .id = .sample_root, .w = 82 }, .{ .id = .fine, .w = 76 } });
    if (e.button(416, dock + 48, 86, 28, "Detect", false, green)) e.detect(p);
    e.group(520, dock, 584, 122, "Cut markers", blue);
    if (data.len < 32) {
        e.help(530, dock + 54, "load a recording or choose a factory source");
        return;
    }
    var x: i32 = 530;
    for ([_]i32{ 76, 104, 88, 40, 40, 90 }, 0..) |w, i| {
        const name = switch (i) {
            0 => "Equal",
            1 => "Transient",
            2 => print(&buf, "Zoom {d}×", .{e.zoom}),
            3 => "←",
            4 => "→",
            else => "Listen",
        };
        if (e.button(x, dock + 48, w, 28, name, i == 2 and e.zoom != 1, blue)) switch (i) {
            0, 1 => {
                e.cut = analysis.markers(data, i == 1);
                e.keepCuts(p);
            },
            2 => {
                e.zoom = if (e.zoom == 16) 1 else e.zoom * 2;
                e.lookAt(data.len);
            },
            3 => e.view_start -|= data.len / e.zoom / 2,
            4 => e.view_start = @min(data.len - data.len / e.zoom, e.view_start + data.len / e.zoom / 2),
            else => e.listen(p),
        };
        x += w + 6;
    }
    e.help(530, dock + 92, print(&buf, "slice {d} · {d} ms of {d:.2}s · drag near a marker to move it", .{ e.part + 1, (e.cut[e.part + 1] - e.cut[e.part]) * 1000 / 44100, fl(data.len) / 44100 }));
    const y = dock + 130;
    e.group(16, y, 1088, 134, "Slice to pad", green);
    s.text(.body, 28, y + 40, blue, "slice");
    s.text(.body, 28, y + 88, amber, "pad");
    for (0..16) |i| {
        const left = 84 + int(i) * 63;
        if (e.button(left, y + 28, 59, 36, print(&buf, "{d}", .{i + 1}), i == e.part, blue)) {
            e.part = i;
            e.lookAt(data.len);
            e.listen(p);
        }
        if (e.button(left, y + 76, 59, 36, print(&buf, "{d}", .{i + 1}), i == e.selected, amber)) {
            if (e.right) p.edit.extra.regions[i].protected ^= 1 else fire(p, i, 1);
            e.selected = i;
        }
        var name: [32]u8 = undefined;
        const str = padName(p, i, &name);
        s.center(.small, left + 29, y + 122, if (p.edit.extra.regions[i].protected != 0) yellow else if (p.edit.pattern.pads[i].sound >= 16) green else 0x6f6787, str[0..@min(10, str.len)], 0);
    }
    const low = dock + 272;
    const r = &p.edit.extra.regions[e.selected];
    e.group(16, low, 1088, 124, print(&buf, "Selected pad · {d}", .{e.selected + 1}), amber);
    e.knob(p, fade_id, 26, low + 28, 80, amber);
    for ([_][]const u8{ "reverse", "protect" }, [_]*u8{ &r.reverse, &r.protected }, 0..) |name, v, i| {
        const left = 116 + int(i) * 90;
        s.center(.small, left + 38, low + 34, label, name, 0);
        if (e.button(left, low + 50, 76, 28, if (v.* != 0) "on" else "off", v.* != 0, if (i == 1) yellow else amber)) v.* ^= 1;
    }
    if (e.button(320, low + 50, 150, 28, "Slice to this pad", false, green)) {
        if (r.protected != 0) e.say("pad {d} is protected", .{e.selected + 1}) else {
            p.edit.assign(e.selected, source, e.cut[e.part], e.cut[e.part + 1], true);
            e.say("slice {d} → pad {d}", .{ e.part + 1, e.selected + 1 });
        }
    }
    if (e.button(478, low + 50, 150, 28, "Apply all 16", false, green)) {
        for (0..16) |i| p.edit.assign(i, source, e.cut[i], e.cut[i + 1], true);
        e.say("updated every unprotected pad", .{});
    }
    e.help(650, low + 50, "moving a marker later leaves the pads alone");
    e.help(650, low + 66, "until you send the slice again");
}
fn locks(e: *Editor, p: *Instance) void {
    const s = &e.screen;
    e.group(16, dock, 1088, 122, "Sequencer", rose);
    _ = e.row(p, 26, dock + 28, rose, &.{ .{ .id = .beats, .w = 84 }, .{ .id = .pad_mute, .w = 92 }, .{ .id = .loop, .w = 100 }, .{ .id = .grid, .w = 104 }, .{ .id = .length, .w = 104 }, .{ .id = .seed, .w = 84 } });
    if (e.button(602, dock + 50, 92, 28, "Re-roll", false, rose)) e.reroll(p);
    e.help(716, dock + 48, "mute beats stops the pads while chords,");
    e.help(716, dock + 64, "modulation and fit keep following the clock");
    const y = dock + 130;
    e.group(16, y, 1088, 262, "Cloud step locks", violet);
    const now = p.status.step.load(.monotonic);
    for (&p.edit.extra.locks, 0..) |*lock, i| {
        const x = 26 + int(i) * 67;
        const on = e.step == i;
        if (now == int(i)) s.rect(x - 1, y + 27, 65, 56, 0xffffff);
        s.rect(x, y + 28, 63, 54, if (on or e.hover(x, y + 28, 63, 54)) violet else if (i % 4 == 0) 0x5a5078 else border);
        s.rect(x + 1, y + 29, 61, 52, if (on) 0x2b2444 else well);
        var buf: [8]u8 = undefined;
        s.center(.value, x + 31, y + 46, if (on) ink else if (i % 4 == 0) label else faint, print(&buf, "{d}", .{i + 1}), 0);
        for (0..4) |k| s.rect(x + 6 + int(k) * 13, y + 68, 11, 5, if (lock.mask & bit(k) != 0) mint else 0x3d3558);
        if (e.hit(x, y + 28, 63, 54)) {
            if (e.right) lock.* = .{} else e.step = i;
        }
    }
    const lock = &p.edit.extra.locks[e.step];
    const low = y + 102;
    for (0..4) |i| {
        const x = 26 + int(i) * 150;
        const on = lock.mask & bit(i) != 0;
        s.rect(x, low, 142, 144, if (on) 0x4f7f78 else line);
        s.rect(x + 1, low + 1, 140, 142, if (on) 0x101a1c else 0x0d0b13);
        if (i < 3) e.knob(p, lock_first + i, x + 20, low + 14, 102, if (on) mint else rim) else if (e.button(x + 16, low + 42, 110, 34, if (lock.reverse != 0) "← reverse" else "forward →", on and lock.reverse != 0, mint)) {
            lock.reverse ^= 1;
            lock.mask |= 8;
        }
        if (e.button(x + 16, low + 104, 110, 26, if (on) "locked" else "follows", on, mint)) lock.mask ^= @intCast(bit(i));
    }
    if (e.button(640, low + 42, 130, 34, "Preview step", false, violet)) p.preview_step.store(@intCast(e.step), .release);
    if (e.button(640, low + 84, 130, 34, "Clear step", false, rose)) lock.* = .{};
    e.help(796, low + 44, "a locked setting plays only on this step");
    e.help(796, low + 60, "one that follows uses the cloud tab");
    e.help(796, low + 84, "locks repeat every bar, on rhythm loop");
    e.help(796, low + 100, "grains and on cloud pad hits");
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
    const s = &e.screen;
    e.group(16, dock, 1088, 84, "Save mode", ink);
    if (e.button(26, dock + 32, 130, 32, "Full sound", e.full, ink)) e.full = true;
    if (e.button(162, dock + 32, 130, 32, "Shared kit", !e.full, ink)) e.full = false;
    e.help(310, dock + 42, if (e.full) "a slot keeps its own recording, pads, pattern and controls" else "a slot keeps the pattern and controls, and plays your current recording and pads");
    for ([_][]const u8{ "Copy setup", "Copy slots", "Paste code" }, [_]Clip{ .copy, .copy_all, .paste }, 0..) |name, kind, i| {
        if (e.button(786 + int(i) * 104, dock + 32, 100, 32, name, false, ink)) e.clip = kind;
    }
    for (0..8) |i| {
        const x = 16 + int(i % 2) * 548;
        const y = dock + 92 + int(i / 2) * 76;
        const used = p.bank.used & bit(i) != 0;
        const typing = e.rename == i or (used and e.hit(x + 44, y, 290, 70));
        if (typing and e.rename != i) {
            e.rename = i;
            e.draft = @splat(0);
        }
        const name = std.mem.sliceTo(if (typing) &e.draft else &p.bank.names[i], 0);
        var buf: [32]u8 = undefined;
        s.rect(x, y, 540, 70, if (typing) mint else if (e.slot == i and used) ink else line);
        s.rect(x + 1, y + 1, 538, 68, 0x100d17);
        s.text(.value, x + 16, y + 27, if (used) ink else 0x5a5274, print(&buf, "{d}", .{i + 1}));
        s.text(.value, x + 48, y + 18, if (typing) mint else if (used) ink else 0x5a5274, if (typing and name.len == 0) "type a name" else if (!used) "empty" else if (name.len == 0) "untitled" else name);
        s.text(.small, x + 48, y + 41, faint, if (typing) "return to save · esc to cancel" else if (!used) "available" else if (p.bank.full & bit(i) != 0) "full sound" else "shared kit");
        if (e.button(x + 352, y + 20, 84, 30, "Store", false, ink)) e.saveSlot(p, i);
        if (e.button(x + 444, y + 20, 84, 30, "Recall", false, if (used) ink else rim) and used) e.loadSlot(p, i);
    }
}
