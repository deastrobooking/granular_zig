//! Stereo send effects. All lines share one allocation made at activation.
const std = @import("std");
const alloc = @import("project.zig").alloc;
pub const Pair = @Vector(2, f32);
pub fn both(v: f32) Pair {
    return @splat(v);
}
const Fx = @This();
const Line = struct {
    buf: []Pair = &.{},
    head: usize = 0,
    fn read(l: *Line, n: usize) Pair {
        return l.buf[(l.head + l.buf.len - @min(l.buf.len, n)) % l.buf.len];
    }
    fn push(l: *Line, v: Pair) void {
        l.buf[l.head] = v;
        l.head += 1;
        if (l.head == l.buf.len) l.head = 0;
    }
};
memory: []Pair = &.{},
echo: Line = .{},
loop: Line = .{},
room: [4]Line = @splat(.{}),
lp: Pair = @splat(0),
band: Pair = @splat(0),
damped: Pair = @splat(0),
air: [4]Pair = @splat(@splat(0)),
delay_filter: f32 = 0,
release: f32 = 0,
peak: f32 = 0,
g: f32 = 0,
d: f32 = 0,
delay: usize = 1,
repeat: usize = 0,
record: usize = 0,
master: f32 = 0,
smooth: f32 = 0,
pub fn deinit(f: *Fx) void {
    alloc.free(f.memory);
    f.* = .{};
}
pub fn init(f: *Fx, rate: f32) !void {
    const size: usize = @intFromFloat(@ceil(rate * 6));
    if (f.memory.len != size) {
        f.deinit();
        f.memory = try alloc.alloc(Pair, size);
    }
    @memset(f.memory, both(0));
    f.* = .{ .memory = f.memory, .delay_filter = 1 - @exp(-15080 / rate), .release = @exp(-8 / rate), .smooth = 1 - @exp(-200 / rate) };
    var start: usize = 0;
    for ([_]*Line{ &f.echo, &f.loop, &f.room[0], &f.room[1], &f.room[2], &f.room[3] }, [_]f32{ 1.3, 4, 0.0311, 0.0377, 0.0437, 0.0531 }) |l, sec| {
        const end = start + @as(usize, @intFromFloat(rate * sec));
        l.buf = f.memory[start..end];
        start = end;
    }
}
pub fn tune(f: *Fx, rate: f32, cut: f32, time: f32) void {
    f.g = @tan(std.math.pi * @min(0.46, 200 * @exp2(6.643856 * cut) / rate));
    f.d = 1 / (1 + f.g * (f.g + 1.25));
    f.delay = @intFromFloat((0.05 + time * 1.2) * rate);
}
pub fn engage(f: *Fx, n: usize) void {
    f.repeat = @min(n, f.loop.buf.len);
    f.record = f.repeat;
}
pub const Mix = struct { level: f32, drive: f32, drums: f32, delay: f32, feedback: f32, verb: f32, master: f32, repeat: f32 };
pub fn tick(f: *Fx, raw: Pair, kit: Pair, send: Pair, m: Mix) Pair {
    const b = both(f.d) * (f.band + both(f.g) * (raw - f.lp));
    const l = f.lp + both(f.g) * b;
    f.band = b + b - f.band;
    f.lp = l + l - f.lp;
    const x = @min(both(3), @max(both(-3), l * both(1 + m.drive * 14)));
    const cloud = x * (both(27) + x * x) / (both(27) + both(9) * x * x) * both(m.level / (1 + m.drive * 1.2));
    const wet = cloud + send;
    f.damped += both(f.delay_filter) * (f.echo.read(f.delay) - f.damped);
    f.echo.push(wet + f.damped * both(m.feedback * 0.85));
    const echo = f.damped * both(m.delay);
    // Orthogonal feedback matrix with independent high-frequency damping.
    var sum = both(0);
    for (&f.room, &f.air) |*line, *air| {
        air.* += both(0.47) * (line.buf[line.head] - air.*);
        sum += air.*;
    }
    for (&f.room, f.air, 0..) |*line, a, i| {
        const v = wet + echo * both(0.3) + (a - sum * both(0.5)) * both(0.91);
        line.push(if (i == 1) Pair{ v[1], v[0] } else v);
    }
    f.master += f.smooth * (m.master - f.master);
    var out = (cloud + kit * both(m.drums) + echo + sum * both(m.verb * 0.23)) * both(f.master);
    if (f.repeat != 0) {
        if (f.record > 0) {
            f.loop.push(out);
            f.record -= 1;
        } else {
            out = f.loop.read(f.repeat) * both(m.repeat);
            f.loop.push(out);
        }
    }
    f.peak = @max(f.peak * f.release, @reduce(.Max, @abs(out)));
    return out * both(0.94 / @max(1, 0.75 + f.peak));
}
