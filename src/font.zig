//! Coverage masks for the editor's lettering, baked by tools/font.py at two pixels per point.
const std = @import("std");
const data = @embedFile("assets/font.bin");
const extra = [_]u21{ '·', '×', '→', '←', '▶', '■', '●', '▾' };
const count = 95 + extra.len;
pub const Face = enum { small, body, value };
/// Device pixels. The advance of every glyph is the cell width.
pub const Cell = struct { w: usize, h: usize };
const cells = [_]Cell{ .{ .w = 12, .h = 26 }, .{ .w = 13, .h = 28 }, .{ .w = 15, .h = 32 } };
pub const logo = Cell{ .w = 34, .h = 50 };
const starts = blk: {
    var a: [cells.len + 1]usize = undefined;
    a[0] = 0;
    for (cells, 0..) |c, i| a[i + 1] = a[i] + c.w * c.h * count;
    break :blk a;
};
comptime {
    std.debug.assert(data.len == starts[cells.len] + 5 * logo.w * logo.h);
}
pub fn cell(face: Face) Cell {
    return cells[@backingInt(face)];
}
pub fn glyph(face: Face, ch: u21) []const u8 {
    const i: usize = if (ch >= 32 and ch < 127) ch - 32 else 95 + (std.mem.findScalar(u21, &extra, ch) orelse return glyph(face, '?'));
    const c = cell(face);
    return data[starts[@backingInt(face)] + i * c.w * c.h ..][0 .. c.w * c.h];
}
pub fn letter(i: usize) []const u8 {
    return data[starts[cells.len] + i * logo.w * logo.h ..][0 .. logo.w * logo.h];
}
/// File names can be cut in the middle of a character, so a bad byte reads as '?'.
pub const Text = struct {
    str: []const u8,
    pub fn next(t: *Text) ?u21 {
        if (t.str.len == 0) return null;
        const n = std.unicode.utf8ByteSequenceLength(t.str[0]) catch 1;
        const take = @min(n, t.str.len);
        defer t.str = t.str[take..];
        return std.unicode.utf8Decode(t.str[0..take]) catch '?';
    }
};
pub fn length(str: []const u8) usize {
    var t = Text{ .str = str };
    var n: usize = 0;
    while (t.next()) |_| n += 1;
    return n;
}
test "every cell is in range and a cut name stays readable" {
    for ([_]Face{ .small, .body, .value }) |face| for ([_]u21{ ' ', '~', '▾', 0x1f600 }) |ch| {
        const c = cell(face);
        try std.testing.expectEqual(c.w * c.h, glyph(face, ch).len);
    };
    try std.testing.expectEqual(2, length("a\xe2\x96c"));
    try std.testing.expectEqual(2, length("a\xe2"));
}
