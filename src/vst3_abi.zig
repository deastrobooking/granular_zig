//! VST 3.8.1 interface IDs and layouts, from Steinberg's pluginterfaces.
//! See docs/VST3-LICENSE.txt. No SDK or C++ runtime is linked.
const std = @import("std");
const windows = @import("builtin").os.tag == .windows;
pub const Result = i32;
pub const ok = 0;
pub const no = 1;
pub const invalid: Result = if (windows) @bitCast(@as(u32, 0x80070057)) else 2;
pub const not_implemented: Result = if (windows) @bitCast(@as(u32, 0x80004001)) else 3;
pub const unsupported: Result = if (windows) @bitCast(@as(u32, 0x80004002)) else -1;
pub const Id = [16]u8;
pub const Wide = [128]u16;
pub const String = [*:0]const u8;
pub const Ptr = *const anyopaque;

pub fn id(comptime hex: *const [32:0]u8) Id {
    var bytes: Id = undefined;
    _ = std.fmt.hexToBytes(&bytes, hex) catch unreachable;
    if (windows) {
        std.mem.reverse(u8, bytes[0..4]);
        std.mem.reverse(u8, bytes[4..6]);
        std.mem.reverse(u8, bytes[6..8]);
    }
    return bytes;
}
pub fn matches(a: *const Id, comptime hex: *const [32:0]u8) bool {
    return std.mem.eql(u8, a, &comptime id(hex));
}

pub const unknown = "0000000000000000C000000000000046";
pub const factory = "7A4D811C52114A1FAED9D2EE0B43BF9F";
pub const factory2 = "0007B650F24B4C0BA464EDB9F00B2ABB";
pub const midi_mapping = "DF0FF9F749B74669B63AB7327ADBF5E5";
pub const base = "22888DDB156E45AE8358B34808190625";
pub const component = "E831FF31F2D54301928EBBEE25697802";
pub const processor = "42043F99B7DA453CA569E79D9AAEC33D";
pub const controller = "DCD7BBE37742448DA874AACC979C759E";
pub const requirements = "2A654303EF764E3D95B5FE83730EF6D0";
pub const view = "5BC32507D06049EAA6151B522B755B29";
pub const handler2 = "F040B4B3A36045ECABCDC045B4D5A2CC";

// Only the vtable pointer is public. Host objects are never cast to
// Grain's larger interface handles.
pub const Object = extern struct {
    vt: [*]const Ptr,
    pub fn call(self: *Object, comptime slot: usize, comptime Fn: type) *const Fn {
        return @ptrCast(@alignCast(self.vt[slot]));
    }
    pub fn retain(self: *Object) void {
        _ = self.call(1, fn (*Object) callconv(.c) u32)(self);
    }
    pub fn release(self: *Object) void {
        _ = self.call(2, fn (*Object) callconv(.c) u32)(self);
    }
    pub fn query(self: *Object, comptime iid: *const [32:0]u8) ?*Object {
        var out: ?*Object = null;
        if (self.call(0, fn (*Object, *const Id, *?*Object) callconv(.c) Result)(self, &comptime id(iid), &out) != ok) return null;
        return out;
    }
};
pub fn table(comptime entries: anytype) [entries.len]Ptr {
    var vt: [entries.len]Ptr = undefined;
    inline for (entries, 0..) |f, i| vt[i] = @ptrCast(&f);
    return vt;
}
pub fn ascii(dest: []u8, value: []const u8) void {
    @memset(dest, 0);
    @memcpy(dest[0..value.len], value);
}
pub fn wide(dest: *Wide, value: []const u8) void {
    dest.* = @splat(0);
    for (value, 0..) |ch, i| dest[i] = ch;
}
pub const FactoryInfo = extern struct { vendor: [64]u8, url: [256]u8, email: [128]u8, flags: i32 };
pub const ClassInfo = extern struct { cid: Id, cardinality: i32 = 0x7fffffff, category: [32]u8 = undefined, name: [64]u8 = undefined };
pub const ClassInfo2 = extern struct { basic: ClassInfo, flags: u32, categories: [128]u8, vendor: [64]u8, version: [64]u8, sdk: [64]u8 };
pub const BusInfo = extern struct { media: i32, direction: i32, channels: i32, name: Wide = undefined, kind: i32 = 0, flags: u32 = 1 };
pub const Parameter = extern struct { id: u32, title: Wide = undefined, short: Wide = undefined, units: Wide = @splat(0), steps: i32, initial: f64, unit: i32 = 0, flags: i32 = 1 };
pub const Rect = extern struct { left: i32 = 0, top: i32 = 0, right: i32, bottom: i32 };
pub const Setup = extern struct { mode: i32, precision: i32, max_frames: i32, rate: f64 };
pub const Audio = extern struct { channels: i32, silence: u64, buffers: ?[*]?[*]u8 };
pub const Process = extern struct {
    mode: i32 = 0,
    precision: i32 = 0,
    frames: i32,
    input_count: i32 = 0,
    output_count: i32 = 0,
    inputs: ?[*]Audio = null,
    outputs: ?[*]Audio = null,
    changes: ?*Object = null,
    output_changes: ?*Object = null,
    input_events: ?*Object = null,
    events: ?*Object = null,
    context: ?*const Context = null,
};
// Only read the prefix ending at tempo.
pub const Context = extern struct {
    state: u32,
    rate: f64,
    samples: i64 = 0,
    system: i64 = 0,
    continuous: i64 = 0,
    beats: f64 = 0,
    bar: f64 = 0,
    start: f64 = 0,
    end: f64 = 0,
    tempo: f64 = 120,
    signature_n: i32 = 4,
    signature_d: i32 = 4,
    chord: u32 = 0,
    smpte: i32 = 0,
    frame_rate: u64 = 0,
    clock: i32 = 0,
};
pub const NoteOn = extern struct { channel: i16, pitch: i16, tuning: f32 = 0, velocity: f32, length: i32 = 0, id: i32 };
pub const NoteOff = extern struct { channel: i16, pitch: i16, velocity: f32, id: i32, tuning: f32 = 0 };
pub const Event = extern struct {
    bus: i32 = 0,
    offset: i32,
    ppq: f64,
    flags: u16 = 0,
    kind: u16,
    data: extern union { on: NoteOn, off: NoteOff, control: ControlOut, storage: [3]u64 },
};
/// A MIDI controller on its way out, kLegacyMIDICCOutEvent.
pub const control_out = 65535;
pub const ControlOut = extern struct { number: u8, channel: i8, value: i8, value2: i8 = 0 };
