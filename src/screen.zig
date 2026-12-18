//! Top-down RGB pixel surface shared by the editor and its preview. Layout uses
//! points. The surface holds two pixels per point, which is one to one on a Retina display.
const std = @import("std");
const font = @import("font.zig");
const alloc = @import("project.zig").alloc;
pub const Face = font.Face;
const Screen = @This();
pub const width = 1120;
pub const height = 780;
pub const scale = 2;
pub const columns = width * scale;
pub const rows = height * scale;
/// Allocated on first use, because hosts can create the editor on a small stack.
pixels: []u32 = &.{},
dials: [2]Dial = undefined,

// Knob arcs reuse one coverage and angle per pixel.
const sweep = 135;
const Dial = struct {
    const max = 88;
    size: usize,
    cover: [max * max]u8,
    angle: [max * max]i16,
    fn init(d: *Dial, size: usize) void {
        d.size = size;
        const mid = @as(f32, @floatFromInt(size)) / 2;
        const ring = mid * 0.75;
        const half = mid / 12;
        for (0..size) |y| for (0..size) |x| {
            const dx = @as(f32, @floatFromInt(x)) + 0.5 - mid;
            const dy = @as(f32, @floatFromInt(y)) + 0.5 - mid;
            const deg = std.math.atan2(dx, -dy) * 180 / std.math.pi;
            const c = std.math.clamp(half + 0.5 - @abs(@sqrt(dx * dx + dy * dy) - ring), 0, 1);
            d.cover[y * size + x] = if (@abs(deg) > sweep) 0 else @intFromFloat(c * 255);
            d.angle[y * size + x] = @intFromFloat(deg * 10);
        };
    }
};

pub fn ensure(s: *Screen) bool {
    if (s.pixels.len != 0) return true;
    s.pixels = alloc.alloc(u32, columns * rows) catch return false;
    s.dials[0].init(88);
    s.dials[1].init(60);
    return true;
}
pub fn deinit(s: *Screen) void {
    alloc.free(s.pixels);
    s.pixels = &.{};
}
fn over(under: u32, color: u32, a: u32) u32 {
    const b = 256 - a;
    const rb = ((color & 0xff00ff) * a + (under & 0xff00ff) * b) >> 8 & 0xff00ff;
    const g = ((color & 0xff00) * a + (under & 0xff00) * b) >> 8 & 0xff00;
    return rb | g;
}
pub fn mix(a: u32, b: u32, v: u32, max: u32) u32 {
    return over(a, b, v * 256 / max);
}
const Clip = struct { x0: usize, x1: usize, y0: usize, y1: usize };
fn clip(x: i32, y: i32, w: i32, h: i32) ?Clip {
    const x0 = @max(x, 0);
    const y0 = @max(y, 0);
    const x1 = @min(columns, x + w);
    const y1 = @min(rows, y + h);
    if (x0 >= x1 or y0 >= y1) return null;
    return .{ .x0 = @intCast(x0), .x1 = @intCast(x1), .y0 = @intCast(y0), .y1 = @intCast(y1) };
}
/// Device pixels, for thin marks and waveform columns.
pub fn fine(s: *Screen, x: i32, y: i32, w: i32, h: i32, color: u32) void {
    const c = clip(x, y, w, h) orelse return;
    for (c.y0..c.y1) |row| @memset(s.pixels[row * columns + c.x0 .. row * columns + c.x1], color);
}
pub fn rect(s: *Screen, x: i32, y: i32, w: i32, h: i32, color: u32) void {
    s.fine(x * scale, y * scale, w * scale, h * scale, color);
}
/// Alpha runs from 0 to 256.
pub fn tint(s: *Screen, x: i32, y: i32, w: i32, h: i32, color: u32, alpha: u32) void {
    const c = clip(x * scale, y * scale, w * scale, h * scale) orelse return;
    for (c.y0..c.y1) |row| for (s.pixels[row * columns + c.x0 .. row * columns + c.x1]) |*px| {
        px.* = over(px.*, color, alpha);
    };
}
pub fn frame(s: *Screen, x: i32, y: i32, w: i32, h: i32, color: u32) void {
    s.rect(x, y, w, 1, color);
    s.rect(x, y + h - 1, w, 1, color);
    s.rect(x, y + 1, 1, h - 2, color);
    s.rect(x + w - 1, y + 1, 1, h - 2, color);
}
fn stamp(s: *Screen, x: i32, y: i32, size: font.Cell, mask: []const u8, color: u32) void {
    const c = clip(x, y, @intCast(size.w), @intCast(size.h)) orelse return;
    for (c.y0..c.y1) |row| for (c.x0..c.x1) |col| {
        const my: usize = @intCast(@as(i32, @intCast(row)) - y);
        const mx: usize = @intCast(@as(i32, @intCast(col)) - x);
        const a: u32 = mask[my * size.w + mx];
        if (a == 0) continue;
        const px = &s.pixels[row * columns + col];
        px.* = over(px.*, color, a + (a >> 7));
    };
}
/// Width in points. Spacing is extra device pixels after each letter.
pub fn measure(face: Face, str: []const u8, spacing: i32) i32 {
    const n: i32 = @intCast(font.length(str));
    return @divTrunc(n * (@as(i32, @intCast(font.cell(face).w)) + spacing) - spacing + 1, scale);
}
/// The point is the top left of the first cell.
pub fn spaced(s: *Screen, face: Face, x: i32, y: i32, color: u32, str: []const u8, spacing: i32) void {
    const size = font.cell(face);
    var left = x * scale;
    var t = font.Text{ .str = str };
    while (t.next()) |ch| {
        s.stamp(left, y * scale, size, font.glyph(face, ch), color);
        left += @as(i32, @intCast(size.w)) + spacing;
    }
}
pub fn text(s: *Screen, face: Face, x: i32, y: i32, color: u32, str: []const u8) void {
    s.spaced(face, x, y, color, str, 0);
}
/// Centered on the point in both directions.
pub fn center(s: *Screen, face: Face, x: i32, y: i32, color: u32, str: []const u8, spacing: i32) void {
    s.spaced(face, x - @divTrunc(measure(face, str, spacing), 2), y - @as(i32, @intCast(font.cell(face).h / 4)), color, str, spacing);
}
pub fn logo(s: *Screen, x: i32, y: i32) void {
    for ([_]i32{ 3, -3, 0 }, [_]u32{ 0x7d1f3a, 0x2c5c55, 0xffffff }) |shift, color| for (0..5) |i| {
        s.stamp(x * scale + shift + @as(i32, @intCast(i * font.logo.w)), y * scale, font.logo, font.letter(i), color);
    };
}
/// Round shapes take device coordinates so they can move by less than a point.
pub fn disc(s: *Screen, x: f32, y: f32, r: f32, color: u32, alpha: f32) void {
    const c = around(x, y, r + 1) orelse return;
    for (c.y0..c.y1) |row| for (c.x0..c.x1) |col| {
        const a = std.math.clamp(r + 0.5 - distance(col, row, x, y), 0, 1) * alpha;
        const px = &s.pixels[row * columns + col];
        if (a > 0) px.* = over(px.*, color, @intFromFloat(a * 256));
    };
}
/// Adds light that fades out at the radius.
pub fn glow(s: *Screen, x: f32, y: f32, r: f32, color: u32, alpha: f32) void {
    const c = around(x, y, r) orelse return;
    for (c.y0..c.y1) |row| for (c.x0..c.x1) |col| {
        const dx = @as(f32, @floatFromInt(col)) + 0.5 - x;
        const dy = @as(f32, @floatFromInt(row)) + 0.5 - y;
        const k = 1 - (dx * dx + dy * dy) / (r * r);
        if (k <= 0) continue;
        const a: u32 = @intFromFloat(k * k * k * alpha * 256);
        const px = &s.pixels[row * columns + col];
        var sum: u32 = 0;
        inline for (.{ 0, 8, 16 }) |n| sum |= @as(u32, @min(255, (px.* >> n & 255) + ((color >> n & 255) * a >> 8))) << n;
        px.* = sum;
    };
}
fn distance(col: usize, row: usize, x: f32, y: f32) f32 {
    const dx = @as(f32, @floatFromInt(col)) + 0.5 - x;
    const dy = @as(f32, @floatFromInt(row)) + 0.5 - y;
    return @sqrt(dx * dx + dy * dy);
}
fn around(x: f32, y: f32, r: f32) ?Clip {
    const left: i32 = @intFromFloat(@floor(x - r));
    const top: i32 = @intFromFloat(@floor(y - r));
    const size: i32 = @intFromFloat(@ceil(2 * r) + 1);
    return clip(left, top, size, size);
}
pub fn line(s: *Screen, x0: f32, y0: f32, x1: f32, y1: f32, thick: f32, color: u32) void {
    const left: i32 = @intFromFloat(@floor(@min(x0, x1) - thick));
    const top: i32 = @intFromFloat(@floor(@min(y0, y1) - thick));
    const w: i32 = @intFromFloat(@ceil(@abs(x1 - x0) + 2 * thick + 1));
    const h: i32 = @intFromFloat(@ceil(@abs(y1 - y0) + 2 * thick + 1));
    const c = clip(left, top, w, h) orelse return;
    const dx = x1 - x0;
    const dy = y1 - y0;
    const len = @max(0.001, dx * dx + dy * dy);
    for (c.y0..c.y1) |row| for (c.x0..c.x1) |col| {
        const px = @as(f32, @floatFromInt(col)) + 0.5;
        const py = @as(f32, @floatFromInt(row)) + 0.5;
        const t = std.math.clamp(((px - x0) * dx + (py - y0) * dy) / len, 0, 1);
        const a = std.math.clamp(thick / 2 + 0.5 - distance(col, row, x0 + t * dx, y0 + t * dy), 0, 1);
        const at = &s.pixels[row * columns + col];
        if (a > 0) at.* = over(at.*, color, @intFromFloat(a * 256));
    };
}
/// Both fractions run along the sweep. The lit arc joins them, and the pointer marks the value.
pub fn knob(s: *Screen, x: i32, y: i32, small: bool, from: f32, value: f32, track: u32, color: u32) void {
    const d = &s.dials[@intFromBool(small)];
    const size: i32 = @intCast(d.size);
    const left = x * scale - @divTrunc(size, 2);
    const top = y * scale - @divTrunc(size, 2);
    const lo = (@min(from, value) * 2 - 1) * sweep * 10;
    const hi = (@max(from, value) * 2 - 1) * sweep * 10;
    for (0..d.size) |row| for (0..d.size) |col| {
        const i = row * d.size + col;
        const a: u32 = d.cover[i];
        if (a == 0) continue;
        const deg: f32 = @floatFromInt(d.angle[i]);
        const at = @as(usize, @intCast(top)) + row;
        const px = &s.pixels[at * columns + @as(usize, @intCast(left)) + col];
        px.* = over(px.*, if (deg >= lo and deg <= hi and hi - lo > 4) color else track, a + (a >> 7));
    };
    const mid = @as(f32, @floatFromInt(size)) / 2;
    const cx: f32 = @floatFromInt(x * scale);
    const cy: f32 = @floatFromInt(y * scale);
    const turn = (value * 2 - 1) * sweep * std.math.pi / 180.0;
    const ax = @sin(turn) * mid;
    const ay = -@cos(turn) * mid;
    s.line(cx + ax * 0.36, cy + ay * 0.36, cx + ax * 0.76, cy + ay * 0.76, if (small) 3 else 4, 0xffffff);
}
test "shapes stay inside the surface" {
    var s = Screen{};
    try std.testing.expect(s.ensure());
    defer s.deinit();
    @memset(s.pixels, 0);
    s.rect(-10, -10, 20, 20, 0xffffff);
    try std.testing.expectEqual(0xffffff, s.pixels[0]);
    try std.testing.expectEqual(0, s.pixels[20]);
    s.disc(-5, columns, 40, 0xff, 1);
    s.glow(columns, rows, 60, 0xffffff, 1);
    s.line(-50, -50, columns + 50, rows + 50, 3, 0xff00);
    s.text(.value, width - 4, height - 4, 0xffffff, "edge");
    s.tint(0, 0, width, 1, 0xff0000, 128);
    try std.testing.expectEqual(0, measure(.small, "", 0));
}
