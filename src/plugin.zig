const std = @import("std");
const c = @import("clap.zig");
const controls = @import("controls.zig");
const Engine = @import("engine.zig");
const proj = @import("project.zig");
const Changes = @import("changes.zig");
const mac = @import("builtin").os.tag == .macos;
const cocoa = @import("cocoa.zig");
const Atomic = std.atomic.Value;
pub const Output = struct {
    left: ?[*]u8 = null,
    right: ?[*]u8 = null,
    double: bool = false,
    fn write(o: Output, i: usize, x: @Vector(2, f32)) void {
        inline for (.{ o.left, o.right }, 0..) |ptr, j| if (ptr) |p| {
            if (o.double) @as([*]align(1) f64, @ptrCast(p))[i] = x[j] else @as([*]align(1) f32, @ptrCast(p))[i] = x[j];
        };
    }
};
pub const Instance = struct {
    plugin: c.Plugin,
    host: *const c.Host,
    view: ?*cocoa.View = null,
    changes: Changes = .{},
    engine: Engine = .{},
    status: Engine.Status = .{},
    values: [controls.specs.len]Atomic(i32) = blk: {
        var a: [controls.specs.len]Atomic(i32) = undefined;
        for (controls.defaults, 0..) |v, i| a[i] = .init(v);
        break :blk a;
    },
    edit: proj.Snapshot = .{},
    exchange: proj.Exchange = .{},
    bank: proj.Bank = .{},
    history: @import("history.zig") = .{},
    preview: Atomic(u64) = .init(0),
    preview_step: Atomic(u8) = .init(16),
    pads: Atomic(u32) = .init(0),
    // Velocity in percent for each bit of pads.
    velocity: [16]Atomic(u8) = @splat(.init(100)),
    // Step + 1 of a hit recorded ahead of the clock.
    skip: [16]Atomic(u8) = @splat(.init(0)),
    // MIDI note of a key tapped on the note strip.
    key: Atomic(u8) = .init(0),
    hold: Atomic(bool) = .init(false),
    // Cloud or Beats was started by hand. They run on their own until the host plays.
    solo: Atomic(bool) = .init(false),
    recall: Atomic(bool) = .init(false),
    pub fn clearSlot(self: *Instance, i: usize) void {
        const mask = ~(@as(u32, 1) << @intCast(i));
        self.bank.used &= mask;
        self.bank.full &= mask;
        self.bank.slots[i] = .{};
        self.bank.names[i] = @splat(0);
        proj.releaseAll(&self.bank.audio[i]);
    }
    pub fn storeSlot(self: *Instance, i: usize, full: bool) void {
        self.clearSlot(i);
        const mask = @as(u32, 1) << @intCast(i);
        self.bank.used |= mask;
        const patch = self.capture();
        self.bank.slots[i] = patch;
        if (full) {
            self.bank.full |= mask;
            self.bank.audio[i] = proj.retain(self.edit.samples);
        }
        const source: usize = @intCast(patch.values[@backingInt(controls.Id.source)]);
        const name = if (source == 6 and self.edit.samples[16] != null) std.mem.sliceTo(&self.edit.samples[16].?.name, 0) else controls.specs[@backingInt(controls.Id.source)].labels.?[source];
        const n = @min(name.len, 23);
        @memcpy(self.bank.names[i][0..n], name[0..n]);
    }
    pub fn recallSlot(self: *Instance, i: usize) void {
        const mask = @as(u32, 1) << @intCast(i);
        if (self.bank.used & mask == 0) return;
        var patch = self.bank.slots[i];
        if (self.bank.full & mask != 0) {
            self.edit.clear();
            self.edit.samples = proj.retain(self.bank.audio[i]);
        } else {
            for ([_]controls.Id{ .source, .sample_root, .fine }) |id| patch.values[@backingInt(id)] = self.get(@backingInt(id));
            patch.extra.regions = self.edit.extra.regions;
            patch.extra.cuts = self.edit.extra.cuts;
            for (&patch.pattern.pads, self.edit.pattern.pads) |*pad, current| pad.sound = current.sound;
        }
        // Output level and bypass belong to the mix, so a slot never changes them.
        for ([_]controls.Id{ .master, .bypass }) |id| patch.values[@backingInt(id)] = self.get(@backingInt(id));
        self.restore(&patch);
    }
    pub fn get(self: *Instance, id: usize) i32 {
        return self.values[id].load(.monotonic);
    }
    pub fn put(self: *Instance, id: usize, v: f64) void {
        if (id < self.values.len and std.math.isFinite(v)) self.values[id].store(controls.limit(id, v), .monotonic);
    }
    fn snapshot(self: *Instance) controls.Values {
        var a: controls.Values = undefined;
        for (&a, 0..) |*v, i| v.* = self.get(i);
        return a;
    }
    fn request(self: *Instance) void {
        if (self.host.get_extension(self.host, "clap.params")) |ext| {
            const params_host: *const c.HostParams = @ptrCast(@alignCast(ext));
            params_host.request_flush(self.host);
        } else self.host.request_process(self.host);
    }
    pub fn set(self: *Instance, id: usize, v: i32, drag: bool) void {
        if (v == self.get(id)) return;
        if (self.changes.add(.{ .id = @intCast(id), .value = v }, drag)) {
            self.values[id].store(v, .monotonic);
            self.request();
        }
    }
    pub fn finish(self: *Instance) void {
        if (self.changes.finish()) self.request();
    }
    pub fn publish(self: *Instance) void {
        self.exchange.publish(&self.edit);
        if (self.host.get_extension(self.host, "clap.state")) |ext| {
            const h: *const c.HostState = @ptrCast(@alignCast(ext));
            h.mark_dirty(self.host);
        }
    }
    pub fn capture(self: *Instance) proj.Patch {
        return .{ .values = self.snapshot(), .pattern = self.edit.pattern, .extra = self.edit.extra };
    }
    pub fn restore(self: *Instance, patch: *const proj.Patch) void {
        self.changes.invalidate();
        self.edit.pattern = patch.pattern;
        self.edit.extra = patch.extra;
        for (patch.values, 0..) |v, i| self.values[i].store(v, .monotonic);
        self.exchange.publish(&self.edit);
        self.recall.store(true, .release);
        if (self.host.get_extension(self.host, "clap.params")) |ext| {
            const h: *const c.HostParams = @ptrCast(@alignCast(ext));
            h.rescan(self.host, 1);
        }
    }
    fn follow(self: *Instance, t: *const c.Transport) void {
        const playing = t.flags & c.Transport.playing != 0;
        var solo = self.solo.load(.acquire);
        if (solo and (playing or self.get(@backingInt(controls.Id.cloud)) + self.get(@backingInt(controls.Id.beats)) == 0)) {
            self.solo.store(false, .monotonic);
            solo = false;
        }
        const tempo: f32 = if (t.flags & c.Transport.has_tempo != 0) @floatCast(t.tempo) else 0;
        // A stopped host reports a fixed position, which would hold the clock still.
        const beats = if (!solo and t.flags & c.Transport.has_beats != 0) @as(f64, @floatFromInt(t.beats)) / c.Transport.factor else null;
        self.engine.transport(solo or playing, tempo, beats);
    }
    fn apply(self: *Instance, h: *const c.Header) void {
        if (h.space != 0) return;
        const e = &self.engine;
        switch (h.kind) {
            0, 1, 2 => if (h.size >= @sizeOf(c.Note)) {
                const n: *const c.Note = @ptrCast(@alignCast(h));
                if (h.kind != 0) e.release(n.channel, n.key, n.id, h.kind == 2) else if (n.key >= 0 and n.key < 128) e.note(n.channel, @intCast(n.key), @floatCast(n.velocity), n.id);
            },
            5 => if (h.size >= @sizeOf(c.ParamValue)) {
                const v: *const c.ParamValue = @ptrCast(@alignCast(h));
                if (v.id >= self.values.len) return;
                self.put(v.id, v.value);
                e.p[v.id] = self.get(v.id);
                e.clock();
                e.ticks = 0;
            },
            9 => if (h.size >= @sizeOf(c.Transport)) self.follow(@ptrCast(@alignCast(h))),
            10 => if (h.size >= @sizeOf(c.Midi)) {
                const m: *const c.Midi = @ptrCast(@alignCast(h));
                const d = m.data;
                switch (d[0] & 0xf0) {
                    0x80, 0x90 => e.note(d[0] & 15, d[1], if (d[0] & 0xf0 == 0x90) @as(f32, @floatFromInt(d[2])) / 127 else 0, -1),
                    0xb0 => if (d[1] == 123 or d[1] == 120) {
                        e.release(d[0] & 15, -1, -1, d[1] == 120);
                    },
                    else => {},
                }
            },
            else => {},
        }
    }
    pub fn run(self: *Instance, frames: u32, transport: ?*const c.Transport, input: *const c.Input, output: Output) void {
        const e = &self.engine;
        if (self.recall.swap(false, .acq_rel)) {
            e.n = 0;
            e.seq = false;
            e.lastKeys = 0xffffffff;
            e.scan = 0;
            e.fx.engage(0);
        }
        e.begin(self.exchange.take(), self.snapshot());
        if (transport) |t| self.follow(t) else e.transport(true, 0, null);
        if (frames > 0) {
            const pressed = self.pads.swap(0, .acq_rel);
            for (0..16) |i| if (pressed & (@as(u32, 1) << @intCast(i)) != 0) e.pad(i, @as(f32, @floatFromInt(self.velocity[i].load(.monotonic))) * 0.01, 0, &e.rng);
            for (&e.skip, &self.skip) |*to, *from| {
                const step = from.swap(0, .acq_rel);
                if (step != 0) to.* = step;
            }
            if (pressed & 65536 != 0) e.burst(null);
            const key = self.key.swap(0, .acq_rel);
            if (key != 0) e.burst(key);
            const step = self.preview_step.swap(16, .acq_rel);
            if (step < 16) {
                e.lock = e.bank.extra.locks[step];
                e.burst(null);
                e.lock = .{};
            }
            const range = self.preview.swap(0, .acq_rel);
            if (range != 0) e.audition(@intCast(range >> 32), @truncate(range));
            e.hold(self.hold.load(.monotonic));
        }
        var cursor: usize = 0;
        for (0..input.size(input)) |j| {
            const event = input.get(input, @intCast(j)) orelse break;
            while (cursor < @min(event.time, frames)) : (cursor += 1) output.write(cursor, e.tick());
            self.apply(event);
        }
        while (cursor < frames) : (cursor += 1) output.write(cursor, e.tick());
        e.report(&self.status);
    }
};
pub fn instance(p: *const c.Plugin) *Instance {
    return @ptrCast(@alignCast(p.data));
}

fn matches(raw: c.String, expected: []const u8) bool {
    return std.mem.eql(u8, std.mem.span(raw), expected);
}
pub const clap_entry = c.Entry{ .init = entryInit, .deinit = entryDeinit, .get_factory = factoryFor };
const factory = c.Factory{ .count = count, .descriptor = describe, .create = create };
pub const descriptor = c.Descriptor{
    .id = "com.deastrobooking.grain",
    .name = "Grain",
    .vendor = "ECOSYSTEM",
    .version = "0.3.0",
    .description = "Granular cloud synth and beats",
    .features = &.{ "instrument", "synthesizer", "sampler", "stereo", null },
};

fn entryInit(_: c.String) callconv(.c) bool {
    return true;
}
fn entryDeinit() callconv(.c) void {}
fn factoryFor(id: c.String) callconv(.c) ?*const anyopaque {
    return if (matches(id, "clap.plugin-factory")) &factory else null;
}
fn count(_: *const c.Factory) callconv(.c) u32 {
    return 1;
}
fn describe(_: *const c.Factory, index: u32) callconv(.c) ?*const c.Descriptor {
    return if (index == 0) &descriptor else null;
}
fn create(_: *const c.Factory, host: *const c.Host, id: c.String) callconv(.c) ?*const c.Plugin {
    if (host.version.major < 1 or !matches(id, std.mem.span(descriptor.id))) return null;
    return createEngine(host);
}

pub fn createEngine(host: *const c.Host) ?*const c.Plugin {
    const self = std.heap.page_allocator.create(Instance) catch return null;
    self.* = .{ .host = host, .plugin = .{
        .desc = &descriptor,
        .data = self,
        .init = ready,
        .destroy = destroy,
        .activate = activate,
        .deactivate = reset,
        .start_processing = ready,
        .stop_processing = reset,
        .reset = reset,
        .process = process,
        .get_extension = extension,
        .on_main_thread = idle,
    } };
    return &self.plugin;
}

fn ready(_: *const c.Plugin) callconv(.c) bool {
    return true;
}
const ports = c.NotePorts{ .count = portCount, .get = portInfo };
const params = c.Params{
    .count = controls.count,
    .get_info = controls.info,
    .get_value = getValue,
    .value_to_text = controls.format,
    .text_to_value = controls.parse,
    .flush = flush,
};
const state = c.State{ .save = save, .load = load };

fn extension(_: *const c.Plugin, id: c.String) callconv(.c) ?*const anyopaque {
    if (mac and matches(id, "clap.gui")) return &cocoa.gui;
    if (matches(id, "clap.note-ports")) return &ports;
    if (matches(id, "clap.audio-ports")) return &audio;
    if (matches(id, "clap.params")) return &params;
    if (matches(id, "clap.state")) return &state;
    return null;
}
fn idle(_: *const c.Plugin) callconv(.c) void {}
fn destroy(p: *const c.Plugin) callconv(.c) void {
    if (mac) cocoa.gui.destroy(p);
    const self = instance(p);
    self.engine.fx.deinit();
    self.history.clear();
    self.bank.clear();
    self.edit.clear();
    for (&self.exchange.slots) |*slot| slot.clear();
    proj.alloc.destroy(self);
}
fn activate(p: *const c.Plugin, rate: f64, min: u32, max: u32) callconv(.c) bool {
    if (!std.math.isFinite(rate) or rate < 1000 or rate > 768000 or min == 0 or max < min) return false;
    instance(p).engine.init(@floatCast(rate)) catch return false;
    return true;
}
fn reset(p: *const c.Plugin) callconv(.c) void {
    const e = &instance(p).engine;
    if (e.fx.memory.len > 0) e.init(e.rate) catch unreachable;
}
fn process(p: *const c.Plugin, b: *const c.Process) callconv(.c) i32 {
    const self = instance(p);
    self.changes.send(b.out_events);
    if (b.audio_outputs_count != 1) return 0;
    const buf: *c.AudioBuffer = @ptrCast(@alignCast(b.audio_outputs orelse return 0));
    if (buf.channels != 2) return 0;
    var dest = Output{};
    if (buf.data32) |a| dest = .{ .left = @ptrCast(a[0]), .right = @ptrCast(a[1]) } else if (buf.data64) |a| dest = .{ .left = @ptrCast(a[0]), .right = @ptrCast(a[1]), .double = true } else return 0;
    buf.constant = 0;
    self.run(b.frames_count, b.transport, b.in_events, dest);
    return 1;
}
const audio = c.AudioPorts{ .count = audioCount, .get = audioInfo };
fn audioCount(_: *const c.Plugin, input: bool) callconv(.c) u32 {
    return @intFromBool(!input);
}
fn audioInfo(_: *const c.Plugin, i: u32, input: bool, out: *c.AudioInfo) callconv(.c) bool {
    if (input or i != 0) return false;
    out.* = .{};
    @memcpy(out.name[0..6], "Stereo");
    return true;
}
fn portCount(_: *const c.Plugin, input: bool) callconv(.c) u32 {
    return @intFromBool(input);
}
fn portInfo(_: *const c.Plugin, i: u32, input: bool, out: *c.PortInfo) callconv(.c) bool {
    if (!input or i != 0) return false;
    out.* = .{ .id = 0, .supported = 3, .preferred = 1 };
    @memcpy(out.name[0..7], "MIDI In");
    return true;
}
fn getValue(p: *const c.Plugin, id: u32, out: *f64) callconv(.c) bool {
    if (id >= controls.specs.len) return false;
    out.* = @floatFromInt(instance(p).get(id));
    return true;
}
fn flush(p: *const c.Plugin, input: *const c.Input, out: *const c.Output) callconv(.c) void {
    const self = instance(p);
    self.changes.send(out);
    for (0..input.size(input)) |i| {
        const h = input.get(input, @intCast(i)) orelse continue;
        if (h.kind == 5 and h.space == 0 and h.size >= @sizeOf(c.ParamValue)) {
            const v: *const c.ParamValue = @ptrCast(@alignCast(h));
            self.put(v.id, v.value);
        }
    }
}
pub fn save(p: *const c.Plugin, out: *const c.OutStream) callconv(.c) bool {
    return @import("state.zig").save(instance(p), out);
}
pub fn load(p: *const c.Plugin, in: *const c.InStream) callconv(.c) bool {
    return @import("state.zig").load(instance(p), in);
}
