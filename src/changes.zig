//! One producer (editor), one consumer (CLAP process or flush). The consumer
//! takes a bounded batch, retaining any events the host could not accept.
const std = @import("std");
const c = @import("clap.zig");
const Edit = @import("editor.zig").Edit;
const Changes = @This();
const Message = struct { kind: u16, edit: Edit, epoch: u32 };
const begin = 7;
const param = 5;
const end = 8;
items: [256]Message = undefined,
read: std.atomic.Value(u8) = .init(0),
write: std.atomic.Value(u8) = .init(0),
dragging: ?Edit = null,
epoch: std.atomic.Value(u32) = .init(0),
// Consumer-owned. A gesture only becomes open once the host accepted it.
open: ?u32 = null,
seen: u32 = 0,

/// Main thread: never rewind the consumer cursor on project recall.
pub fn invalidate(q: *Changes) void {
    q.dragging = null;
    _ = q.epoch.fetchAdd(1, .release);
}

pub fn add(q: *Changes, e: Edit, drag: bool) bool {
    var w = q.write.load(.monotonic);
    // Keep room for an outstanding slider gesture to close on mouse-up.
    if (w -% q.read.load(.acquire) > 252) return false;
    const epoch = q.epoch.load(.monotonic);
    if (q.dragging == null) {
        q.items[w] = .{ .kind = begin, .edit = e, .epoch = epoch };
        w +%= 1;
    }
    q.items[w] = .{ .kind = param, .edit = e, .epoch = epoch };
    w +%= 1;
    if (drag) {
        q.dragging = e;
    } else {
        q.items[w] = .{ .kind = end, .edit = e, .epoch = epoch };
        w +%= 1;
    }
    q.write.store(w, .release);
    return true;
}

pub fn finish(q: *Changes) bool {
    const e = q.dragging orelse return false;
    const w = q.write.load(.monotonic);
    q.items[w] = .{ .kind = end, .edit = e, .epoch = q.epoch.load(.monotonic) };
    q.dragging = null;
    q.write.store(w +% 1, .release);
    return true;
}

pub fn send(q: *Changes, out: *const c.Output) void {
    var r = q.read.load(.monotonic);
    const stop = q.write.load(.acquire);
    const epoch = q.epoch.load(.acquire);
    if (q.seen != epoch) {
        if (q.open) |id| {
            const close = c.Gesture{ .header = .{ .kind = end, .size = @sizeOf(c.Gesture), .flags = 1 }, .id = id };
            if (!out.push(out, &close.header)) return;
            q.open = null;
        }
        q.seen = epoch;
    }
    if (r == stop) return;
    while (r != stop) : (r +%= 1) {
        if (q.epoch.load(.acquire) != epoch) break;
        const m = q.items[r];
        if (m.epoch != epoch) continue;
        if (m.kind == param) {
            var event = c.ParamValue{ .id = m.edit.id, .value = @floatFromInt(m.edit.value) };
            event.header.flags = 1;
            if (!out.push(out, &event.header)) break;
        } else {
            const gesture = c.Gesture{ .header = .{ .kind = m.kind, .size = @sizeOf(c.Gesture), .flags = 1 }, .id = m.edit.id };
            if (!out.push(out, &gesture.header)) break;
            q.open = if (m.kind == begin) m.edit.id else null;
        }
    }
    q.read.store(r, .release);
}

test "partial host acceptance preserves the gesture through queue wraparound" {
    const Capture = struct {
        accepted: usize = 0,
        limit: usize = 2,
        fn push(out: *const c.Output, event: *const c.Header) callconv(.c) bool {
            const self: *@This() = @ptrCast(@alignCast(out.ctx.?));
            if (self.accepted == self.limit) return false;
            const sequence = [_]u16{ begin, param, param, end };
            std.debug.assert(event.kind == sequence[self.accepted % 4]);
            self.accepted += 1;
            return true;
        }
    };
    var capture = Capture{};
    const out = c.Output{ .ctx = &capture, .push = Capture.push };
    var queue = Changes{};
    for (0..64) |_| {
        try std.testing.expect(queue.add(.{ .id = 7, .value = 50 }, true));
        try std.testing.expect(queue.add(.{ .id = 7, .value = 75 }, true));
        try std.testing.expect(queue.finish());
        queue.send(&out);
        try std.testing.expectEqual(capture.limit, capture.accepted);
        capture.limit += 2;
        queue.send(&out);
        try std.testing.expectEqual(capture.limit, capture.accepted);
        capture.limit += 2;
    }
}

test "recall closes only accepted starts and retries a rejected close before fresh values" {
    const Capture = struct {
        kinds: [5]u16 = undefined,
        ids: [5]u32 = undefined,
        n: usize = 0,
        limit: usize = 1,
        fn push(out: *const c.Output, h: *const c.Header) callconv(.c) bool {
            const self: *@This() = @ptrCast(@alignCast(out.ctx.?));
            if (self.n == self.limit) return false;
            self.kinds[self.n] = h.kind;
            self.ids[self.n] = if (h.kind == param) @as(*const c.ParamValue, @ptrCast(@alignCast(h))).id else @as(*const c.Gesture, @ptrCast(h)).id;
            self.n += 1;
            return true;
        }
    };
    var capture = Capture{};
    const out = c.Output{ .ctx = &capture, .push = Capture.push };
    var q = Changes{};
    try std.testing.expect(q.add(.{ .id = 1, .value = 3 }, false));
    q.invalidate();
    q.send(&out);
    try std.testing.expectEqual(0, capture.n);
    try std.testing.expect(q.add(.{ .id = 7, .value = 80 }, true));
    q.send(&out);
    q.invalidate();
    try std.testing.expect(!q.finish());
    try std.testing.expect(q.add(.{ .id = 2, .value = 11 }, false));
    q.send(&out);
    try std.testing.expectEqual(1, capture.n);
    capture.limit = 5;
    q.send(&out);
    try std.testing.expectEqual(5, capture.n);
    try std.testing.expectEqual([_]u16{ begin, end, begin, param, end }, capture.kinds);
    try std.testing.expectEqual([_]u32{ 7, 7, 2, 2, 2 }, capture.ids);
}
