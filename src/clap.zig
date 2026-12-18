//! CLAP 1.2.11 ABI subset. See https://github.com/free-audio/clap/tree/1.2.11/include/clap
//! Keep this layer declarative. All host pointers are borrowed.
pub const String = [*:0]const u8;
pub const Version = extern struct { major: u32 = 1, minor: u32 = 2, revision: u32 = 11 };
pub const Entry = extern struct {
    version: Version = .{},
    init: *const fn (String) callconv(.c) bool,
    deinit: *const fn () callconv(.c) void,
    get_factory: *const fn (String) callconv(.c) ?*const anyopaque,
};
pub const Factory = extern struct {
    count: *const fn (*const Factory) callconv(.c) u32,
    descriptor: *const fn (*const Factory, u32) callconv(.c) ?*const Descriptor,
    create: *const fn (*const Factory, *const Host, String) callconv(.c) ?*const Plugin,
};
pub const Descriptor = extern struct {
    clap_version: Version = .{},
    id: String,
    name: String,
    vendor: String,
    url: String = "",
    manual_url: String = "",
    support_url: String = "",
    version: String,
    description: String,
    features: [*]const ?String,
};
pub const Host = extern struct {
    version: Version = .{},
    data: ?*anyopaque = null,
    name: String,
    vendor: String,
    url: String,
    host_version: String,
    get_extension: *const fn (*const Host, String) callconv(.c) ?*const anyopaque,
    request_restart: *const fn (*const Host) callconv(.c) void,
    request_process: *const fn (*const Host) callconv(.c) void,
    request_callback: *const fn (*const Host) callconv(.c) void,
};
pub const Plugin = extern struct {
    desc: *const Descriptor,
    data: *anyopaque,
    init: *const fn (*const Plugin) callconv(.c) bool,
    destroy: *const fn (*const Plugin) callconv(.c) void,
    activate: *const fn (*const Plugin, f64, u32, u32) callconv(.c) bool,
    deactivate: *const fn (*const Plugin) callconv(.c) void,
    start_processing: *const fn (*const Plugin) callconv(.c) bool,
    stop_processing: *const fn (*const Plugin) callconv(.c) void,
    reset: *const fn (*const Plugin) callconv(.c) void,
    process: *const fn (*const Plugin, *const Process) callconv(.c) i32,
    get_extension: *const fn (*const Plugin, String) callconv(.c) ?*const anyopaque,
    on_main_thread: *const fn (*const Plugin) callconv(.c) void,
};
pub const Process = extern struct {
    steady_time: i64 = -1,
    frames_count: u32,
    transport: ?*const Transport = null,
    audio_inputs: ?*const anyopaque = null,
    audio_outputs: ?*anyopaque = null,
    audio_inputs_count: u32 = 0,
    audio_outputs_count: u32 = 0,
    in_events: *const Input,
    out_events: *const Output,
};
pub const Input = extern struct {
    ctx: ?*anyopaque,
    size: *const fn (*const Input) callconv(.c) u32,
    get: *const fn (*const Input, u32) callconv(.c) ?*const Header,
};
pub const Output = extern struct {
    ctx: ?*anyopaque,
    push: *const fn (*const Output, *const Header) callconv(.c) bool,
};
pub const Header = extern struct {
    size: u32,
    time: u32 = 0,
    space: u16 = 0,
    kind: u16,
    flags: u32 = 0,
};
pub const Note = extern struct {
    header: Header = .{ .size = @sizeOf(Note), .kind = 0 },
    id: i32 = -1,
    port: i16 = 0,
    channel: i16 = 0,
    key: i16,
    velocity: f64 = 1,
};
pub const Midi = extern struct {
    header: Header = .{ .size = @sizeOf(Midi), .kind = 10 },
    port: u16 = 0,
    data: [3]u8,
    padding: u8 = 0,
};
pub const ParamValue = extern struct {
    header: Header = .{ .size = @sizeOf(ParamValue), .kind = 5 },
    id: u32,
    cookie: ?*anyopaque = null,
    note_id: i32 = -1,
    port: i16 = -1,
    channel: i16 = -1,
    key: i16 = -1,
    value: f64,
};
pub const Transport = extern struct {
    pub const has_tempo = 1;
    pub const has_beats = 2;
    pub const playing = 1 << 4;
    pub const looping = 1 << 6;
    pub const factor = 1 << 31;

    header: Header = .{ .size = @sizeOf(Transport), .kind = 9 },
    flags: u32 = 0,
    beats: i64 = 0,
    seconds: i64 = 0,
    tempo: f64 = 120,
    tempo_inc: f64 = 0,
    loop_start: i64 = 0,
    loop_end: i64 = 0,
    loop_start_seconds: i64 = 0,
    loop_end_seconds: i64 = 0,
    bar_start: i64 = 0,
    bar_number: i32 = 0,
    numerator: u16 = 4,
    denominator: u16 = 4,
};
pub const PortInfo = extern struct {
    id: u32,
    supported: u32,
    preferred: u32,
    name: [256]u8 = @splat(0),
};
pub const NotePorts = extern struct {
    count: *const fn (*const Plugin, bool) callconv(.c) u32,
    get: *const fn (*const Plugin, u32, bool, *PortInfo) callconv(.c) bool,
};
pub const ParamInfo = extern struct {
    id: u32,
    flags: u32,
    cookie: ?*anyopaque = null,
    name: [256]u8 = @splat(0),
    module: [1024]u8 = @splat(0),
    min: f64 = 0,
    max: f64,
    default: f64,
};
pub const Params = extern struct {
    count: *const fn (*const Plugin) callconv(.c) u32,
    get_info: *const fn (*const Plugin, u32, *ParamInfo) callconv(.c) bool,
    get_value: *const fn (*const Plugin, u32, *f64) callconv(.c) bool,
    value_to_text: *const fn (*const Plugin, u32, f64, [*]u8, u32) callconv(.c) bool,
    text_to_value: *const fn (*const Plugin, u32, String, *f64) callconv(.c) bool,
    flush: *const fn (*const Plugin, *const Input, *const Output) callconv(.c) void,
};
pub const HostParams = extern struct {
    rescan: *const fn (*const Host, u32) callconv(.c) void,
    clear: *const fn (*const Host, u32, u32) callconv(.c) void,
    request_flush: *const fn (*const Host) callconv(.c) void,
};
pub const InStream = extern struct {
    ctx: ?*anyopaque,
    read: *const fn (*const InStream, [*]u8, u64) callconv(.c) i64,
};
pub const OutStream = extern struct {
    ctx: ?*anyopaque,
    write: *const fn (*const OutStream, [*]const u8, u64) callconv(.c) i64,
};
pub const State = extern struct {
    save: *const fn (*const Plugin, *const OutStream) callconv(.c) bool,
    load: *const fn (*const Plugin, *const InStream) callconv(.c) bool,
};

pub const Gesture = extern struct {
    header: Header,
    id: u32,
};
pub const Window = extern struct {
    api: String,
    handle: ?*anyopaque,
};
pub const ResizeHints = extern struct { horizontal: bool, vertical: bool, keep_ratio: bool, ratio_w: u32, ratio_h: u32 };
pub const Gui = extern struct {
    is_api_supported: *const fn (*const Plugin, ?String, bool) callconv(.c) bool,
    get_preferred_api: *const fn (*const Plugin, *String, *bool) callconv(.c) bool,
    create: *const fn (*const Plugin, ?String, bool) callconv(.c) bool,
    destroy: *const fn (*const Plugin) callconv(.c) void,
    set_scale: *const fn (*const Plugin, f64) callconv(.c) bool,
    get_size: *const fn (*const Plugin, *u32, *u32) callconv(.c) bool,
    can_resize: *const fn (*const Plugin) callconv(.c) bool,
    get_resize_hints: *const fn (*const Plugin, *ResizeHints) callconv(.c) bool,
    adjust_size: *const fn (*const Plugin, *u32, *u32) callconv(.c) bool,
    set_size: *const fn (*const Plugin, u32, u32) callconv(.c) bool,
    set_parent: *const fn (*const Plugin, *const Window) callconv(.c) bool,
    set_transient: *const fn (*const Plugin, *const Window) callconv(.c) bool,
    suggest_title: *const fn (*const Plugin, String) callconv(.c) void,
    show: *const fn (*const Plugin) callconv(.c) bool,
    hide: *const fn (*const Plugin) callconv(.c) bool,
};

pub const HostGui = extern struct {
    resize_hints_changed: *const fn (*const Host) callconv(.c) void,
    request_resize: *const fn (*const Host, u32, u32) callconv(.c) bool,
    request_show: *const fn (*const Host) callconv(.c) bool,
    request_hide: *const fn (*const Host) callconv(.c) bool,
    closed: *const fn (*const Host, bool) callconv(.c) void,
};
pub const HostState = extern struct {
    mark_dirty: *const fn (*const Host) callconv(.c) void,
};
pub const AudioBuffer = extern struct {
    data32: ?[*][*]f32 = null,
    data64: ?[*][*]f64 = null,
    channels: u32 = 2,
    latency: u32 = 0,
    constant: u64 = 0,
};
pub const AudioInfo = extern struct {
    id: u32 = 0,
    name: [256]u8 = @splat(0),
    flags: u32 = 3,
    channels: u32 = 2,
    kind: String = "stereo",
    pair: u32 = 0xffffffff,
};
pub const AudioPorts = extern struct {
    count: *const fn (*const Plugin, bool) callconv(.c) u32,
    get: *const fn (*const Plugin, u32, bool, *AudioInfo) callconv(.c) bool,
};
