//! Main-thread edit history. Each record owns references, never PCM copies.
//! Swapping the selected record with the live document makes redo allocation-free.
const std = @import("std");
const project = @import("project.zig");
const History = @This();
const Record = struct {
    patch: project.Patch,
    samples: project.Samples,
    bank: project.Bank,
    fn release(r: *Record) void {
        project.releaseAll(&r.samples);
        r.bank.clear();
    }
};
records: [16]Record = undefined,
cursor: usize = 0,
len: usize = 0,
pending: ?Record = null,

pub fn begin(h: *History, p: anytype) void {
    if (h.pending != null) return;
    h.pending = .{ .patch = p.capture(), .samples = project.retain(p.edit.samples), .bank = p.bank };
    for (p.bank.audio) |a| _ = project.retain(a);
}
pub fn commit(h: *History, p: anytype) void {
    var rec = h.pending orelse return;
    h.pending = null;
    const now = p.capture();
    if (std.mem.eql(u8, std.mem.asBytes(&rec.patch), std.mem.asBytes(&now)) and
        std.mem.eql(?*project.Sample, &rec.samples, &p.edit.samples) and std.meta.eql(rec.bank, p.bank))
    {
        rec.release();
        return;
    }
    for (h.records[h.cursor..h.len]) |*r| r.release();
    if (h.cursor == h.records.len) {
        h.records[0].release();
        std.mem.copyForwards(Record, h.records[0 .. h.cursor - 1], h.records[1..h.cursor]);
        h.cursor -= 1;
    }
    h.records[h.cursor] = rec;
    h.cursor += 1;
    h.len = h.cursor;
}
pub fn travel(h: *History, p: anytype, redo: bool) void {
    h.commit(p);
    if (if (redo) h.cursor == h.len else h.cursor == 0) return;
    if (!redo) h.cursor -= 1;
    const rec = &h.records[h.cursor];
    const old = p.capture();
    std.mem.swap(project.Bank, &p.bank, &rec.bank);
    std.mem.swap(project.Samples, &p.edit.samples, &rec.samples);
    p.restore(&rec.patch);
    rec.patch = old;
    if (redo) h.cursor += 1;
    p.publish();
}
pub fn clear(h: *History) void {
    if (h.pending) |*rec| rec.release();
    h.pending = null;
    for (h.records[0..h.len]) |*r| r.release();
    h.len = 0;
    h.cursor = 0;
}
