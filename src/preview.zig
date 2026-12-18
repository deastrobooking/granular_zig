const std = @import("std");
const Screen = @import("screen.zig");
const Editor = @import("editor.zig");
const Instance = @import("plugin.zig").Instance;
const c = @import("clap.zig");
/// Runs two seconds of the instrument so that the picture shows grains, steps and scopes in motion.
fn perform(alloc: std.mem.Allocator, ui: *Editor, p: *Instance) !void {
    const Id = @import("controls.zig").Id;
    for ([_]Id{ .cloud, .beats, .lock, .sync1 }, [_]i32{ 1, 1, 1, 6 }) |id, v| p.put(@backingInt(id), @floatFromInt(v));
    p.edit.pattern.routes[6] = 16;
    p.edit.pattern.routes[2] = 4;
    p.edit.pattern.routes[4] = 9;
    const none = struct {
        fn size(_: *const c.Input) callconv(.c) u32 {
            return 0;
        }
        fn get(_: *const c.Input, _: u32) callconv(.c) ?*const c.Header {
            return null;
        }
        fn extension(_: *const c.Host, _: c.String) callconv(.c) ?*const anyopaque {
            return null;
        }
        fn ignore(_: *const c.Host) callconv(.c) void {}
    };
    const host = try alloc.create(c.Host);
    host.* = .{ .name = "Preview", .vendor = "", .url = "", .host_version = "1", .get_extension = none.extension, .request_process = none.ignore, .request_restart = none.ignore, .request_callback = none.ignore };
    p.host = host;
    p.storeSlot(0, true);
    p.storeSlot(1, false);
    ui.slot = 0;
    p.publish();
    try p.engine.init(44100);
    for (0..62) |_| {
        p.run(1470, null, &.{ .ctx = null, .get = none.get, .size = none.size }, .{});
        ui.animate(p);
    }
}
pub fn main(init: std.process.Init) !void {
    const alloc = init.arena.allocator();
    const args = try init.minimal.args.toSlice(alloc);
    const ui = try alloc.create(Editor);
    ui.* = .{};
    const p = try alloc.create(Instance);
    p.* = .{ .plugin = undefined, .host = undefined };
    if (args.len > 2) ui.tab = try std.fmt.parseInt(usize, args[2], 10);
    if (args.len > 3) try perform(alloc, ui, p);
    ui.draw(p);
    const pixels = std.mem.sliceAsBytes(ui.screen.pixels);
    const file = try alloc.alloc(u8, 54 + pixels.len);
    @memset(file[0..54], 0);
    @memcpy(file[0..2], "BM");
    std.mem.writeInt(u32, file[2..6], @intCast(file.len), .little);
    std.mem.writeInt(u32, file[10..14], 54, .little);
    std.mem.writeInt(u32, file[14..18], 40, .little);
    std.mem.writeInt(i32, file[18..22], Screen.columns, .little);
    std.mem.writeInt(i32, file[22..26], -Screen.rows, .little);
    std.mem.writeInt(u16, file[26..28], 1, .little);
    std.mem.writeInt(u16, file[28..30], 32, .little);
    @memcpy(file[54..], pixels);
    try std.Io.Dir.cwd().writeFile(init.io, .{ .sub_path = args[1], .data = file });
}
