//! The audio thread owns this state. Times are in samples except the transport
//! cursor (sixteenths) and the scan offset (fractions of a source).
const std = @import("std");
const ctrl = @import("controls.zig");
const project = @import("project.zig");
const Fx = @import("effects.zig");
const Pair = Fx.Pair;
const both = Fx.both;
const Engine = @This();
const Id = ctrl.Id;
const clamp = std.math.clamp;
fn fl(v: anytype) f32 {
    return @floatFromInt(v);
}
fn idx(v: anytype) usize {
    return @intCast(v);
}
fn unit(v: f32) f32 {
    return clamp(v, 0, 1);
}
fn expTime(x: f32) f32 {
    return 0.002 * @exp2(10.96578 * x);
}
fn grainSize(x: f32) f32 {
    return 0.01 * @exp2(5.643856 * x);
}
fn density(x: f32) f32 {
    return 2 * @exp2(5.906891 * x);
}
fn power(n: usize) usize {
    return @as(usize, 1) << @intCast(n);
}
pub const Random = struct {
    seed: u32 = 1729,
    pub fn next(r: *Random) f32 {
        r.seed +%= 0x6d2b79f5;
        var t = r.seed;
        t = (t ^ (t >> 15)) *% (1 | t);
        t ^= t +% ((t ^ (t >> 7)) *% (61 | t));
        return fl((t ^ (t >> 14)) >> 8) / 16777216;
    }
    pub fn pick(r: *Random, n: usize) usize {
        return @intFromFloat(r.next() * fl(n));
    }
    fn bipolar(r: *Random) f32 {
        return r.next() * 2 - 1;
    }
};
const Note = struct {
    channel: i16 = -1,
    key: i16 = 60,
    id: i32 = -1,
    velocity: f32 = 1,
    fn matches(n: Note, ch: i16, k: i16, id: i32) bool {
        return n.channel >= 0 and (ch == -1 or ch == n.channel) and (k == -1 or k == n.key) and (id == -1 or id == n.id);
    }
};
const Voice = struct {
    owner: ?*project.Sample = null,
    note_id: Note = .{},
    window: usize = 0,
    sequenced: bool = false,
    pad_cloud: bool = false,
    data: project.Frames,
    pos: f64,
    inc: f64,
    wait: usize,
    age: usize = 0,
    len: usize,
    gain: Pair,
    attack: f32,
    release: f32,
    send: f32 = 0,
    choke: u8 = 0,
    drum: bool = false,

    pan_pos: f32 = 0,
    // For the editor: how the grain was drawn from the source.
    semis: i8 = 0,
    tap: bool = false,
    pan: f32 = 0,
    fn fade(v: *Voice, n: usize) void {
        v.len = @min(v.len, v.age + n);
        v.release = 1 / fl(n);
        if (v.wait != 0) v.len = 0;
    }
    fn tick(v: *Voice) Pair {
        if (v.wait != 0) {
            v.wait -= 1;
            return both(0);
        }
        const p = clamp(v.pos, 0, @as(f64, @floatFromInt(v.data.len - 1)));
        const j: usize = @intFromFloat(p);
        const a: Pair = @floatFromInt(@as(@Vector(2, i16), v.data[j]));
        const b: Pair = @floatFromInt(@as(@Vector(2, i16), v.data[@min(j + 1, v.data.len - 1)]));
        const z = a + (b - a) * both(@floatCast(p - @floor(p)));
        const u = @min(1, fl(v.age) * v.attack, fl(v.len - v.age) * v.release);
        v.age += 1;
        v.pos += v.inc;
        const gain = switch (v.window) {
            1 => u,
            2 => 0.5 - 0.5 * @cos(std.math.pi * u),
            else => u * u * (3 - 2 * u),
        };
        return z * v.gain * both(gain / 32768);
    }
};
fn stereo(p: f32, amp: f32) Pair {
    return Pair{ @sqrt(1 - p), @sqrt(1 + p) } * both(amp);
}
const Lfo = struct { phase: f32 = 0, prev: f32 = 0, hold: f32 = 0, cycles: usize = 0, value: f32 = 0 };
const Envelope = struct {
    value: f32 = 0,
    age: usize = 0,
    gate: usize = 0,
    attack: usize = 0,
    a: f32 = 0,
    d: f32 = 0,
    r: f32 = 0,
    fn tick(e: *Envelope, s: f32) void {
        if (e.age >= e.gate) e.value -= e.r * e.value else if (e.age < e.attack) e.value += (1 - e.value) * e.a else e.value += (s - e.value) * e.d;
        e.age +|= 1;
    }
};
pub const Status = struct {
    step: std.atomic.Value(i32) = .init(-1),
    bar: std.atomic.Value(i32) = .init(-1),
    pos: std.atomic.Value(u32) = .init(3500),
    keys: std.atomic.Value(u32) = .init(0),
    peak: std.atomic.Value(u32) = .init(0),
    tempo: std.atomic.Value(u32) = .init(118),
    offset: std.atomic.Value(u32) = .init(0),
    dots: [64]std.atomic.Value(u64) = @splat(.init(0)),
    // Masks the editor clears once shown: pads that fired, scale degrees that grains used.
    hits: std.atomic.Value(u32) = .init(0),
    used: std.atomic.Value(u32) = .init(0),
    // LFO 1, LFO 2, envelope, random and step CV in thousandths, then each LFO's phase.
    sources: [5]std.atomic.Value(i32) = @splat(.init(0)),
    phases: [2]std.atomic.Value(u32) = @splat(.init(0)),
    cv: std.atomic.Value(u32) = .init(0),
    gate: std.atomic.Value(u32) = .init(1000),
    // Seconds until the next automatic chord, 0 while chords are held.
    chord: std.atomic.Value(u32) = .init(0),
    // The clock is past the middle of the current step.
    late: std.atomic.Value(bool) = .init(false),
    repeating: std.atomic.Value(bool) = .init(false),
    running: std.atomic.Value(bool) = .init(false),
};
/// One grain as the editor draws it, packed so that the audio thread publishes it in a single store.
pub const Dot = packed struct(u64) {
    pos: u14 = 0,
    height: u8 = 0,
    life: u8 = 0,
    semis: i8 = 0,
    pan: i8 = 0,
    reverse: bool = false,
    tap: bool = false,
    live: bool = false,
    unused: u15 = 0,
};
rate: f32 = 44100,
fx: Fx = .{},
p: ctrl.Values = ctrl.defaults,
bank: *const project.Snapshot = undefined,
samples: [17]?*project.Sample = @splat(null),
voices: [192]Voice = undefined,
n: usize = 0,
rng: Random = .{},
notes: [128]Note = undefined,
lock: project.Lock = .{},
sequencing: bool = false,
pad_cloud: bool = false,
pad_note: Note = .{},
held: usize = 0,
scan: f64 = 0,
next: f32 = 0,
freeze: f32 = 0,
phase: f64 = 0,
step: usize = 0,
bar: i32 = -1,
seq: bool = false,
run: bool = false,
playing: bool = false,
hostTempo: f32 = 0,
tempo: f32 = 118,
keys: u32 = 0,
lastKeys: u32 = 0,
age: usize = 0,
drift: usize = 0,
lfo: [2]Lfo = @splat(.{}),
mod: [11]f32 = @splat(0),
rnd: f32 = 0,
target: f32 = 0,
cv: f32 = 0,
env: Envelope = .{},
trigs: usize = 0,
trigWait: usize = 0,
interval: usize = 0,
repeat: bool = false,
manual: bool = false,
armed: bool = false,
// A pad played live just ahead of its recorded step. Holds step + 1 so the step does not sound twice.
skip: [16]u8 = @splat(0),
tap: bool = false,
hits: u32 = 0,
used: u32 = 0,
cv_step: usize = 0,
ticks: u32 = 0,
peak: f32 = 0,
pub fn init(e: *Engine, rate: f32) !void {
    try e.fx.init(rate);
    e.* = .{ .rate = rate, .fx = e.fx };
}
pub fn begin(e: *Engine, bank: *const project.Snapshot, values: ctrl.Values) void {
    for (e.samples, bank.samples) |a, b| if (a != b) {
        var i: usize = 0;
        while (i < e.n) {
            if (e.voices[i].owner) |owner| {
                if (std.mem.findScalar(?*project.Sample, &bank.samples, owner) == null) {
                    e.n -= 1;
                    e.voices[i] = e.voices[e.n];
                    continue;
                }
            }
            i += 1;
        }
        break;
    };
    e.samples = bank.samples;
    if (e.p[@backingInt(Id.source)] != values[@backingInt(Id.source)]) e.scan = 0;
    e.bank = bank;
    e.p = values;
    if (e.lastKeys != bank.pattern.keys) {
        e.keys = bank.pattern.keys;
        e.lastKeys = e.keys;
        e.age = 0;
    }
}
fn val(e: *const Engine, id: Id) usize {
    return idx(e.p[@backingInt(id)]);
}
fn pct(e: *const Engine, id: Id) f32 {
    return fl(e.p[@backingInt(id)]) * 0.01;
}
fn on(e: *const Engine, id: Id) bool {
    return e.p[@backingInt(id)] != 0;
}
fn amt(e: *const Engine, id: Id, i: usize) f32 {
    return unit(e.pct(id) + e.mod[i] * 0.5);
}
fn pos(e: *const Engine) f32 {
    return @floatCast(@mod(e.scan + e.pct(.position) + e.freeze * 0.5, 1));
}
fn add(e: *Engine, input: Voice) void {
    var v = input;
    v.sequenced = e.sequencing;
    v.pad_cloud = e.pad_cloud;
    if (e.pad_note.channel >= 0) v.note_id = e.pad_note;
    if (e.n == e.voices.len) {
        var first: usize = 0;
        for (e.voices, 0..) |old, i| if (old.age > e.voices[first].age) {
            first = i;
        };
        e.voices[first] = v;
    } else {
        e.voices[e.n] = v;
        e.n += 1;
    }
}
fn mask(e: *Engine) u32 {
    const k = if (e.bar >= 0) e.bank.pattern.prog[idx(e.bar)] else e.keys;
    return k & ((@as(u32, 1) << @intCast(project.scales[e.val(.scale)].len * 4 + 1)) - 1);
}
fn pickKey(e: *Engine, r: *Random) Note {
    if (e.held > 0) return e.notes[r.pick(e.held)];
    var bits = e.mask();
    if (bits == 0) return .{};
    for (0..r.pick(@popCount(bits))) |_| bits &= bits - 1;
    e.used |= @as(u32, 1) << @intCast(@ctz(bits));
    return .{ .key = @intCast(project.midi(e.val(.scale), e.val(.root), @ctz(bits))) };
}
fn snapped(e: *Engine, pitch: f32) f32 {
    const chord = e.mask();
    const n = project.scales[e.val(.scale)].len;
    var best = pitch;
    var distance: f32 = 1000;
    for (0..4 * n + 1) |i| {
        if (e.val(.quantize) == 2 and chord != 0 and chord & (@as(u32, 1) << @intCast(i)) == 0) continue;
        const pc = fl(project.midi(e.val(.scale), e.val(.root), i)) - 60;
        const candidate = pc + 12 * @round((pitch - pc) / 12);
        if (@abs(candidate - pitch) < distance) {
            best = candidate;
            distance = @abs(candidate - pitch);
        }
    }
    return best;
}
fn grain(e: *Engine, r: *Random, key: ?Note, offset: f32, amp: f32, wait: usize, scale: f32) void {
    const data = e.bank.texture(e.val(.source));
    if (data.len < 2) return;
    const position = if (e.lock.mask & 1 != 0) fl(e.lock.position) * 0.01 else @mod(e.pos() + r.bipolar() * e.amt(.spray, 1) * 0.5, 1);
    const k = key orelse e.pickKey(r);
    const midi = k.channel >= 0;
    var semis = fl(e.p[@backingInt(Id.transpose)]) + offset + e.mod[4] * 12;
    if (midi or (!e.on(.mode) and (key != null or e.mask() != 0))) {
        semis += fl(k.key) - 60;
        if (r.next() < e.pct(.scatter)) {
            semis += ([_]f32{ 12, -12, 24, 7 })[r.pick(4)];
            if (e.on(.quantize)) semis = e.snapped(semis);
        }
    } else {
        semis += r.bipolar() * e.pct(.scatter) * 12;
        if (e.on(.quantize) and e.on(.scatter)) semis = e.snapped(semis);
    }
    if (e.lock.mask & 4 != 0) semis = fl(e.lock.pitch);
    semis += 60 - fl(e.val(.sample_root)) + e.pct(.fine);
    const inc = @exp2(clamp(semis, -96, 96) / 12) * 44100 / e.rate;
    const size = if (e.lock.mask & 2 != 0) grainSize(fl(e.lock.size) * 0.01) else grainSize(e.amt(.size, 2)) * scale;
    const len = @max(1, @as(usize, @intFromFloat(@min(size * e.rate, fl(data.len) * 0.9 / inc))));
    const span = fl(len) * inc;
    const start = clamp(position * fl(data.len), 0, @max(0, fl(data.len) - span - 1));
    const rev = if (e.lock.mask & 8 != 0) e.lock.reverse != 0 else r.next() < e.pct(.reverse);
    const gain = amp * k.velocity * 0.68 / @sqrt(@max(1, density(e.pct(.density)) * grainSize(e.pct(.size)) * 0.7));
    const a = @max(0.02, e.amt(.fade_in, 8));
    const b = @max(0.02, e.amt(.fade_out, 8));
    const norm = @max(1, a + b) / fl(len);
    const pan = r.bipolar() * e.amt(.width, 5);
    e.add(.{ .data = data, .pos = if (rev) start + span else start, .inc = if (rev) -inc else inc, .wait = wait, .len = len, .gain = stereo(pan, gain), .attack = norm / a, .release = norm / b, .note_id = k, .window = e.val(.window), .owner = if (e.val(.source) == 6) e.samples[16] else null, .pan_pos = position, .pan = pan, .tap = e.tap, .semis = @intFromFloat(clamp(semis, -96, 96)) });
}
pub fn note(e: *Engine, channel: i16, k: usize, velocity: f32, id: i32) void {
    if (k >= 128 or !std.math.isFinite(velocity)) return;
    if (velocity <= 0) return e.release(channel, @intCast(k), id, false);
    if (channel < 0 or channel >= 16) return;
    const n = Note{ .key = @intCast(k), .channel = channel, .id = id, .velocity = unit(velocity) };
    if (channel == 9 and k >= 36 and k < 52) {
        e.pad_note = n;
        e.pad(k - 36, n.velocity, 0, &e.rng);
        e.pad_note = .{};
        return;
    }
    if (e.held == e.notes.len) return;
    e.notes[e.held] = n;
    e.held += 1;
    e.grain(&e.rng, n, 0, 1, 0, 1);
    e.next = 0.6 * e.rate / density(e.pct(.density));
}
pub fn release(e: *Engine, ch: i16, k: i16, id: i32, choke: bool) void {
    var i: usize = 0;
    while (i < e.held) {
        if (!e.notes[i].matches(ch, k, id)) {
            i += 1;
            continue;
        }
        e.held -= 1;
        e.notes[i] = e.notes[e.held];
    }
    for (e.voices[0..e.n]) |*v| {
        if (!v.note_id.matches(ch, k, id)) continue;
        if (choke) v.len = 0 else if (!v.drum and !v.pad_cloud) v.fade(idxRate(0.025 * e.rate));
    }
}
pub fn audition(e: *Engine, start: usize, end: u32) void {
    const data = e.bank.texture(e.val(.source));
    if (start >= end or end > data.len) return;
    const inc = 44100 / e.rate;
    e.add(.{ .owner = if (e.val(.source) == 6) e.samples[16] else null, .data = data[start..end], .pos = 0, .inc = inc, .wait = 0, .len = idxRate(fl(end - start) / inc), .attack = 1 / (0.002 * e.rate), .release = 1 / (0.004 * e.rate), .gain = both(0.5), .choke = 3 });
}
/// A key plays its own pitch. Without one, each grain picks a note from the chord.
pub fn burst(e: *Engine, key: ?usize) void {
    e.tap = true;
    defer e.tap = false;
    const k: ?Note = if (key) |n| .{ .key = @intCast(n) } else null;
    for (0..3 + e.val(.tap) * 22 / 100) |_| e.grain(&e.rng, k, 0, 0.65, e.rng.pick(idxRate(e.rate * 0.14)), 0.6 + e.rng.next() * 0.8);
}
fn idxRate(x: f32) usize {
    return @max(1, @as(usize, @intFromFloat(x)));
}
pub fn pad(e: *Engine, i: usize, vel: f32, wait: usize, r: *Random) void {
    const p = e.bank.pattern.pads[i];
    if (p.mute != 0) return;
    const amp = vel * fl(p.level) * 0.01;
    e.hits |= @as(u32, 1) << @intCast(i);
    if (p.sound == 15) {
        e.pad_cloud = true;
        e.tap = true;
        defer {
            e.pad_cloud = false;
            e.tap = false;
        }
        const key = e.pickKey(r);
        for (0..3 + idx(p.decay) * 22 / 100) |_| e.grain(r, key, fl(p.pitch), amp, wait + r.pick(idxRate(e.rate * 0.14)), 0.6 + r.next() * 0.8);
        return;
    }
    const data = e.bank.padFrames(i);
    if (data.len == 0) return;
    const region = e.bank.extra.regions[i];
    const rev = region.reverse != 0;
    const fade = fl(region.fade) * 0.001 * e.rate;
    const choke: u8 = if (p.sound == 4 or p.sound == 5) 1 else if (p.sound == 17) 2 else 0;
    const inc = @exp2(fl(p.pitch) / 12) * 44100 / e.rate;
    const len = idxRate(fl(data.len) * fl(p.decay) * 0.01 / inc);
    e.add(.{ .data = data, .owner = e.samples[i], .pos = if (rev) fl(data.len - 1) else 0, .inc = if (rev) -inc else inc, .wait = wait, .len = len, .attack = 1 / @max(1, fade, 0.0005 * e.rate), .release = 1 / @max(1, fade, if (p.decay < 100) fl(len) * 0.6 else 0.005 * e.rate), .gain = stereo(fl(p.pan) * 0.01, amp * 0.5), .drum = true, .send = fl(p.send) * 0.01, .choke = choke });
}
pub fn transport(e: *Engine, playing: bool, bpm: f32, beats: ?f64) void {
    e.hostTempo = if (std.math.isFinite(bpm) and bpm > 0) clamp(bpm, 10, 999) else 0;
    e.playing = playing;
    e.clock();
    if (e.seq and e.on(.host)) if (beats) |b| {
        const target = @mod(b * 4, 1048576);
        if (@abs(e.phase - target) > 0.001) {
            e.phase = target;
            e.step = @intFromFloat(@ceil(target - 0.000001));
            const current: usize = @intFromFloat(@floor(target));
            if (current % 2 == 1 and target - @floor(target) < e.pct(.swing) * 0.66) e.step = current;
            e.harmony(current);
            const cyc = if (e.on(.loop)) current % (16 * power(e.val(.length))) else current;
            e.cv_step = (cyc / clockDiv(e.val(.cv))) % 8;
            e.cv = fl(e.bank.pattern.cv[e.cv_step]) * 0.01;
            if (e.on(.stretch) and e.on(.fit) and !e.on(.freeze)) e.scan = @mod(target / fl(16 * power(e.val(.fit) - 1)), 1);
            e.ticks = 0;
            for (e.voices[0..e.n]) |*voice| if (voice.wait > 0) {
                voice.len = 0;
            };
            e.trigs = 0;
        }
    };
}
pub fn clock(e: *Engine) void {
    const allow = !e.on(.host) or e.playing;
    e.tempo = if (e.on(.host) and e.hostTempo > 0) e.hostTempo else fl(e.val(.bpm));
    e.run = allow and e.on(.cloud);
    const seq = allow;
    if (!e.on(.beats) or e.on(.pad_mute)) {
        for (e.voices[0..e.n]) |*v| if (v.sequenced and v.wait > 0) {
            v.len = 0;
        };
    }
    if (seq != e.seq) {
        e.seq = seq;
        e.step = 0;
        e.phase = 0;
        e.bar = -1;
        e.trigs = 0;
        e.env = .{};
        if (!seq) for (e.voices[0..e.n]) |*voice| if (voice.wait > 0) {
            voice.len = 0;
        };
        if (!e.manual) e.fx.engage(0) else if (e.armed) e.fx.engage(e.repeatLen());
        e.armed = false;
        e.skip = @splat(0);
        e.repeat = false;
    }
    if (!e.on(.lock)) e.bar = -1;
}
fn harmony(e: *Engine, s: usize) void {
    if (!e.on(.lock)) return;
    var bits = e.bank.pattern.bars;
    for (0..(s / 16 / power(e.val(.span))) % @popCount(bits)) |_| bits &= bits - 1;
    e.bar = @ctz(bits);
}
fn reps(e: *Engine, r: *Random) usize {
    return if (r.next() < e.amt(.ratchet, 9)) 2 + r.pick(e.val(.max) - 1) else 1;
}
fn clockDiv(i: usize) usize {
    return ([_]usize{ 1, 2, 4, 16 })[i];
}
fn stepFrames(e: *Engine) f32 {
    return 15 * e.rate / e.tempo;
}
fn repeatLen(e: *Engine) usize {
    return idxRate(e.stepFrames() * 4 / fl(power(e.val(.stutter))));
}
pub fn hold(e: *Engine, want: bool) void {
    if (want == e.manual) return;
    e.manual = want;
    // While the clock runs, a held repeat waits for the next sixteenth.
    e.armed = want and e.seq;
    if (!e.armed) e.fx.engage(if (want or e.repeat) e.repeatLen() else 0);
}
fn advance(e: *Engine) void {
    const s = e.step % 16;
    const loop = e.on(.loop);
    const cyc = if (loop) e.step % (16 * power(e.val(.length))) else e.step;
    const seed: u32 = @intCast(e.val(.seed));
    var random = Random{ .seed = seed * 53 +% @as(u32, @truncate(cyc)) *% 613 };
    const r = if (loop) &random else &e.rng;
    const dur = e.stepFrames();
    const pat = &e.bank.pattern;
    if (s == 0) e.harmony(e.step);
    if (loop and cyc == 0) {
        if (!e.on(.freeze)) e.scan = 0;
        e.lfo = @splat(.{});
    }
    const trig = e.val(.trigger);
    const span = if (trig == 0) 1 else clockDiv(trig - 1);
    if (if (trig == 0) pat.gate[s] != 0 else cyc % span == 0) {
        e.trigs = e.reps(r);
        e.interval = idxRate(dur * fl(span) / fl(e.trigs));
        e.trigWait = 0;
    }
    if (cyc % clockDiv(e.val(.random)) == 0) e.target = r.bipolar();
    e.cv_step = (cyc / clockDiv(e.val(.cv))) % 8;
    e.cv = fl(pat.cv[e.cv_step]) * 0.01;
    if (e.armed) e.fx.engage(e.repeatLen());
    e.armed = false;
    const want = pat.repeat[s] != 0;
    if (!e.manual and (want != e.repeat or (want and e.on(.retrigger)))) e.fx.engage(if (want) e.repeatLen() else 0);
    e.repeat = want;
    e.lock = e.bank.extra.locks[s];
    defer e.lock = .{};
    if (loop and e.run) {
        const grid = e.val(.grid);
        const stride = 4 / power(grid);
        if (stride == 0 or s % stride == 0) {
            const length = dur * 4 / fl(power(grid));
            for (0..@as(usize, if (stride == 0) 2 else 1)) |slot| {
                random.seed = seed * 100003 +% @as(u32, @intCast(cyc * 2 + slot)) * 7919;
                const count = @min(8, @as(usize, @intFromFloat(density(e.amt(.density, 3)) * length / e.rate + r.next())));
                const n = e.reps(r);
                for (0..n) |k| for (0..@max(count, @as(usize, @intFromBool(n > 1)))) |j| {
                    const delay = length * (fl(slot) + fl(k) / fl(n)) + (if (j == 0) 0 else r.next() * e.rate * 0.006);
                    e.grain(r, null, 0, if (k == 0) 1 else 0.85, @intFromFloat(delay), 1);
                };
            }
        }
    }
    e.sequencing = true;
    defer e.sequencing = false;
    if (e.on(.beats) and !e.on(.pad_mute)) for (pat.pads, 0..) |p, i| {
        const hit = p.steps[s];
        if (e.skip[i] == s + 1) {
            e.skip[i] = 0;
            continue;
        }
        if (hit == 0) continue;
        const n = p.rat[s];
        for (0..n) |k| e.pad(i, @as(f32, if (hit == 2) 1 else 0.7) * @as(f32, if (k > 0) 0.78 else 1), @intFromFloat(fl(k) * dur / fl(n)), r);
    };
    e.step += 1;
}
fn update(e: *Engine) void {
    e.mod = @splat(0);
    var src = [_]f32{ 0, 0, e.env.value, e.rnd, e.cv };
    e.rnd += (e.target - e.rnd) * @min(1, 32 / (e.rate * (0.003 + 0.8 * e.pct(.slew) * e.pct(.slew))));
    inline for (0..2) |i| {
        const l = &e.lfo[i];
        const sy = e.val(if (i == 0) .sync1 else .sync2);
        var cycle = l.cycles;
        if (sy > 0 and e.seq) {
            const timeline = if (e.on(.loop)) @mod(e.phase, fl(16 * power(e.val(.length)))) else e.phase;
            const cycles = timeline / fl(power(sy - 1));
            l.phase = @floatCast(cycles - @floor(cycles));
            cycle = 1 + @as(usize, @intFromFloat(@floor(cycles)));
        } else {
            const hz = 0.02 * @exp2(9.22882 * e.pct(if (i == 0) .rate1 else .rate2));
            l.phase += hz * 32 / e.rate;
            if (l.phase >= 1 or cycle == 0) {
                cycle += 1;
                l.phase = @mod(l.phase, 1);
            }
        }
        if (l.cycles != cycle) {
            l.prev = l.hold;
            l.cycles = cycle;
            var r = Random{ .seed = @as(u32, @intCast(e.val(.seed) * 911 + i * 7777)) +% @as(u32, @truncate(l.cycles)) *% 31 };
            l.hold = r.bipolar();
        }
        const x = l.phase;
        src[i] = switch (e.val(if (i == 0) .shape1 else .shape2)) {
            0 => @sin(std.math.tau * x),
            1 => 1 - 4 * @abs(@mod(x + 0.25, 1) - 0.5),
            2 => if (x < 0.5) 1 else -1,
            3 => 2 * @mod(x + 0.5, 1) - 1,
            4 => l.hold,
            else => l.prev + (l.hold - l.prev) * (1 - @exp(-3 * x)),
        };
        e.lfo[i].value = src[i];
        e.mod[e.val(if (i == 0) .target1 else .target2)] += src[i] * e.pct(if (i == 0) .depth1 else .depth2);
    }
    const pat = &e.bank.pattern;
    for (pat.routes, pat.amount, 0..) |bits, a, i| for (src, 0..) |v, k| {
        if (bits & power(k) != 0) e.mod[i] += v * fl(a) * 0.01;
    };
    if (!e.on(.freeze)) e.freeze = e.mod[0];
    e.fx.tune(e.rate, e.amt(.cutoff, 6), e.pct(.time));
    if (e.on(.division)) {
        const div = e.val(.division) - 1;
        const multiplier = ([_]f32{ 2.0 / 3.0, 1, 1.5 })[div % 3];
        e.fx.delay = idxRate(@round(e.stepFrames() * fl(power(div / 3)) * multiplier));
    }
    if (e.run and !e.on(.lock)) {
        const n = project.scales[e.val(.scale)].len;
        e.age += 32;
        e.drift += 32;
        const every = e.val(.chord);
        if (every != 0 and e.age >= idxRate(e.rate * 10) * power(every - 1)) {
            e.age = 0;
            e.keys = project.randomChord(n, &e.rng);
        }
        if (e.drift >= idxRate(e.rate * 8)) {
            e.drift = 0;
            if (e.keys != 0 and e.rng.next() < 0.9 * e.pct(.drift)) {
                var bits = e.keys;
                for (0..e.rng.pick(@popCount(bits))) |_| bits &= bits - 1;
                const from: i32 = @ctz(bits);
                const octave: i32 = @intCast(n);
                const to = from + ([_]i32{ 1, -1, 2, -2, octave, -octave })[e.rng.pick(6)];
                if (to >= 0 and to <= 4 * octave and e.keys & (@as(u32, 1) << @intCast(to)) == 0) {
                    e.keys ^= @as(u32, 1) << @intCast(from);
                    e.keys |= @as(u32, 1) << @intCast(to);
                }
            }
        }
    }
}
pub fn tick(e: *Engine) Pair {
    if (e.seq) {
        const swing: f64 = if (e.step % 2 == 1) e.pct(.swing) * 0.66 else 0;
        if (e.phase + 0.0000001 >= @as(f64, @floatFromInt(e.step)) + swing) e.advance();
        e.phase += @as(f64, e.tempo) / (15 * @as(f64, e.rate));
        if (e.trigs > 0) {
            if (e.trigWait == 0) {
                e.trigs -= 1;
                e.trigWait = e.interval;
                const a = expTime(e.pct(.attack)) * e.rate;
                e.env = .{ .value = e.env.value, .attack = idxRate(a), .gate = idxRate(fl(e.interval) * e.pct(.gate)), .a = 1 - @exp(-3 / a), .d = 1 - @exp(-3 / (expTime(e.pct(.decay)) * e.rate)), .r = 1 - @exp(-3 / (expTime(e.pct(.release)) * e.rate)) };
            }
            e.trigWait -= 1;
        }
    }
    e.env.tick(e.pct(.sustain));
    if (e.ticks % 32 == 0) e.update();
    e.ticks +%= 1;
    if (e.run or e.held > 0) {
        if (!e.on(.freeze)) {
            const speed = e.pct(.scan);
            if (e.on(.stretch)) {
                if (e.seq and e.val(.fit) > 0) e.scan = e.phase / fl(16 * power(e.val(.fit) - 1)) else e.scan += e.pct(.speed) * 44100 / (e.rate * fl(@max(1, e.bank.texture(e.val(.source)).len)));
            } else e.scan += speed * @abs(speed) * 0.15 / e.rate;
            e.scan -= @floor(e.scan);
        }
        if (!(e.on(.loop) and e.seq and e.run)) {
            if (e.next <= 0) {
                e.grain(&e.rng, null, 0, 1, 0, 1);
                e.next += (0.6 + e.rng.next() * 0.8) * e.rate / density(e.amt(.density, 3));
            }
            e.next -= 1;
        }
    } else e.next = 0;
    var cloud = both(0);
    var kit = both(0);
    var send = both(0);
    var i: usize = 0;
    while (i < e.n) {
        const v = &e.voices[i];
        if (v.age >= v.len) {
            e.n -= 1;
            v.* = e.voices[e.n];
            continue;
        }
        if (v.choke > 0 and v.wait == 0 and v.age == 0) {
            for (e.voices[0..e.n]) |*old| if (old.age != 0 and old.choke == v.choke) old.fade(idxRate(e.rate * 0.012));
        }
        const x = v.tick();
        if (v.drum) {
            kit += x;
            send += x * both(v.send * e.pct(.drums) * 0.5);
        } else cloud += if (v.pad_cloud) x * both(e.pct(.drums) * 0.5) else x;
        i += 1;
    }
    const gate = if (e.seq and e.on(.vca)) e.env.value else 1;
    const out = e.fx.tick(cloud, kit, send, .{ .level = e.pct(.level) * gate * unit(1 + e.mod[7]), .drive = e.pct(.drive), .drums = e.pct(.drums), .delay = e.pct(.delay), .feedback = e.pct(.echo), .verb = e.pct(.reverb), .master = e.pct(.master), .repeat = e.pct(.feedback) });
    if (e.on(.bypass)) return both(0);
    e.peak = @max(e.peak, @reduce(.Max, @abs(out)));
    return out;
}
pub fn report(e: *Engine, s: *Status) void {
    s.step.store(if (e.seq and e.step > 0) @intCast((e.step - 1) % 16) else -1, .monotonic);
    s.bar.store(e.bar, .monotonic);
    s.pos.store(@intFromFloat(e.pos() * 10000), .monotonic);
    s.offset.store(@intFromFloat(@mod(e.scan + e.freeze * 0.5, 1) * 10000), .monotonic);
    s.keys.store(e.mask(), .monotonic);
    s.peak.store(@intFromFloat(e.peak * 100), .monotonic);
    e.peak *= 0.96;
    s.tempo.store(@intFromFloat(@round(e.tempo)), .monotonic);
    _ = s.hits.fetchOr(e.hits, .monotonic);
    _ = s.used.fetchOr(e.used, .monotonic);
    e.hits = 0;
    e.used = 0;
    for (&s.sources, [_]f32{ e.lfo[0].value, e.lfo[1].value, e.env.value, e.rnd, e.cv }) |*out, v| out.store(@intFromFloat(v * 1000), .monotonic);
    for (&s.phases, e.lfo) |*out, l| out.store(@intFromFloat(l.phase * 1000), .monotonic);
    s.cv.store(@intCast(e.cv_step), .monotonic);
    s.gate.store(if (e.seq and e.on(.vca)) @intFromFloat(unit(e.env.value) * 1000) else 1000, .monotonic);
    const every = e.val(.chord);
    s.chord.store(if (e.run and !e.on(.lock) and every != 0) @intFromFloat(@ceil(fl(idxRate(e.rate * 10) * power(every - 1) -| e.age) / e.rate)) else 0, .monotonic);
    s.late.store(e.seq and e.step > 0 and e.phase - @as(f64, @floatFromInt(e.step - 1)) > 0.5, .monotonic);
    s.running.store(e.seq, .monotonic);
    s.repeating.store(e.fx.repeat != 0 and e.fx.record == 0, .monotonic);
    var n: usize = 0;
    for (e.voices[0..e.n]) |v| {
        if (v.drum or v.wait != 0 or v.age >= v.len or v.choke == 3) continue;
        if (n == s.dots.len) break;
        // Hash the position so that a grain keeps its height as voices move in the pool.
        const hash = @as(u32, @intFromFloat(v.pan_pos * 1000000)) *% 2654435761;
        const dot = Dot{ .live = true, .pos = @intFromFloat(clamp(v.pan_pos, 0, 1) * 10000), .height = @truncate(hash >> 24), .life = @intFromFloat(255 * fl(v.len - v.age) / fl(v.len)), .semis = v.semis, .pan = @intFromFloat(clamp(v.pan, -1, 1) * 100), .reverse = v.inc < 0, .tap = v.tap };
        s.dots[n].store(@bitCast(dot), .monotonic);
        n += 1;
    }
    for (s.dots[n..]) |*dot| dot.store(0, .monotonic);
}
