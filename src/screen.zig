//! Top-down RGB pixel surface shared by the editor and its preview.
const std = @import("std");
const glyph = @import("font.zig").glyph;
const Screen = @This();
pub const width = 1000;
pub const height = 744;
pixels: [width * height]u32 = undefined,

pub fn rect(s: *Screen, x: i32, y: i32, w: i32, h: i32, color: u32) void {
    const left = @max(x, 0);
    const right = @min(width, x + w);
    if (left >= right) return;
    var row = @max(y, 0);
    while (row < @min(height, y + h)) : (row += 1) {
        const i: usize = @intCast(row * width + left);
        @memset(s.pixels[i..][0..@intCast(right - left)], color);
    }
}

pub fn text(s: *Screen, x: i32, y: i32, color: u32, str: []const u8) void {
    for (str, 0..) |ch, i| {
        const left = x + 12 * @as(i32, @intCast(i));
        for (glyph(ch), 0..) |bits, j| {
            for (0..5) |k| {
                if (bits & (@as(u5, 16) >> @intCast(k)) != 0)
                    s.rect(left + @as(i32, @intCast(k)) * 2, y + @as(i32, @intCast(j)) * 2, 2, 2, color);
            }
        }
    }
}

pub fn center(s: *Screen, x: i32, y: i32, color: u32, str: []const u8) void {
    s.text(x - @as(i32, @intCast(str.len)) * 6 + 1, y - 7, color, str);
}

/// A rectangle with its corners nipped off, the way 16-bit art rounds a box.
pub fn chunk(s: *Screen, x: i32, y: i32, w: i32, h: i32, color: u32) void {
    if (w <= 0 or h <= 0) return;
    const k: i32 = @min(2, @divTrunc(@min(w, h), 4));
    s.rect(x + k, y, w - 2 * k, h, color);
    s.rect(x, y + k, k, h - 2 * k, color);
    s.rect(x + w - k, y + k, k, h - 2 * k, color);
}
/// Seven-pixel lettering, for places where a caption would be too loud.
pub fn tiny(s: *Screen, x: i32, y: i32, color: u32, str: []const u8) void {
    for (str, 0..) |ch, i| {
        const left = x + 6 * @as(i32, @intCast(i));
        for (glyph(ch), 0..) |bits, j| for (0..5) |k| {
            if (bits & (@as(u5, 16) >> @intCast(k)) != 0) s.rect(left + @as(i32, @intCast(k)), y + @as(i32, @intCast(j)), 1, 1, color);
        };
    }
}
pub fn mix(a: u32, b: u32, v: u32, max: u32) u32 {
    var result: u32 = 0;
    inline for (.{ 0, 8, 16 }) |n| {
        result |= (((a >> n & 255) * (max - v) + (b >> n & 255) * v) / max) << n;
    }
    return result;
}
