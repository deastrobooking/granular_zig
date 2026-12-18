const std = @import("std");
const Engine = @import("engine.zig");
const project = @import("project.zig");
const ctrl = @import("controls.zig");
test "MIDI produces finite stereo samples and releases" {
    const e = try std.testing.allocator.create(Engine);
    defer std.testing.allocator.destroy(e);
    e.* = .{};
    try e.init(48000);
    defer e.fx.deinit();
    const bank = project.Snapshot{};
    e.begin(&bank, ctrl.defaults);
    e.transport(false, 0, null);
    e.note(0, 60, 1, 1);
    for (0..24000) |_| {
        const x = e.tick();
        try std.testing.expect(@reduce(.Max, @abs(x)) <= 1);
    }
    try std.testing.expect(e.peak > 0.02);
    e.note(0, 60, 0, 1);
    for (0..2000) |_| _ = e.tick();
    try std.testing.expectEqual(0, e.n);
}

const c = @import("clap.zig");
const plugin = @import("plugin.zig");
const Editor = @import("editor.zig");
fn none(_: *const c.Host, _: c.String) callconv(.c) ?*const anyopaque {
    return null;
}
fn ignore(_: *const c.Host) callconv(.c) void {}
const host = c.Host{ .name = "Test", .vendor = "", .url = "", .host_version = "1", .get_extension = none, .request_process = ignore, .request_restart = ignore, .request_callback = ignore };
const Stream = struct {
    buf: [200000]u8 = undefined,
    n: usize = 0,
    pos: usize = 0,
    fn write(out: *const c.OutStream, src: [*]const u8, len: u64) callconv(.c) i64 {
        const s: *Stream = @ptrCast(@alignCast(out.ctx.?));
        const n = @min(29, len);
        @memcpy(s.buf[s.n..][0..n], src[0..n]);
        s.n += n;
        return @intCast(n);
    }
    fn read(in: *const c.InStream, dest: [*]u8, len: u64) callconv(.c) i64 {
        const s: *Stream = @ptrCast(@alignCast(in.ctx.?));
        const n = @min(37, len, s.n - s.pos);
        @memcpy(dest[0..n], s.buf[s.pos..][0..n]);
        s.pos += n;
        return @intCast(n);
    }
};
test "Native editor, chopped samples, slot recall and truncated state" {
    const plug = plugin.createEngine(&host).?;
    defer plug.destroy(plug);
    const inst = plugin.instance(plug);
    const ui = try std.testing.allocator.create(Editor);
    defer std.testing.allocator.destroy(ui);
    ui.* = .{};
    const sample = try project.Sample.create(4096);
    @memset(sample.pcm, .{ 1234, -1234 });
    ui.loaded(inst, 16, sample);
    for (0..9) |i| {
        ui.tab = i;
        ui.draw(inst);
    }
    ui.tab = 1;
    ui.press(inst, 890, 470, false);
    try std.testing.expectEqual(256, inst.edit.padFrames(0).len);
    ui.press(inst, 400, 390, false);
    try std.testing.expectEqual(0, inst.edit.pattern.pads[0].steps[0]);
    ui.press(inst, 40, 713, false);
    ui.press(inst, 114, 713, false);
    try std.testing.expectEqual(1, inst.bank.used);
    const chopped = inst.edit.samples[0].?.pcm[128][1];
    try std.testing.expectEqual(-1234, chopped);
    var stream = Stream{};
    try std.testing.expect(plugin.save(plug, &.{ .ctx = &stream, .write = Stream.write }));
    const count = stream.n;
    inst.put(@backingInt(ctrl.Id.source), 2);
    stream.n -= 1;
    try std.testing.expect(!plugin.load(plug, &.{ .ctx = &stream, .read = Stream.read }));
    try std.testing.expectEqual(2, inst.get(@backingInt(ctrl.Id.source)));
    stream.pos = 0;
    stream.n = count;
    try std.testing.expect(plugin.load(plug, &.{ .ctx = &stream, .read = Stream.read }));
    try std.testing.expectEqual(6, inst.get(@backingInt(ctrl.Id.source)));
    try std.testing.expectEqual(chopped, inst.exchange.take().samples[0].?.pcm[128][1]);
}

test "Swing, selected chords, seek, dense grid and host stop" {
    const e = try std.testing.allocator.create(Engine);
    defer std.testing.allocator.destroy(e);
    e.* = .{};
    try e.init(44100);
    defer e.fx.deinit();
    var bank = project.Snapshot{};
    bank.pattern.bars = 0b10000100;
    bank.pattern.routes = @splat(31);
    var params = ctrl.defaults;
    for ([_]ctrl.Id{ .cloud, .beats, .lock, .loop, .ratchet, .density, .vca, .grid, .stretch, .fit, .swing }) |id| params[@backingInt(id)] = ctrl.specs[@backingInt(id)].max;
    e.begin(&bank, params);
    e.transport(true, 120, 0);
    for (0..5600) |_| _ = e.tick();
    try std.testing.expectEqual(1, e.step);
    try std.testing.expectEqual(2, e.bar);
    e.transport(true, 140, 4);
    for (0..30000) |_| {
        const x = e.tick();
        try std.testing.expect(@reduce(.Max, @abs(x)) <= 1);
    }
    try std.testing.expectEqual(7, e.bar);
    try std.testing.expect(e.peak > 0);
    e.transport(false, 140, 4);
    try std.testing.expect(!e.seq and !e.run);
}

test "clock runs without Beats, seeks and keeps time through pad mute" {
    const plug = plugin.createEngine(&host).?;
    defer plug.destroy(plug);
    const e = &plugin.instance(plug).engine;
    try e.init(48000);
    var params = ctrl.defaults;
    for ([_]ctrl.Id{ .lock, .sync1, .stretch, .fit, .cloud }) |id| params[@backingInt(id)] = 1;
    params[@backingInt(ctrl.Id.span)] = 0;
    params[@backingInt(ctrl.Id.division)] = 6;
    const snap = project.Snapshot{};
    e.begin(&snap, params);
    e.transport(true, 120, 0);
    for (0..96000) |_| _ = e.tick();
    try std.testing.expectApproxEqAbs(@as(f64, 16), e.phase, 0.00001);
    try std.testing.expect(e.peak > 0 and e.bar == 0 and e.env.age > 0);
    for (e.voices[0..e.n]) |v| try std.testing.expect(!v.sequenced);
    try std.testing.expectEqual(18000, e.fx.delay);
    e.transport(true, 120, 16.125);
    _ = e.tick();
    try std.testing.expectEqual(4, e.bar);
    try std.testing.expectApproxEqAbs(@as(f32, 0.5), e.lfo[0].phase, 0.001);
    try std.testing.expectApproxEqAbs(@as(f64, 0.03125), e.scan, 0.001);
    try std.testing.expectApproxEqAbs(@as(f32, 0.6), e.cv, 0.001);
    params[@backingInt(ctrl.Id.beats)] = 1;
    params[@backingInt(ctrl.Id.pad_mute)] = 1;
    e.begin(&snap, params);
    e.transport(true, 120, null);
    try std.testing.expect(e.phase > 64);
    for (0..96000) |_| _ = e.tick();
    for (e.voices[0..e.n]) |v| try std.testing.expect(!v.sequenced);
}

test "beat level silences every pad including FX sends and cloud bursts" {
    const plug = plugin.createEngine(&host).?;
    defer plug.destroy(plug);
    const e = &plugin.instance(plug).engine;
    try e.init(48000);
    var params = ctrl.defaults;
    params[@backingInt(ctrl.Id.beats)] = 1;
    params[@backingInt(ctrl.Id.drums)] = 0;
    var snap = project.Snapshot{};
    snap.pattern.pads[0].send = 100;
    e.begin(&snap, params);
    e.transport(true, 120, 0);
    for (0..96000) |_| _ = e.tick();
    try std.testing.expectEqual(0, e.peak);
    e.note(1, 60, 1, 42);
    for (0..6000) |_| _ = e.tick();
    try std.testing.expect(e.peak > 0.01);
}

test "CLAP same pitch, channel, note id, wildcard choke and MIDI channel panic" {
    const plug = plugin.createEngine(&host).?;
    defer plug.destroy(plug);
    const p = plugin.instance(plug);
    try p.engine.init(48000);
    const Events = struct {
        fn size(_: *const c.Input) callconv(.c) u32 {
            return 1;
        }
        fn get(in: *const c.Input, _: u32) callconv(.c) ?*const c.Header {
            return @ptrCast(@alignCast(in.ctx.?));
        }
        fn play(inst: *plugin.Instance, event: anytype) void {
            inst.run(512, null, &.{ .ctx = event, .get = get, .size = size }, .{});
        }
    };
    var n = c.Note{ .key = 60, .id = 101 };
    Events.play(p, &n);
    n.channel = 1;
    n.id = 102;
    Events.play(p, &n);
    n.id = 103;
    Events.play(p, &n);
    try std.testing.expectEqual(3, p.engine.held);
    n.header.kind = 1;
    Events.play(p, &n);
    try std.testing.expectEqual(2, p.engine.held);
    n.header.kind = 2;
    n.key = -1;
    n.id = -1;
    Events.play(p, &n);
    try std.testing.expectEqual(1, p.engine.held);
    try std.testing.expectEqual(101, p.engine.notes[0].id);
    var m = c.Midi{ .data = .{ 0x92, 60, 127 } };
    Events.play(p, &m);
    m.data = .{ 0xb2, 123, 0 };
    Events.play(p, &m);
    try std.testing.expectEqual(1, p.engine.held);
    m.data = .{ 0xb0, 120, 0 };
    Events.play(p, &m);
    for (0..1500) |_| _ = p.engine.tick();
    try std.testing.expectEqual(0, p.engine.held);
    try std.testing.expectEqual(0, p.engine.n);
}

test "full and shared slots reopen with one copy per recording, editing is reversible" {
    const plug = plugin.createEngine(&host).?;
    defer plug.destroy(plug);
    const p = plugin.instance(plug);
    const ui = try std.testing.allocator.create(Editor);
    defer std.testing.allocator.destroy(ui);
    ui.* = .{ .tab = 6 };
    const first = try project.Sample.create(8192);
    for (first.pcm, 0..) |*pair, i| pair.* = .{ @intCast(i), 1 };
    @memcpy(first.name[0..3], "One");
    ui.loaded(p, 16, first);
    var st = Stream{};
    const out = c.OutStream{ .ctx = &st, .write = Stream.write };
    try std.testing.expect(plugin.save(plug, &out));
    const before = st.n;
    ui.press(p, 126, 550, true);
    ui.press(p, 81, 150, false);
    ui.move(p, 100, 150);
    ui.finish(p);
    ui.press(p, 881, 466, false);
    try std.testing.expectEqual(0, p.edit.pattern.pads[0].sound);
    try std.testing.expectEqual(682, p.edit.padFrames(1)[0][0]);
    try std.testing.expect(p.edit.samples[1] == first);
    ui.press(p, 550, 710, false);
    try std.testing.expectEqual(null, p.edit.samples[1]);
    ui.press(p, 660, 710, false);
    try std.testing.expect(p.edit.samples[1] == first);
    p.storeSlot(0, true);
    ui.tab = 8;
    ui.press(p, 111, 450, false);
    for ("Loop A") |ch| ui.typeName(p, ch);
    ui.typeName(p, 13);
    try std.testing.expectEqualStrings("Loop A", std.mem.sliceTo(&p.bank.names[0], 0));
    st.n = 0;
    try std.testing.expect(plugin.save(plug, &out));
    try std.testing.expectEqual(before, st.n);
    const second = try project.Sample.create(1024);
    @memset(second.pcm, .{ 456, 456 });
    ui.loaded(p, 16, second);
    p.storeSlot(1, true);
    p.storeSlot(2, false);
    st.n = 0;
    try std.testing.expect(plugin.save(plug, &out));
    const reopened = plugin.createEngine(&host).?;
    defer reopened.destroy(reopened);
    const q = plugin.instance(reopened);
    try std.testing.expect(plugin.load(reopened, &.{ .ctx = &st, .read = Stream.read }));
    q.recallSlot(0);
    try std.testing.expectEqual(8192, q.edit.texture(6).len);
    try std.testing.expect(q.edit.samples[16] == q.edit.samples[1]);
    try std.testing.expectEqualStrings("Loop A", std.mem.sliceTo(&q.bank.names[0], 0));
    try std.testing.expectEqual(682, q.edit.extra.cuts.points[1]);
    q.recallSlot(2);
    try std.testing.expectEqual(8192, q.edit.texture(6).len);
    q.recallSlot(1);
    try std.testing.expectEqual(456, q.edit.texture(6)[0][1]);
    try std.testing.expectEqual(682, q.edit.padFrames(1)[0][0]);
    ui.tab = 0;
    const count = p.history.cursor;
    ui.press(p, 104, 481, false);
    for (22..120) |x| ui.move(p, @intCast(x), 481);
    ui.finish(p);
    try std.testing.expectEqual(count + 1, p.history.cursor);
    p.history.travel(p, false);
    try std.testing.expectEqual(35, p.get(@backingInt(ctrl.Id.position)));
}

test "offline pitch rejects silence and tracks A4, transient cuts follow attacks" {
    const analysis = @import("analysis.zig");
    var pcm: [32768]project.Pcm = @splat(.{ 0, 0 });
    try std.testing.expectEqual(null, analysis.pitch(&pcm));
    for (pcm[2304..3072]) |*v| v.* = .{ 12000, 12000 };
    try std.testing.expectEqual(2304, analysis.markers(&pcm, true)[1]);
    for (&pcm, 0..) |*v, i| {
        const x: i16 = @intFromFloat(20000 * @sin(@as(f32, @floatFromInt(i)) * (440 * std.math.tau / 44100.0)));
        v.* = .{ x, x };
    }
    try std.testing.expectApproxEqAbs(@as(f32, 69), analysis.pitch(&pcm).?, 0.02);
}

test "step locks affect one hit and do not displace the live settings" {
    const plug = plugin.createEngine(&host).?;
    defer plug.destroy(plug);
    const e = &plugin.instance(plug).engine;
    try e.init(44100);
    var params = ctrl.defaults;
    params[@backingInt(ctrl.Id.beats)] = 1;
    params[@backingInt(ctrl.Id.reverse)] = 0;
    params[@backingInt(ctrl.Id.sample_root)] = 72;
    var snap = project.Snapshot{};
    for (&snap.pattern.pads) |*pad| pad.steps = @splat(0);
    snap.pattern.pads[15].steps[0] = 1;
    snap.extra.locks[0] = .{ .mask = 15, .position = 70, .pitch = 12, .reverse = 1, .size = 10 };
    e.begin(&snap, params);
    e.transport(true, 120, 0);
    _ = e.tick();
    try std.testing.expect(e.n > 0);
    for (e.voices[0..e.n]) |v| {
        try std.testing.expectEqual(-1, v.inc);
        try std.testing.expectApproxEqAbs(@as(f32, 0.7), v.pan_pos, 0.001);
    }
    e.pad(15, 1, 0, &e.rng);
    try std.testing.expect(e.voices[e.n - 1].inc > 0);
    try std.testing.expectEqual(0, e.lock.mask);
}

test "kit reset, swap, clear, mutate and import cancellation preserve history" {
    const plug = plugin.createEngine(&host).?;
    defer plug.destroy(plug);
    const p = plugin.instance(plug);
    const ui = try std.testing.allocator.create(Editor);
    defer std.testing.allocator.destroy(ui);
    ui.* = .{ .tab = 1 };
    const b = try project.Sample.create(512);
    @memset(b.pcm, .{ 123, 456 });
    ui.loaded(p, 0, b);
    const original = p.capture();
    ui.press(p, 780, 470, false);
    ui.press(p, 140, 501, false);
    try std.testing.expect(p.edit.samples[1] == b);
    p.history.travel(p, false);
    try std.testing.expect(p.edit.samples[0] == b);
    for ([_][2]i32{ .{ 681, 500 }, .{ 925, 444 }, .{ 461, 716 } }) |pt| {
        ui.press(p, pt[0], pt[1], false);
        try std.testing.expect(!std.meta.eql(original, p.capture()));
        p.history.travel(p, false);
        try std.testing.expect(p.edit.samples[0] == b);
        try std.testing.expectEqualDeep(original, p.capture());
    }
    ui.pending = try project.Sample.create(8);
    ui.destination = 0;
    ui.press(p, 910, 715, false);
    try std.testing.expect(p.edit.samples[0] == b and ui.pending == null);
    for (0..24) |_| ui.press(p, 401, 390, false);
    try std.testing.expectEqual(16, p.history.len);
    for (0..16) |_| p.history.travel(p, false);
    try std.testing.expectEqual(0, p.history.cursor);
    try std.testing.expect(p.edit.samples[0] == b);
}

test "a pad edit leaves unrelated voices sounding and drops unreferenced audio" {
    const plug = plugin.createEngine(&host).?;
    defer plug.destroy(plug);
    const e = &plugin.instance(plug).engine;
    try e.init(44100);
    var snap = project.Snapshot{};
    defer snap.clear();
    snap.replace(0, try project.Sample.create(256));
    @memset(snap.samples[0].?.pcm, .{ 100, 100 });
    snap.pattern.pads[0].sound = 16;
    e.begin(&snap, ctrl.defaults);
    e.pad(0, 1, 0, &e.rng);
    e.note(0, 60, 1, 1);
    try std.testing.expectEqual(2, e.n);
    snap.replace(0, null);
    e.begin(&snap, ctrl.defaults);
    try std.testing.expectEqual(1, e.n);
    try std.testing.expectEqual(1, e.voices[0].note_id.id);
}

test "a full minute costs one PCM payload after chopping and saving all eight slots" {
    const Size = struct {
        fn count(out: *const c.OutStream, _: [*]const u8, len: u64) callconv(.c) i64 {
            const n: *u64 = @ptrCast(@alignCast(out.ctx.?));
            n.* += len;
            return @intCast(len);
        }
    };
    const plug = plugin.createEngine(&host).?;
    defer plug.destroy(plug);
    const p = plugin.instance(plug);
    var bytes: u64 = 0;
    const stream = c.OutStream{ .ctx = &bytes, .write = Size.count };
    try std.testing.expect(plugin.save(plug, &stream));
    const metadata = bytes;
    const frames = 60 * 44100;
    const sample = try project.Sample.create(frames);
    @memset(sample.pcm, .{ 1, 2 });
    p.edit.replace(16, sample);
    p.put(@backingInt(ctrl.Id.source), 6);
    for (0..16) |i| p.edit.assign(i, 6, i * frames / 16, (i + 1) * frames / 16, true);
    for (0..8) |i| p.storeSlot(i, true);
    bytes = 0;
    try std.testing.expect(plugin.save(plug, &stream));
    try std.testing.expectEqual(metadata + 4 + 32 + frames * @sizeOf(project.Pcm), bytes);
}
