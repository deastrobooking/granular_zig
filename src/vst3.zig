//! Grain VST3. The processor and controller share a single component.
//! Host-facing functions follow Steinberg's 64-bit VST3 vtable order.
const std = @import("std");
const os = @import("builtin").os.tag;
const v = @import("vst3_abi.zig");
const audio = @import("vst3_process.zig");
const engine = @import("plugin.zig");
const controls = @import("controls.zig");
const c = @import("clap.zig");
const Screen = @import("screen.zig");
const gui = @import("cocoa.zig").gui;
const Obj = v.Object;
const Id = v.Id;
const R = v.Result;
const cid = "4B120BD62E524D33B2D461BAA99F7BC0";

comptime {
    switch (os) {
        .macos => {
            @export(&moduleStart, .{ .name = "bundleEntry" });
            @export(&moduleStop, .{ .name = "bundleExit" });
        },
        .windows => {
            @export(&moduleStop, .{ .name = "InitDll" });
            @export(&moduleStop, .{ .name = "ExitDll" });
        },
        else => {
            @export(&moduleStart, .{ .name = "ModuleEntry" });
            @export(&moduleStop, .{ .name = "ModuleExit" });
        },
    }
}
fn moduleStart(_: ?*anyopaque) callconv(.c) bool {
    return true;
}
fn moduleStop() callconv(.c) bool {
    return true;
}

// IPluginFactory2 has process lifetime. All component handles below
// delegate reference counting and FUnknown identity to one owner.
const factory_table = v.table(.{ factoryQuery, factoryRef, factoryRef, factoryInfo, classCount, classInfo, create, classInfo2 });
var factory = Obj{ .vt = &factory_table };
pub export fn GetPluginFactory() callconv(.c) *Obj {
    return &factory;
}
fn factoryRef(_: *Obj) callconv(.c) u32 {
    return 1;
}
fn factoryQuery(_: *Obj, iid: *const Id, out: *?*Obj) callconv(.c) R {
    out.* = null;
    if (!v.matches(iid, v.unknown) and !v.matches(iid, v.factory) and !v.matches(iid, v.factory2)) return v.unsupported;
    out.* = &factory;
    return v.ok;
}
fn factoryInfo(_: *Obj, info: *v.FactoryInfo) callconv(.c) R {
    info.* = std.mem.zeroes(v.FactoryInfo);
    v.ascii(&info.vendor, std.mem.span(engine.descriptor.vendor));
    return v.ok;
}
fn classCount(_: *Obj) callconv(.c) i32 {
    return 1;
}
fn classInfo(_: *Obj, i: i32, info: *v.ClassInfo) callconv(.c) R {
    if (i != 0) return v.invalid;
    info.* = .{ .cid = comptime v.id(cid) };
    v.ascii(&info.category, "Audio Module Class");
    v.ascii(&info.name, std.mem.span(engine.descriptor.name));
    return v.ok;
}
fn classInfo2(obj: *Obj, i: i32, info: *v.ClassInfo2) callconv(.c) R {
    if (classInfo(obj, i, &info.basic) != v.ok) return v.invalid;
    info.flags = 0;
    v.ascii(&info.categories, "Instrument|Synth");
    v.ascii(&info.vendor, std.mem.span(engine.descriptor.vendor));
    v.ascii(&info.version, std.mem.span(engine.descriptor.version));
    v.ascii(&info.sdk, "VST 3.8.1");
    return v.ok;
}

const Handle = struct {
    obj: Obj,
    owner: *Instance,
    fn init(owner: *Instance, vt: [*]const v.Ptr) Handle {
        return .{ .obj = .{ .vt = vt }, .owner = owner };
    }
};
const Instance = struct {
    component: Handle,
    controller: Handle,
    processor: Handle,
    requirements: Handle,
    midi: Handle,
    refs: std.atomic.Value(u32) = .init(1),
    host: c.Host,
    plugin: *const c.Plugin = undefined,
    handler: ?*Obj = null,
    view: ?*View = null,
    initialized: bool = false,
    events_active: bool = true,
    max_frames: i32 = 0,
    loading: bool = false,
    fn get(obj: *Obj) *Instance {
        const iface: *Handle = @fieldParentPtr("obj", obj);
        return iface.owner;
    }
    fn fromHost(host: *const c.Host) *Instance {
        return @ptrCast(@alignCast(host.data.?));
    }
    fn clearHandler(self: *Instance) void {
        const old = self.handler;
        self.handler = null;
        if (old) |handler| handler.release();
    }
};
fn create(_: *Obj, cls: *const Id, iid: *const Id, out: *?*Obj) callconv(.c) R {
    out.* = null;
    if (!v.matches(cls, cid)) return v.unsupported;
    const inst = std.heap.page_allocator.create(Instance) catch return v.no;
    inst.* = .{
        .component = .init(inst, &component_table),
        .processor = .init(inst, &processor_table),
        .controller = .init(inst, &controller_table),
        .midi = .init(inst, &midi_table),
        .requirements = .init(inst, &requirements_table),
        .host = .{ .name = "VST3", .vendor = "", .url = "", .host_version = "", .data = inst, .get_extension = extension, .request_restart = ignore, .request_process = flush, .request_callback = ignore },
    };
    inst.plugin = engine.createEngine(&inst.host) orelse {
        std.heap.page_allocator.destroy(inst);
        return v.no;
    };
    const result = query(&inst.component.obj, iid, out);
    _ = release(&inst.component.obj);
    return result;
}
fn query(obj: *Obj, iid: *const Id, out: *?*Obj) callconv(.c) R {
    const inst = Instance.get(obj);
    out.* = null;
    if (v.matches(iid, v.unknown) or v.matches(iid, v.base) or v.matches(iid, v.component)) {
        out.* = &inst.component.obj;
    } else if (v.matches(iid, v.processor)) {
        out.* = &inst.processor.obj;
    } else if (v.matches(iid, v.controller)) {
        out.* = &inst.controller.obj;
    } else if (v.matches(iid, v.midi_mapping)) {
        out.* = &inst.midi.obj;
    } else if (v.matches(iid, v.requirements)) {
        out.* = &inst.requirements.obj;
    } else return v.unsupported;
    _ = retain(obj);
    return v.ok;
}
fn retain(obj: *Obj) callconv(.c) u32 {
    return Instance.get(obj).refs.fetchAdd(1, .monotonic) + 1;
}
fn release(obj: *Obj) callconv(.c) u32 {
    const inst = Instance.get(obj);
    const left = inst.refs.fetchSub(1, .acq_rel) - 1;
    if (left == 0) {
        inst.clearHandler();
        inst.plugin.destroy(inst.plugin);
        std.heap.page_allocator.destroy(inst);
    }
    return left;
}
fn initialize(obj: *Obj, _: ?*Obj) callconv(.c) R {
    const inst = Instance.get(obj);
    if (inst.initialized) return v.no;
    inst.initialized = true;
    return v.ok;
}
fn terminate(obj: *Obj) callconv(.c) R {
    const inst = Instance.get(obj);
    inst.clearHandler();
    inst.initialized = false;
    return v.ok;
}

const component_table = v.table(.{ query, retain, release, initialize, terminate, controllerId, ioMode, busCount, busInfo, routing, activateBus, setActive, setState, getState });
fn controllerId(_: *Obj, _: *Id) callconv(.c) R {
    return v.no;
}
fn ioMode(_: *Obj, _: i32) callconv(.c) R {
    return v.ok;
}
fn busCount(_: *Obj, media: i32, dir: i32) callconv(.c) i32 {
    return switch (media) {
        0 => @intFromBool(dir == 1), // stereo audio output
        1 => @intFromBool(dir == 0), // MIDI input
        else => 0,
    };
}
fn busInfo(obj: *Obj, media: i32, dir: i32, index: i32, info: *v.BusInfo) callconv(.c) R {
    if (index != 0 or busCount(obj, media, dir) == 0) return v.invalid;
    info.* = .{ .media = media, .direction = dir, .channels = if (media == 0) 2 else 16 };
    v.wide(&info.name, if (media == 0) "Stereo" else "MIDI In");
    return v.ok;
}
fn routing(_: *Obj, _: ?*anyopaque, _: ?*anyopaque) callconv(.c) R {
    return v.no;
}
fn activateBus(obj: *Obj, media: i32, dir: i32, index: i32, on: u8) callconv(.c) R {
    if (index != 0 or busCount(obj, media, dir) == 0) return v.invalid;
    if (media == 1 and dir == 0) {
        const inst = Instance.get(obj);
        inst.events_active = on != 0;
    }
    return v.ok;
}
fn setActive(obj: *Obj, on: u8) callconv(.c) R {
    const p = Instance.get(obj).plugin;
    if (on == 0) {
        p.deactivate(p);
    }
    return v.ok;
}
fn read(in: *const c.InStream, dest: [*]u8, n: u64) callconv(.c) i64 {
    const stream: *Obj = @ptrCast(@alignCast(in.ctx.?));
    var count: i32 = 0;
    const result = stream.call(3, fn (*Obj, [*]u8, i32, *i32) callconv(.c) R)(stream, dest, @intCast(n), &count);
    // IBStream can report a short read with kResultFalse.
    return if (result == v.ok or result == v.no) count else -1;
}
fn write(out: *const c.OutStream, src: [*]const u8, n: u64) callconv(.c) i64 {
    const stream: *Obj = @ptrCast(@alignCast(out.ctx.?));
    var count: i32 = 0;
    if (stream.call(4, fn (*Obj, [*]const u8, i32, *i32) callconv(.c) R)(stream, src, @intCast(n), &count) != v.ok) return -1;
    return count;
}
fn setState(obj: *Obj, stream: ?*Obj) callconv(.c) R {
    const inst = Instance.get(obj);
    inst.loading = true;
    defer inst.loading = false;
    return if (engine.load(inst.plugin, &.{ .ctx = stream orelse return v.invalid, .read = read })) v.ok else v.no;
}
fn getState(obj: *Obj, stream: ?*Obj) callconv(.c) R {
    return if (engine.save(Instance.get(obj).plugin, &.{ .ctx = stream orelse return v.invalid, .write = write })) v.ok else v.no;
}

const processor_table = v.table(.{ query, retain, release, setBuses, getBus, canProcess, zero, setup, setProcessing, process, tail });
const requirements_table = v.table(.{ query, retain, release, requirements });
fn requirements(_: *Obj) callconv(.c) u32 {
    return (1 << 2) | (1 << 4) | (1 << 6) | (1 << 10); // project beats, cycle, tempo, playing
}
fn setBuses(_: *Obj, _: ?[*]u64, ni: i32, outputs: ?[*]u64, na: i32) callconv(.c) R {
    return if (ni == 0 and na == 1 and outputs != null and outputs.?[0] == 3) v.ok else v.no;
}
fn getBus(_: *Obj, dir: i32, index: i32, arr: *u64) callconv(.c) R {
    if (dir != 1 or index != 0) return v.invalid;
    arr.* = 3;
    return v.ok;
}
fn canProcess(_: *Obj, precision: i32) callconv(.c) R {
    return if (precision == 0 or precision == 1) v.ok else v.no;
}
fn tail(_: *Obj) callconv(.c) u32 {
    return 0xffffffff;
}
fn zero(_: *Obj) callconv(.c) u32 {
    return 0;
}
fn setup(obj: *Obj, s: *const v.Setup) callconv(.c) R {
    if (canProcess(obj, s.precision) != v.ok or s.max_frames < 1) return v.invalid;
    const inst = Instance.get(obj);
    if (!inst.plugin.activate(inst.plugin, s.rate, 1, @intCast(s.max_frames))) return v.no;
    inst.max_frames = s.max_frames;
    return v.ok;
}
fn setProcessing(obj: *Obj, on: u8) callconv(.c) R {
    const p = Instance.get(obj).plugin;
    if (on == 0) p.stop_processing(p);
    return v.ok;
}
fn process(obj: *Obj, data: *v.Process) callconv(.c) R {
    const inst = Instance.get(obj);
    if (data.frames > inst.max_frames) return v.invalid;
    return audio.run(inst.plugin, data, inst.events_active);
}

// The component owns the complete project. There is no second controller
// state blob or second processor to synchronize.
const controller_table = v.table(.{ query, retain, release, initialize, terminate, componentState, noControllerState, noControllerState, parameterCount, parameterInfo, parameterText, parameterValue, toPlain, toNormalized, getNormalized, setNormalized, setHandler, createView });
fn componentState(_: *Obj, _: ?*Obj) callconv(.c) R {
    return v.ok;
}
fn noControllerState(_: *Obj, _: ?*Obj) callconv(.c) R {
    return v.not_implemented;
}
// VST3 hosts deliver MIDI controllers through parameter queues. These
// momentary messages have no persistent or automatable instrument value.
const midi_table = v.table(.{ query, retain, release, mapping });
fn mapping(_: *Obj, bus: i32, channel: i16, cc: i16, out: *u32) callconv(.c) R {
    if (bus != 0 or channel < 0 or channel > 15 or (cc != 120 and cc != 123)) return v.no;
    out.* = audio.panic_base + @as(u32, @intCast(channel)) + @as(u32, if (cc == 120) 16 else 0);
    return v.ok;
}
fn parameterCount(_: *Obj) callconv(.c) i32 {
    return controls.specs.len + 32;
}
fn parameterInfo(_: *Obj, index: i32, info: *v.Parameter) callconv(.c) R {
    if (index < 0 or index >= controls.specs.len + 32) return v.invalid;
    if (index >= controls.specs.len) {
        const slot: u32 = @intCast(index - @as(i32, controls.specs.len));
        info.* = .{ .id = audio.panic_base + slot, .steps = 0, .initial = 0, .flags = 18 };
        var buf: [32]u8 = undefined;
        const name = std.fmt.bufPrint(&buf, "All {s} Off {d}", .{ if (slot < 16) @as([]const u8, "Notes") else "Sounds", 1 + slot % 16 }) catch unreachable;
        v.wide(&info.title, name);
        v.wide(&info.short, name);
        return v.ok;
    }
    const id: u32 = @intCast(index);
    const spec = controls.specs[id];
    info.* = .{ .id = id, .steps = spec.max - spec.min, .initial = audio.normalized(id, @floatFromInt(spec.initial)) };
    if (spec.labels != null) info.flags |= 8;
    if (id == @backingInt(controls.Id.bypass)) info.flags |= 1 << 16;
    v.wide(&info.title, spec.name);
    v.wide(&info.short, spec.name);
    return v.ok;
}
fn parameterText(obj: *Obj, id: u32, value: f64, out: *v.Wide) callconv(.c) R {
    if (!std.math.isFinite(value)) return v.invalid;
    var buf: [128]u8 = undefined;
    if (audio.isPanic(id)) {
        v.wide(out, "0");
        return v.ok;
    }
    if (!controls.format(Instance.get(obj).plugin, id, audio.plain(id, value), &buf, buf.len)) return v.invalid;
    v.wide(out, std.mem.sliceTo(&buf, 0));
    return v.ok;
}
fn parameterValue(obj: *Obj, id: u32, text: [*:0]const u16, out: *f64) callconv(.c) R {
    var buf: [128:0]u8 = undefined;
    for (0..buf.len) |i| {
        if (text[i] > 127) return v.no;
        buf[i] = @intCast(text[i]);
        if (buf[i] == 0) {
            var plain: f64 = 0;
            if (!controls.parse(Instance.get(obj).plugin, id, &buf, &plain)) return v.no;
            out.* = audio.normalized(id, plain);
            return v.ok;
        }
    }
    return v.no;
}
fn toPlain(_: *Obj, id: u32, value: f64) callconv(.c) f64 {
    return audio.plain(id, value);
}
fn toNormalized(_: *Obj, id: u32, value: f64) callconv(.c) f64 {
    return audio.normalized(id, value);
}
fn getNormalized(obj: *Obj, id: u32) callconv(.c) f64 {
    if (id >= controls.specs.len) return 0;
    return audio.normalized(id, @floatFromInt(engine.instance(Instance.get(obj).plugin).get(id)));
}
fn setNormalized(obj: *Obj, id: u32, value: f64) callconv(.c) R {
    if (audio.isPanic(id)) return v.ok;
    if (id >= controls.specs.len or !std.math.isFinite(value)) return v.invalid;
    const event = c.ParamValue{ .id = id, .value = audio.plain(id, value) };
    engine.instance(Instance.get(obj).plugin).put(id, event.value);
    return v.ok;
}
fn setHandler(obj: *Obj, handler: ?*Obj) callconv(.c) R {
    const inst = Instance.get(obj);
    if (handler) |h| h.retain();
    inst.clearHandler();
    inst.handler = handler;
    return v.ok;
}

// Editor gestures must reach IComponentHandler synchronously on the UI
// thread. VST3 processing never consumes the editor queue.
fn ignore(_: *const c.Host) callconv(.c) void {}
fn ignoreClear(_: *const c.Host, _: u32, _: u32) callconv(.c) void {}
const params = c.HostParams{ .request_flush = flush, .rescan = rescan, .clear = ignoreClear };
const state = c.HostState{ .mark_dirty = dirty };
const host_gui = c.HostGui{ .resize_hints_changed = ignore, .request_resize = requestResize, .request_show = refuse, .request_hide = refuse, .closed = ignoreClosed };
fn refuse(_: *const c.Host) callconv(.c) bool {
    return false;
}
fn ignoreClosed(_: *const c.Host, _: bool) callconv(.c) void {}
fn requestResize(host: *const c.Host, w: u32, h: u32) callconv(.c) bool {
    const view = Instance.fromHost(host).view orelse return false;
    const frame_obj = view.frame orelse return false;
    // The host answers with onSize, usually before this returns.
    const rect = v.Rect{ .right = @intCast(w), .bottom = @intCast(h) };
    return frame_obj.call(3, fn (*Obj, *Obj, *const v.Rect) callconv(.c) R)(frame_obj, &view.obj, &rect) == v.ok;
}
fn extension(_: *const c.Host, name: c.String) callconv(.c) ?*const anyopaque {
    if (std.mem.eql(u8, std.mem.span(name), "clap.params")) return &params;
    if (std.mem.eql(u8, std.mem.span(name), "clap.state")) return &state;
    if (std.mem.eql(u8, std.mem.span(name), "clap.gui")) return &host_gui;
    return null;
}
fn rescan(host: *const c.Host, _: u32) callconv(.c) void {
    const inst = Instance.fromHost(host);
    if (inst.loading) return;
    const h = inst.handler orelse return;
    _ = h.call(6, fn (*Obj, i32) callconv(.c) R)(h, 1 << 2);
}
fn dirty(host: *const c.Host) callconv(.c) void {
    const h = Instance.fromHost(host).handler orelse return;
    const more = h.query(v.handler2) orelse return;
    defer more.release();
    _ = more.call(3, fn (*Obj, u8) callconv(.c) R)(more, 1);
}
fn gesture(out: *const c.Output, event: *const c.Header) callconv(.c) bool {
    const inst: *Instance = @ptrCast(@alignCast(out.ctx.?));
    const h = inst.handler orelse return true;
    switch (event.kind) {
        7, 8 => {
            const e: *const c.Gesture = @ptrCast(@alignCast(event));
            const Fn = fn (*Obj, u32) callconv(.c) R;
            const method = if (event.kind == 7) h.call(3, Fn) else h.call(5, Fn);
            _ = method(h, e.id);
        },
        5 => {
            const e: *const c.ParamValue = @ptrCast(@alignCast(event));
            _ = h.call(4, fn (*Obj, u32, f64) callconv(.c) R)(h, e.id, audio.normalized(e.id, e.value));
        },
        else => {},
    }
    return true;
}
fn flush(host: *const c.Host) callconv(.c) void {
    const inst = Instance.fromHost(host);
    engine.instance(inst.plugin).changes.send(&.{ .ctx = inst, .push = gesture });
}

const View = struct {
    obj: Obj = .{ .vt = &view_table },
    refs: std.atomic.Value(u32) = .init(1),
    owner: *Instance,
    mounted: bool = false,
    frame: ?*Obj = null,
    fn get(obj: *Obj) *View {
        return @fieldParentPtr("obj", obj);
    }
};
const view_table = v.table(.{ viewQuery, viewRetain, viewRelease, supports, attach, remove, wheel, key, key, getSize, onSize, focus, setFrame, canResize, constrain });
fn createView(obj: *Obj, name: ?v.String) callconv(.c) ?*Obj {
    if (os != .macos or !std.mem.eql(u8, std.mem.span(name orelse return null), "editor")) return null;
    const view = std.heap.page_allocator.create(View) catch return null;
    view.* = .{ .owner = Instance.get(obj) };
    _ = retain(obj);
    return &view.obj;
}
fn viewQuery(obj: *Obj, iid: *const Id, out: *?*Obj) callconv(.c) R {
    out.* = null;
    if (!v.matches(iid, v.unknown) and !v.matches(iid, v.view)) return v.unsupported;
    out.* = obj;
    _ = viewRetain(obj);
    return v.ok;
}
fn viewRetain(obj: *Obj) callconv(.c) u32 {
    return View.get(obj).refs.fetchAdd(1, .monotonic) + 1;
}
fn viewRelease(obj: *Obj) callconv(.c) u32 {
    const view = View.get(obj);
    const left = view.refs.fetchSub(1, .acq_rel) - 1;
    if (left == 0) {
        _ = remove(obj);
        if (view.frame) |old| old.release();
        _ = release(&view.owner.component.obj);
        std.heap.page_allocator.destroy(view);
    }
    return left;
}
fn supports(_: *Obj, kind: ?v.String) callconv(.c) R {
    return if (os == .macos and std.mem.eql(u8, std.mem.span(kind orelse return v.no), "NSView")) v.ok else v.no;
}
fn attach(obj: *Obj, parent: ?*anyopaque, kind: ?v.String) callconv(.c) R {
    if (os != .macos or parent == null or supports(obj, kind) != v.ok) return v.no;
    const view = View.get(obj);
    const p = view.owner.plugin;
    if (view.mounted or !gui.create(p, "cocoa", false)) return v.no;
    if (!gui.set_parent(p, &.{ .api = "cocoa", .handle = parent }) or !gui.show(p)) {
        gui.destroy(p);
        return v.no;
    }
    view.mounted = true;
    view.owner.view = view;
    return v.ok;
}
fn remove(obj: *Obj) callconv(.c) R {
    const view = View.get(obj);
    if (os == .macos and view.mounted) gui.destroy(view.owner.plugin);
    view.mounted = false;
    if (view.owner.view == view) view.owner.view = null;
    return v.ok;
}
fn wheel(_: *Obj, _: f32) callconv(.c) R {
    return v.no;
}
fn key(_: *Obj, _: u16, _: i16, _: i16) callconv(.c) R {
    return v.no;
}
fn getSize(obj: *Obj, rect: *v.Rect) callconv(.c) R {
    var w: u32 = Screen.width;
    var h: u32 = Screen.height;
    if (os == .macos) _ = gui.get_size(View.get(obj).owner.plugin, &w, &h);
    rect.* = .{ .right = @intCast(w), .bottom = @intCast(h) };
    return v.ok;
}
fn constrain(obj: *Obj, rect: *v.Rect) callconv(.c) R {
    if (os != .macos or rect.right <= rect.left) return v.no;
    var w: u32 = @intCast(rect.right - rect.left);
    var h: u32 = 0;
    _ = gui.adjust_size(View.get(obj).owner.plugin, &w, &h);
    rect.right = rect.left + @as(i32, @intCast(w));
    rect.bottom = rect.top + @as(i32, @intCast(h));
    return v.ok;
}
fn onSize(obj: *Obj, rect: *const v.Rect) callconv(.c) R {
    const view = View.get(obj);
    const w = rect.right -| rect.left;
    const h = rect.bottom -| rect.top;
    if (os != .macos or w <= 0 or h <= 0) return v.no;
    if (!view.mounted) return v.ok;
    return if (gui.set_size(view.owner.plugin, @intCast(w), @intCast(h))) v.ok else v.no;
}
fn focus(_: *Obj, _: u8) callconv(.c) R {
    return v.ok;
}
fn setFrame(obj: *Obj, next: ?*Obj) callconv(.c) R {
    const view = View.get(obj);
    if (next) |f| f.retain();
    if (view.frame) |old| old.release();
    view.frame = next;
    return v.ok;
}
fn canResize(_: *Obj) callconv(.c) R {
    return if (os == .macos) v.ok else v.no;
}

test {
    _ = @import("vst3_test.zig");
}
