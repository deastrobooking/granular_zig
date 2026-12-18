//! Share codes. A code holds settings, patterns and chords, never audio.
//! "GRAIN3:" carries one setup and "GRAIN3B:" carries the filled bank slots.
const std = @import("std");
const ctrl = @import("controls.zig");
const project = @import("project.zig");
const base64 = std.base64.url_safe_no_pad;
const one = "GRAIN3:";
const many = "GRAIN3B:";
const Entry = extern struct { index: u32, name: [24]u8, patch: project.Patch };
pub const Result = union(enum) { setup: bool, slots: usize };
pub const max = many.len + base64.Encoder.calcSize(8 * @sizeOf(Entry) + 4);

// The checksum also covers the layout, so a code from another version is refused whole.
fn check(bytes: []const u8) u32 {
    var h = std.hash.Crc32.init();
    h.update(std.mem.asBytes(&[_]u32{ ctrl.specs.len, @sizeOf(project.Patch) }));
    h.update(bytes);
    return h.final();
}
fn write(prefix: []const u8, bytes: []u8, n: usize, out: []u8) []const u8 {
    std.mem.writeInt(u32, bytes[n..][0..4], check(bytes[0..n]), .little);
    @memcpy(out[0..prefix.len], prefix);
    return out[0 .. prefix.len + base64.Encoder.encode(out[prefix.len..], bytes[0 .. n + 4]).len];
}
pub fn setup(p: anytype, out: *[max]u8) []const u8 {
    var bytes: [@sizeOf(project.Patch) + 4]u8 = undefined;
    const patch = p.capture();
    @memcpy(bytes[0..@sizeOf(project.Patch)], std.mem.asBytes(&patch));
    return write(one, &bytes, @sizeOf(project.Patch), out);
}
/// Empty when no slot is filled.
pub fn slots(p: anytype, out: *[max]u8) []const u8 {
    var bytes: [8 * @sizeOf(Entry) + 4]u8 = undefined;
    var n: usize = 0;
    for (0..8) |i| if (p.bank.used & (@as(u32, 1) << @intCast(i)) != 0) {
        const entry = Entry{ .index = @intCast(i), .name = p.bank.names[i], .patch = p.bank.slots[i] };
        @memcpy(bytes[n..][0..@sizeOf(Entry)], std.mem.asBytes(&entry));
        n += @sizeOf(Entry);
    };
    return if (n == 0) "" else write(many, &bytes, n, out);
}
fn read(text: []const u8, out: []u8) ![]const u8 {
    const n = try base64.Decoder.calcSizeForSlice(text);
    if (n < 4 or n > out.len) return error.Length;
    try base64.Decoder.decode(out[0..n], text);
    if (std.mem.readInt(u32, out[n - 4 ..][0..4], .little) != check(out[0 .. n - 4])) return error.Checksum;
    return out[0 .. n - 4];
}
pub fn load(p: anytype, code: []const u8) !Result {
    const text = std.mem.trim(u8, code, " \t\r\n");
    var bytes: [8 * @sizeOf(Entry) + 4]u8 = undefined;
    if (std.mem.startsWith(u8, text, many)) {
        const data = try read(text[many.len..], &bytes);
        const count = data.len / @sizeOf(Entry);
        if (count == 0 or data.len % @sizeOf(Entry) != 0) return error.Length;
        var entries: [8]Entry = undefined;
        @memcpy(std.mem.sliceAsBytes(entries[0..count]), data);
        // Check every slot before changing any of them.
        for (entries[0..count]) |*x| if (x.index > 7 or x.name[23] != 0 or !x.patch.valid()) return error.Invalid;
        for (entries[0..count]) |x| {
            p.clearSlot(x.index);
            p.bank.used |= @as(u32, 1) << @intCast(x.index);
            p.bank.slots[x.index] = x.patch;
            p.bank.names[x.index] = x.name;
        }
        p.publish();
        return .{ .slots = count };
    }
    if (!std.mem.startsWith(u8, text, one)) return error.Prefix;
    const data = try read(text[one.len..], &bytes);
    if (data.len != @sizeOf(project.Patch)) return error.Length;
    var patch: project.Patch = undefined;
    @memcpy(std.mem.asBytes(&patch), data);
    if (!patch.valid()) return error.Invalid;
    for ([_]ctrl.Id{ .master, .bypass }) |id| patch.values[@backingInt(id)] = p.get(@backingInt(id));
    var missing = false;
    const source = &patch.values[@backingInt(ctrl.Id.source)];
    if (source.* == 6) {
        missing = true;
        if (p.edit.samples[16] == null) source.* = 0;
    }
    if (patch.extra.cuts.source == 6) patch.extra.cuts = if (p.edit.extra.cuts.source == 6) p.edit.extra.cuts else .{};
    for (&patch.pattern.pads, &patch.extra.regions, 0..) |*pad, *region, i| {
        if (pad.sound < 16) {
            p.edit.replace(i, null);
            continue;
        }
        if (region.source < 6) {
            // Factory slices need no audio. Make sure the range exists.
            if (region.end <= project.factory[region.source].len) {
                p.edit.replace(i, null);
                continue;
            }
        }
        missing = true;
        // Keep a sound that is already on the pad, otherwise its drum.
        const own = p.edit.pattern.pads[i].sound >= 16;
        pad.sound = if (own) p.edit.pattern.pads[i].sound else @intCast(i);
        region.* = if (own) p.edit.extra.regions[i] else .{};
    }
    p.restore(&patch);
    p.publish();
    return .{ .setup = missing };
}
