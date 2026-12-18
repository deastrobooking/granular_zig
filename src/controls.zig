const std = @import("std");
const c = @import("clap.zig");
const Labels = []const []const u8;
const Spec = struct { name: []const u8, min: i32 = 0, max: i32 = 100, initial: i32, labels: ?Labels = null };
fn range(name: []const u8, min: i32, max: i32, initial: i32) Spec {
    return .{ .name = name, .min = min, .max = max, .initial = initial };
}
fn pct(name: []const u8, initial: i32) Spec {
    return range(name, 0, 100, initial);
}
fn choice(name: []const u8, labels: Labels, initial: i32) Spec {
    return .{ .name = name, .max = @intCast(labels.len - 1), .initial = initial, .labels = labels };
}
fn toggle(name: []const u8, on: i32) Spec {
    return choice(name, &.{ "Off", "On" }, on);
}
pub const notes: Labels = &.{ "C", "C#", "D", "D#", "E", "F", "F#", "G", "G#", "A", "A#", "B" };
pub const targets: Labels = &.{ "Position", "Spray", "Size", "Density", "Pitch", "Width", "Cutoff", "Volume", "Fade", "Ratchet", "Off" };
const shapes: Labels = &.{ "Sine", "Triangle", "Square", "Saw", "S+H", "Smooth random" };
const sync: Labels = &.{ "Free", "1/16", "1/8", "1/4", "1/2", "1 bar", "2 bars", "4 bars", "8 bars" };
const clocks: Labels = &.{ "1/16", "1/8", "1/4", "1 bar" };
const bars: Labels = &.{ "1 bar", "2 bars", "4 bars", "8 bars" };
// Parameter IDs are the declaration order. Append new parameters at the end.
const entries = .{
    .bypass = toggle("Bypass", 0),
    .master = pct("Master", 80),
    .cloud = toggle("Cloud", 0),
    .beats = toggle("Beats", 0),
    .host = toggle("Host sync", 1),
    .source = choice("Source", &.{ "Classic", "Glass", "Choir", "Tape strings", "Sub drone", "Bowed metal", "Sample" }, 0),
    .position = pct("Position", 35),
    .spray = pct("Spray", 15),
    .size = pct("Grain size", 60),
    .density = pct("Density", 55),
    .scan = range("Scan", -100, 100, 15),
    .freeze = toggle("Freeze", 0),
    .tap = pct("Tap burst", 40),
    .reverse = pct("Reverse", 15),
    .width = pct("Width", 60),
    .fade_in = range("Fade in", 2, 98, 45),
    .fade_out = range("Fade out", 2, 98, 45),
    .level = range("Cloud level", 0, 200, 100),
    .stretch = toggle("Stretch", 0),
    .speed = range("Speed", -200, 200, 100),
    .fit = choice("Fit to", &.{ "Speed", "1 bar", "2 bars", "4 bars", "8 bars" }, 0),
    .loop = toggle("Rhythm loop", 0),
    .grid = choice("Grid", &.{ "1/4", "1/8", "1/16", "1/32" }, 2),
    .length = choice("Length", bars, 3),
    .seed = range("Loop seed", 1, 9999, 1),
    .bpm = range("Tempo", 60, 180, 118),
    .swing = range("Swing", 0, 60, 12),
    .drums = range("Beat level", 0, 200, 200),
    .root = choice("Root", notes, 4),
    .scale = choice("Scale", &.{ "Phrygian", "Locrian", "Harmonic minor", "Phrygian dom", "Double harmonic", "Hirajoshi", "Iwato", "In sen", "Minor", "Dorian", "Lydian" }, 0),
    .mode = choice("Pitch mode", &.{ "Chord", "Fixed" }, 0),
    .transpose = range("Transpose", -24, 24, 0),
    .scatter = pct("Scatter", 30),
    .drift = pct("Note drift", 30),
    .chord = choice("New chord", &.{ "Hold", "10 s", "20 s", "40 s", "80 s", "160 s" }, 3),
    .lock = toggle("Chord seq", 0),
    .span = choice("Per chord", bars[0..3], 0),
    .vca = toggle("Gate VCA", 0),
    .gate = range("Gate length", 10, 100, 50),
    .attack = pct("Attack", 35),
    .decay = pct("Decay", 60),
    .sustain = pct("Sustain", 60),
    .release = pct("Release", 55),
    .trigger = choice("Trigger", &.{ "Gate lane", "1/16", "1/8", "1/4", "1 bar" }, 0),
    .random = choice("RND clock", clocks, 1),
    .slew = pct("RND slew", 25),
    .cv = choice("CV clock", clocks, 1),
    .stutter = choice("Repeat", &.{ "1/4", "1/8", "1/16", "1/32", "1/64" }, 2),
    .feedback = range("Repeat level", 30, 100, 100),
    .retrigger = toggle("Retrigger", 0),
    .ratchet = pct("Ratchet", 0),
    .max = range("Ratchet max", 2, 4, 3),
    .target1 = choice("LFO 1 target", targets, 0),
    .shape1 = choice("LFO 1 shape", shapes, 0),
    .sync1 = choice("LFO 1 sync", sync, 0),
    .rate1 = pct("LFO 1 rate", 25),
    .depth1 = pct("LFO 1 depth", 30),
    .target2 = choice("LFO 2 target", targets, 2),
    .shape2 = choice("LFO 2 shape", shapes, 5),
    .sync2 = choice("LFO 2 sync", sync, 0),
    .rate2 = pct("LFO 2 rate", 35),
    .depth2 = pct("LFO 2 depth", 30),
    .cutoff = pct("Lowpass", 80),
    .drive = pct("Drive", 15),
    .reverb = pct("Reverb", 30),
    .delay = pct("Delay", 30),
    .time = pct("Delay time", 45),
    .echo = pct("Feedback", 45),
    .pad_mute = toggle("Mute sequence", 0),
    .sample_root = range("Sample root", 0, 127, 60),
    .fine = range("Fine cents", -100, 100, 0),
    .window = choice("Window", &.{ "Smooth", "Linear", "Cosine" }, 0),
    .quantize = choice("Scatter to", &.{ "Free", "Scale", "Chord" }, 0),
    .division = choice("Delay sync", &.{ "Free", "1/16 T", "1/16", "1/16 D", "1/8 T", "1/8", "1/8 D", "1/4 T", "1/4", "1/4 D" }, 0),
};
pub const Id = std.meta.FieldEnum(@TypeOf(entries));
pub const specs = blk: {
    var a: [@typeInfo(@TypeOf(entries)).@"struct".field_names.len]Spec = undefined;
    for (@typeInfo(@TypeOf(entries)).@"struct".field_names, 0..) |name, i| a[i] = @field(entries, name);
    break :blk a;
};
pub const Values = [specs.len]i32;
pub const defaults: Values = blk: {
    var a: Values = undefined;
    for (specs, 0..) |s, i| a[i] = s.initial;
    break :blk a;
};
pub fn count(_: *const c.Plugin) callconv(.c) u32 {
    return specs.len;
}
pub fn info(_: *const c.Plugin, id: u32, out: *c.ParamInfo) callconv(.c) bool {
    if (id >= specs.len) return false;
    const s = specs[id];
    out.* = .{ .id = id, .flags = 1 | 32 | @as(u32, if (id == @backingInt(Id.bypass)) 16 else 0) | @as(u32, if (s.labels != null) 65536 else 0), .min = @floatFromInt(s.min), .max = @floatFromInt(s.max), .default = @floatFromInt(s.initial) };
    @memcpy(out.name[0..s.name.len], s.name);
    return true;
}
pub fn label(id: usize, value: i32, buf: []u8) []const u8 {
    if (specs[id].labels) |ls| return ls[@intCast(value)];
    return std.fmt.bufPrint(buf, "{d}", .{value}) catch "";
}
pub fn format(_: *const c.Plugin, id: u32, v: f64, out: [*]u8, n: u32) callconv(.c) bool {
    if (id >= specs.len or !std.math.isFinite(v) or n == 0) return false;
    var buf: [32]u8 = undefined;
    const str = label(id, limit(id, v), &buf);
    if (str.len >= n) return false;
    @memcpy(out[0..str.len], str);
    out[str.len] = 0;
    return true;
}
pub fn limit(id: usize, v: f64) i32 {
    const s = specs[id];
    return @intFromFloat(@round(std.math.clamp(v, @as(f64, @floatFromInt(s.min)), @as(f64, @floatFromInt(s.max)))));
}
pub fn parse(_: *const c.Plugin, id: u32, str: c.String, out: *f64) callconv(.c) bool {
    if (id >= specs.len) return false;
    if (specs[id].labels) |ls| for (ls, 0..) |l, i| {
        if (std.ascii.eqlIgnoreCase(std.mem.span(str), l)) {
            out.* = @floatFromInt(i);
            return true;
        }
    };
    const n = std.fmt.parseInt(i32, std.mem.span(str), 10) catch return false;
    if (n < specs[id].min or n > specs[id].max) return false;
    out.* = @floatFromInt(n);
    return true;
}
