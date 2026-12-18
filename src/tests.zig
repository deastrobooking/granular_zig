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
    for (0..6) |i| {
        ui.tab = i;
        ui.draw(inst);
    }
    ui.tab = 1;
    ui.press(inst, 890, 470, false);
    try std.testing.expectEqual(256, inst.edit.samples[0].?.pcm.len);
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
