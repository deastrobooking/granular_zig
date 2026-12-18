//! Offline analysis for editor actions only. The audio thread never calls this.
const std = @import("std");
const Frames = @import("project.zig").Frames;

pub fn markers(data: Frames, transients: bool) [17]usize {
    var cuts: [17]usize = undefined;
    for (&cuts, 0..) |*v, i| v.* = data.len * i / 16;
    if (!transients or data.len < 4096) return cuts;
    // Search around each equal division. Disjoint windows keep cuts ordered
    // and give quiet passages a useful fallback.
    for (1..16) |i| {
        const half = data.len / 32;
        var pos = cuts[i] - half;
        const stop = cuts[i] + half;
        const width = @min(128, half / 2);
        var last: f32 = 0;
        var best: f32 = 0;
        while (pos + width <= stop) : (pos += width) {
            var energy: f32 = 0;
            for (data[pos..][0..width]) |frame| energy += @floatFromInt(@as(u32, @abs(frame[0])) + @abs(frame[1]));
            const rise = energy - last * 1.5;
            if (pos != stop - 2 * half and rise > best and rise > 200 * @as(f32, @floatFromInt(width))) {
                best = rise;
                cuts[i] = pos;
            }
            last = energy;
        }
    }
    return cuts;
}

fn estimate(data: Frames) ?f32 {
    var values: [1024]f32 = undefined;
    var mean: f32 = 0;
    for (&values, 0..) |*v, i| {
        var sum: i32 = 0;
        for (data[4 * i ..][0..4]) |frame| sum += @as(i32, frame[0]) + frame[1];
        v.* = @as(f32, @floatFromInt(sum)) / 8;
        mean += v.*;
    }
    var power: f32 = 0;
    for (&values) |*v| {
        v.* -= mean / 1024;
        power += v.* * v.*;
    }
    if (power < 1024 * 100 * 100) return null;
    var corr: [226]f32 = undefined;
    for (4..corr.len) |lag| {
        var a: f32 = 0;
        var b: f32 = 0;
        var cross: f32 = 0;
        for (values[lag..], values[0 .. values.len - lag]) |x, y| {
            a += x * x;
            b += y * y;
            cross += x * y;
        }
        corr[lag] = cross / @sqrt(@max(1, a * b));
        const k = lag - 1;
        if (k < 5 or corr[k] < 0.91 or corr[k] <= corr[k - 1] or corr[k] <= corr[k + 1]) continue;
        const delta = 0.5 * (corr[k - 1] - corr[k + 1]) / (corr[k - 1] + corr[k + 1] - 2 * corr[k]);
        const hz = 11025 / (@as(f32, @floatFromInt(k)) + delta);
        return 69 + 12 * @log2(hz / 440);
    }
    return null;
}
pub fn pitch(data: Frames) ?f32 {
    if (data.len < 12288) return null;
    const start: usize = @min(4410, data.len - 12288);
    const a = estimate(data[start..]) orelse return null;
    const b = estimate(data[start + 4096 ..]) orelse return null;
    const c = estimate(data[start + 8192 ..]) orelse return null;
    if (@max(a, b, c) - @min(a, b, c) > 0.2) return null;
    return (a + b + c) / 3;
}
