//! Convert VST3 host buffers and event queues to Grain's internal block.
const std = @import("std");
const v = @import("vst3_abi.zig");
const c = @import("clap.zig");
const engine = @import("plugin.zig");
const controls = @import("controls.zig");
const Obj = v.Object;
pub const panic_base: u32 = 0x10000;
pub fn isPanic(id: u32) bool {
    return id >= panic_base and id < panic_base + 32;
}

fn fixed(beats: f64) ?i64 {
    if (!std.math.isFinite(beats) or @abs(beats) >= 4294967296.0) return null;
    return @intFromFloat(@round(beats * c.Transport.factor));
}
fn transport(ctx: *const v.Context) c.Transport {
    var t = c.Transport{};
    if (ctx.state & 2 != 0) t.flags |= c.Transport.playing;
    if (ctx.state & (1 << 10) != 0) {
        t.flags |= c.Transport.has_tempo;
        t.tempo = ctx.tempo;
    }
    if (ctx.state & (1 << 9) != 0) {
        t.beats = fixed(ctx.beats) orelse return .{};
        t.flags |= c.Transport.has_beats;
    }
    if (ctx.state & 4 != 0 and ctx.state & (1 << 12) != 0) {
        t.loop_start = fixed(ctx.start) orelse return t;
        t.loop_end = fixed(ctx.end) orelse return t;
        t.flags |= c.Transport.looping;
    }
    return t;
}

pub fn plain(id: u32, norm: f64) f64 {
    if (id >= controls.specs.len or !std.math.isFinite(norm)) return 0;
    const spec = controls.specs[id];
    return @as(f64, @floatFromInt(spec.min)) + @round(std.math.clamp(norm, 0, 1) * @as(f64, @floatFromInt(spec.max - spec.min)));
}
pub fn normalized(id: u32, value: f64) f64 {
    if (id >= controls.specs.len or !std.math.isFinite(value)) return 0;
    const spec = controls.specs[id];
    return std.math.clamp((value - @as(f64, @floatFromInt(spec.min))) / @as(f64, @floatFromInt(spec.max - spec.min)), 0, 1);
}
// The host supplies one ordered queue per parameter. Merge the queue
// heads instead of copying or sorting an unbounded list of points.
const Cursor = struct {
    queue: *Obj,
    index: i32 = 0,
    count: i32,
    point: c.ParamValue,
    fn advance(self: *Cursor, frames: u32) bool {
        while (self.index < self.count) {
            var offset: i32 = 0;
            var value: f64 = 0;
            const i = self.index;
            self.index += 1;
            if (self.queue.call(5, fn (*Obj, i32, *i32, *f64) callconv(.c) i32)(self.queue, i, &offset, &value) != v.ok) return false;
            if (offset < 0 or offset >= @max(frames, 1) or !std.math.isFinite(value)) continue;
            self.point.header.time = @intCast(offset);
            self.point.value = plain(self.point.id, value);
            return true;
        }
        return false;
    }
};
const Input = struct {
    midi: c.Midi = undefined,
    cursors: [controls.specs.len + 32]Cursor = undefined,
    len: usize = 0,
    remaining: u32 = 0,
    current: c.ParamValue = undefined,
    frames: u32,
    // Played keys arrive as a separate list, also in time order.
    list: ?*Obj = null,
    index: i32 = 0,
    events: i32 = 0,
    key: ?c.Note = null,
    key_out: c.Note = undefined,
    fn listen(self: *Input, list: *Obj) void {
        self.list = list;
        self.events = list.call(3, fn (*Obj) callconv(.c) i32)(list);
        self.remaining +|= @intCast(@max(0, self.events));
        self.nextKey();
    }
    fn nextKey(self: *Input) void {
        self.key = null;
        while (self.index < self.events) {
            var e: v.Event = undefined;
            const i = self.index;
            self.index += 1;
            if (self.list.?.call(4, fn (*Obj, i32, *v.Event) callconv(.c) i32)(self.list.?, i, &e) != v.ok) return;
            if (e.kind > 1 or e.bus != 0 or e.offset < 0 or e.offset >= self.frames) continue;
            const pitch = if (e.kind == 0) e.data.on.pitch else e.data.off.pitch;
            if (pitch < 0 and !(e.kind == 1 and pitch == -1 and e.data.off.id >= 0) or pitch > 127) continue;
            self.key = .{ .channel = if (e.kind == 0) e.data.on.channel else e.data.off.channel, .key = pitch, .velocity = if (e.kind == 0) e.data.on.velocity else 0, .id = if (e.kind == 0) e.data.on.id else e.data.off.id };
            self.key.?.header.kind = e.kind;
            self.key.?.header.time = @intCast(e.offset);
            return;
        }
    }
    fn init(self: *Input, changes: *Obj) void {
        const count = changes.call(3, fn (*Obj) callconv(.c) i32)(changes);
        for (0..@intCast(@max(0, count))) |i| {
            if (self.len == self.cursors.len) break;
            const q = changes.call(4, fn (*Obj, i32) callconv(.c) ?*Obj)(changes, @intCast(i)) orelse continue;
            const id = q.call(3, fn (*Obj) callconv(.c) u32)(q);
            if (id >= controls.specs.len and !isPanic(id)) continue;
            const n = q.call(4, fn (*Obj) callconv(.c) i32)(q);
            const cursor = &self.cursors[self.len];
            cursor.* = .{ .queue = q, .count = n, .point = .{ .id = id, .value = 0 } };
            if (cursor.advance(self.frames)) {
                self.len += 1;
                self.remaining +|= @intCast(n - cursor.index + 1);
            }
        }
    }
    fn size(in: *const c.Input) callconv(.c) u32 {
        const self: *Input = @ptrCast(@alignCast(in.ctx.?));
        return self.remaining;
    }
    fn get(in: *const c.Input, _: u32) callconv(.c) ?*const c.Header {
        const self: *Input = @ptrCast(@alignCast(in.ctx.?));
        if (self.key) |key| {
            const earlier = for (self.cursors[0..self.len]) |*cursor| {
                if (cursor.point.header.time <= key.header.time) break true;
            } else false;
            if (!earlier) {
                self.key_out = key;
                self.nextKey();
                return &self.key_out.header;
            }
        }
        if (self.len == 0) return null;
        var first: usize = 0;
        for (self.cursors[0..self.len], 0..) |*cursor, i| {
            if (cursor.point.header.time < self.cursors[first].point.header.time) first = i;
        }
        const cursor = &self.cursors[first];
        self.current = cursor.point;
        if (!cursor.advance(self.frames)) {
            self.len -= 1;
            self.cursors[first] = self.cursors[self.len];
        }
        if (isPanic(self.current.id)) {
            const slot = self.current.id - panic_base;
            self.midi = .{ .data = .{ @intCast(0xb0 + slot % 16), if (slot < 16) 123 else 120, 0 } };
            self.midi.header.time = self.current.header.time;
            return &self.midi.header;
        }
        return &self.current.header;
    }
};

pub fn run(plugin: *const c.Plugin, data: *v.Process, events_active: bool) i32 {
    if (data.frames < 0 or (data.precision != 0 and data.precision != 1)) return v.invalid;
    const frames: u32 = @intCast(data.frames);
    var dest = engine.Output{};
    if (data.output_count > 0) {
        const outputs = data.outputs orelse return v.invalid;
        const audio = &outputs[0];
        if (audio.channels == 2) if (audio.buffers) |b| {
            dest = .{ .double = data.precision == 1, .left = b[0], .right = b[1] };
            audio.silence = 0;
        };
    }
    var source = Input{ .frames = frames };
    if (data.changes) |changes| source.init(changes);
    if (frames > 0 and events_active) if (data.input_events) |list| source.listen(list);
    const input = c.Input{ .ctx = &source, .size = Input.size, .get = Input.get };
    const t = if (data.context) |ctx| transport(ctx) else null;
    engine.instance(plugin).run(frames, if (t) |*value| value else null, &input, dest);
    return v.ok;
}
