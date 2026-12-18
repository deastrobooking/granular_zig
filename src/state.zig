const std = @import("std");
const c = @import("clap.zig");
const proj = @import("project.zig");
fn write(out: *const c.OutStream, bytes: []const u8) bool {
    var rest = bytes;
    while (rest.len > 0) {
        const n = out.write(out, rest.ptr, rest.len);
        if (n <= 0 or n > rest.len) return false;
        rest = rest[@intCast(n)..];
    }
    return true;
}
fn read(in: *const c.InStream, bytes: []u8) bool {
    var rest = bytes;
    while (rest.len > 0) {
        const n = in.read(in, rest.ptr, rest.len);
        if (n <= 0 or n > rest.len) return false;
        rest = rest[@intCast(n)..];
    }
    return true;
}

// Every sample has a single 1-based index, even when shared by several slots.
// Keep pointer fields and undo history out of the stream.
const Document = extern struct {
    current: proj.Patch,
    slots: [8]proj.Patch,
    used: u32,
    full: u32,
    names: [8][24]u8,
    ids: [9][17]u8 = @splat(@splat(0)),
    count: u8 = 0,
    reserved: [2]u8 = @splat(0),
};
const magic = "GRAIN002";
pub fn save(p: anytype, out: *const c.OutStream) bool {
    var doc = Document{ .current = p.capture(), .slots = p.bank.slots, .used = p.bank.used, .full = p.bank.full, .names = p.bank.names };
    var pool: [9 * 17]*proj.Sample = undefined;
    for (&doc.ids, 0..) |*row, i| {
        const samples = if (i == 0) p.edit.samples else p.bank.audio[i - 1];
        for (row, samples) |*id, opt| if (opt) |sample| {
            const index = std.mem.findScalar(*proj.Sample, pool[0..doc.count], sample) orelse blk: {
                pool[doc.count] = sample;
                doc.count += 1;
                break :blk doc.count - 1;
            };
            id.* = @intCast(index + 1);
        };
    }
    if (!write(out, magic) or !write(out, std.mem.asBytes(&doc))) return false;
    for (pool[0..doc.count]) |b| {
        const n: u32 = @intCast(b.pcm.len);
        if (!write(out, std.mem.asBytes(&n)) or !write(out, &b.name) or !write(out, std.mem.sliceAsBytes(b.pcm))) return false;
    }
    return true;
}
pub fn load(p: anytype, in: *const c.InStream) bool {
    var header: [8]u8 = undefined;
    var doc: Document = undefined;
    if (!read(in, &header) or !std.mem.eql(u8, &header, magic) or !read(in, std.mem.asBytes(&doc))) return false;
    if (doc.used > 255 or doc.full & ~doc.used != 0 or doc.count > 153 or !doc.current.valid()) return false;
    for (&doc.slots) |*slot| if (!slot.valid()) return false;
    var pool: [153]?*proj.Sample = @splat(null);
    defer for (pool) |opt| {
        if (opt) |sample| sample.release();
    };
    var seen: [153]bool = @splat(false);
    for (doc.ids, 0..) |row, i| for (row) |id| {
        if (id == 0) continue;
        if (id > doc.count or (i > 0 and doc.full & (@as(u32, 1) << @intCast(i - 1)) == 0)) return false;
        seen[id - 1] = true;
    };
    for (pool[0..doc.count], 0..) |*item, j| {
        var n: u32 = undefined;
        if (!seen[j] or !read(in, std.mem.asBytes(&n)) or n < 2 or n > 60 * 44100) return false;
        const b = proj.Sample.create(n) catch return false;
        item.* = b;
        if (!read(in, &b.name) or !read(in, std.mem.sliceAsBytes(b.pcm))) return false;
    }
    var rows: [9]proj.Samples = undefined;
    for (&rows, doc.ids, 0..) |*row, ids, i| {
        for (row, ids) |*item, id| item.* = if (id == 0) null else pool[id - 1];
        const patch = if (i == 0) &doc.current else &doc.slots[i - 1];
        if (i != 0 and doc.full & (@as(u32, 1) << @intCast(i - 1)) == 0) continue;
        const snap = proj.Snapshot{ .samples = row.*, .pattern = patch.pattern, .extra = patch.extra };
        for (patch.pattern.pads, 0..) |pad, j| if (pad.sound >= 16 and snap.padFrames(j).len == 0) return false;
    }
    p.history.clear();
    p.bank.clear();
    p.edit.clear();
    p.edit.samples = proj.retain(rows[0]);
    p.bank = .{ .slots = doc.slots, .used = doc.used, .full = doc.full, .names = doc.names };
    for (&p.bank.audio, rows[1..]) |*a, row| a.* = proj.retain(row);
    p.restore(&doc.current);
    return true;
}
