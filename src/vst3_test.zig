//! Minimal VST3 host. Exercise the public ABI through the actual vtable
//! slots, without requiring a DAW or Steinberg headers to run these tests.
const std = @import("std");
const v = @import("vst3_abi.zig");
const vst = @import("vst3.zig");
const equal = std.testing.expectEqual;
const expect = std.testing.expect;
const Obj = v.Object;
const Host = struct {
    component: *Obj,
    processor: *Obj,
    controller: *Obj,
    fn init() !Host {
        const factory = vst.GetPluginFactory();
        var vendor: v.FactoryInfo = undefined;
        try equal(v.ok, factory.call(3, fn (*Obj, *v.FactoryInfo) callconv(.c) i32)(factory, &vendor));
        try std.testing.expectEqualStrings("ECOSYSTEM", std.mem.sliceTo(&vendor.vendor, 0));
        var info: v.ClassInfo2 = undefined;
        try equal(0, factory.call(7, fn (*Obj, i32, *v.ClassInfo2) callconv(.c) i32)(factory, 0, &info));
        try std.testing.expectEqualStrings("Grain", std.mem.sliceTo(&info.basic.name, 0));
        try std.testing.expectEqualStrings("ECOSYSTEM", std.mem.sliceTo(&info.vendor, 0));
        var ptr: ?*Obj = null;
        try equal(0, factory.call(6, fn (*Obj, *const v.Id, *const v.Id, *?*Obj) callconv(.c) i32)(factory, &info.basic.cid, &comptime v.id(v.component), &ptr));
        const component = ptr.?;
        try equal(0, component.call(3, fn (*Obj, ?*Obj) callconv(.c) i32)(component, null));
        const proc = component.query(v.processor).?;
        const setup = v.Setup{ .mode = 0, .precision = 1, .max_frames = 192000, .rate = 48000 };
        try equal(0, proc.call(7, fn (*Obj, *const v.Setup) callconv(.c) i32)(proc, &setup));
        try equal(0, component.call(11, fn (*Obj, u8) callconv(.c) i32)(component, 1));
        try equal(0, proc.call(8, fn (*Obj, u8) callconv(.c) i32)(proc, 1));
        return .{ .component = component, .processor = proc, .controller = component.query(v.controller).? };
    }
    fn close(self: Host) void {
        _ = self.processor.call(8, fn (*Obj, u8) callconv(.c) i32)(self.processor, 0);
        _ = self.component.call(11, fn (*Obj, u8) callconv(.c) i32)(self.component, 0);
        self.controller.release();
        self.processor.release();
        _ = self.component.call(4, fn (*Obj) callconv(.c) i32)(self.component);
        std.debug.assert(self.component.call(2, fn (*Obj) callconv(.c) u32)(self.component) == 0);
    }
    fn run(self: Host, data: *v.Process) !void {
        try equal(0, self.processor.call(9, fn (*Obj, *v.Process) callconv(.c) i32)(self.processor, data));
    }
    fn param(self: Host, id: u32) f64 {
        return self.controller.call(14, fn (*Obj, u32) callconv(.c) f64)(self.controller, id);
    }
};
fn unused() callconv(.c) void {
    unreachable;
}
const Changes = struct {
    const vt = v.table(.{ unused, unused, unused, count, get });
    obj: Obj = .{ .vt = &vt },
    queues: [2]Queue,
    fn count(_: *Obj) callconv(.c) i32 {
        return 2;
    }
    fn get(obj: *Obj, index: i32) callconv(.c) ?*Obj {
        const self: *Changes = @fieldParentPtr("obj", obj);
        return &self.queues[@intCast(index)].obj;
    }
};
const Queue = struct {
    const vt = v.table(.{ unused, unused, unused, getId, count, point });
    obj: Obj = .{ .vt = &vt },
    id: u32,
    offset: i32,
    value: f64,
    fn getId(obj: *Obj) callconv(.c) u32 {
        const self: *Queue = @fieldParentPtr("obj", obj);
        return self.id;
    }
    fn count(_: *Obj) callconv(.c) i32 {
        return 1;
    }
    fn point(obj: *Obj, _: i32, offset: *i32, value: *f64) callconv(.c) i32 {
        const self: *Queue = @fieldParentPtr("obj", obj);
        offset.* = self.offset;
        value.* = self.value;
        return v.ok;
    }
};
test "VST3 plays into 64-bit buffers and applies sample-offset bypass" {
    const Keys = struct {
        const vt = v.table(.{ unused, unused, unused, count, get });
        obj: Obj = .{ .vt = &vt },
        fn count(_: *Obj) callconv(.c) i32 {
            return 2;
        }
        fn get(_: *Obj, i: i32, out: *v.Event) callconv(.c) i32 {
            // A pressure event is skipped, then D is played during step 2.
            out.* = .{ .offset = if (i == 0) 0 else 6100, .ppq = 0, .kind = if (i == 0) 3 else 0, .data = .{ .on = .{ .channel = 0, .pitch = 62, .velocity = 1, .id = -1 } } };
            return v.ok;
        }
    };
    const h = try Host.init();
    defer h.close();
    const Id = @import("controls.zig").Id;
    var changes = Changes{ .queues = .{ .{ .id = @backingInt(Id.bypass), .offset = 9000, .value = 1 }, .{ .id = @backingInt(Id.master), .offset = 2000, .value = 0.75 } } };
    var input = Keys{};
    var left: [12000]f64 = @splat(1);
    var right: [12000]f64 = @splat(1);
    var buffers = [_]?[*]u8{ @ptrCast(&left), @ptrCast(&right) };
    var bus = v.Audio{ .channels = 2, .buffers = &buffers, .silence = 3 };
    var data = v.Process{ .frames = left.len, .precision = 1, .output_count = 1, .outputs = @ptrCast(&bus), .input_events = &input.obj, .changes = &changes.obj };
    try h.run(&data);
    try equal(0, bus.silence);
    var peak: f64 = 0;
    for (left, right, 0..) |l, r, i| {
        if (i < 6100 or i >= 9000) {
            try equal(0, l);
            try equal(0, r);
        }
        peak = @max(peak, @abs(l), @abs(r));
    }
    try expect(peak > 0.01 and peak <= 1);
    try equal(0.75, h.param(@backingInt(Id.master)));
    try equal(1, h.param(@backingInt(Id.bypass)));
}

test "VST3 overlapped notes survive release of newer ID and channel panic" {
    const Keys = struct {
        const vt = v.table(.{ unused, unused, unused, count, get });
        obj: Obj = .{ .vt = &vt },
        fn count(_: *Obj) callconv(.c) i32 {
            return 3;
        }
        fn get(_: *Obj, i: i32, out: *v.Event) callconv(.c) i32 {
            if (i == 2) out.* = .{ .offset = 100, .ppq = 0, .kind = 1, .data = .{ .off = .{ .pitch = 60, .channel = 1, .id = 102, .velocity = 0 } } } else out.* = .{ .offset = i * 8, .ppq = 0, .kind = 0, .data = .{ .on = .{ .pitch = 60, .channel = @intCast(i), .id = 101 + i, .velocity = 1 } } };
            return v.ok;
        }
    };
    const h = try Host.init();
    defer h.close();
    const map = h.controller.query(v.midi_mapping).?;
    defer map.release();
    const assign = map.call(3, fn (*Obj, i32, i16, i16, *u32) callconv(.c) i32);
    var ch1: u32 = undefined;
    var ch0: u32 = undefined;
    try equal(v.ok, assign(map, 0, 1, 120, &ch1));
    try equal(v.ok, assign(map, 0, 0, 123, &ch0));
    try expect(ch1 != ch0);
    var changes = Changes{ .queues = .{ .{ .id = ch1, .offset = 512, .value = 0 }, .{ .id = ch0, .offset = 24000, .value = 0 } } };
    var notes = Keys{};
    var left: [48000]f64 = undefined;
    var right: [48000]f64 = undefined;
    var buffers = [_]?[*]u8{ @ptrCast(&left), @ptrCast(&right) };
    var bus = v.Audio{ .channels = 2, .buffers = &buffers, .silence = 0 };
    var data = v.Process{ .frames = left.len, .precision = 1, .output_count = 1, .outputs = @ptrCast(&bus), .input_events = &notes.obj, .changes = &changes.obj };
    const Id = @import("controls.zig").Id;
    for ([_]Id{ .delay, .reverb }) |id| try equal(v.ok, h.controller.call(15, fn (*Obj, u32, f64) callconv(.c) i32)(h.controller, @backingInt(id), 0));
    try h.run(&data);
    var peak: f64 = 0;
    for (left[16000..24000]) |x| peak = @max(peak, @abs(x));
    try expect(peak > 0.01);
    for (left[35000..]) |x| try expect(@abs(x) < 0.00001);
}
