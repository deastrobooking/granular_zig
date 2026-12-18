const std = @import("std");
const Screen = @import("screen.zig");
const Editor = @import("editor.zig");
const Instance = @import("plugin.zig").Instance;
pub fn main(init: std.process.Init) !void {
    const alloc = init.arena.allocator();
    const args = try init.minimal.args.toSlice(alloc);
    const ui = try alloc.create(Editor);
    ui.* = .{};
    const p = try alloc.create(Instance);
    p.* = .{ .plugin = undefined, .host = undefined };
    if (args.len > 2) ui.tab = try std.fmt.parseInt(usize, args[2], 10);
    ui.draw(p);
    const pixels = std.mem.sliceAsBytes(ui.screen.pixels[0..]);
    const file = try alloc.alloc(u8, 54 + pixels.len);
    @memset(file[0..54], 0);
    @memcpy(file[0..2], "BM");
    std.mem.writeInt(u32, file[2..6], @intCast(file.len), .little);
    std.mem.writeInt(u32, file[10..14], 54, .little);
    std.mem.writeInt(u32, file[14..18], 40, .little);
    std.mem.writeInt(i32, file[18..22], Screen.width, .little);
    std.mem.writeInt(i32, file[22..26], -Screen.height, .little);
    std.mem.writeInt(u16, file[26..28], 1, .little);
    std.mem.writeInt(u16, file[28..30], 32, .little);
    @memcpy(file[54..], pixels);
    try std.Io.Dir.cwd().writeFile(init.io, .{ .sub_path = args[1], .data = file });
}
