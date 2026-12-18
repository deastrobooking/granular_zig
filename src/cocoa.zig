//! Embedded Cocoa view with a fixed aspect ratio. The OS owns event delivery and compositing.
//! Only the main thread creates, updates or releases AppKit objects.
const std = @import("std");
const c = @import("clap.zig");
const instance = @import("plugin.zig").instance;
const Editor = @import("editor.zig");
const Screen = @import("screen.zig");
const Obj = *anyopaque;
const Point = extern struct { x: f64, y: f64 };
const Size = extern struct { w: f64, h: f64 };
const Frame = extern struct { origin: Point, size: Size };
const ratio = @as(f64, Screen.height) / Screen.width;
const min_width = 840;
const max_width = 2240;
fn fit(width: f64) Size {
    const w = std.math.clamp(@round(width), min_width, max_width);
    return .{ .w = w, .h = @round(w * ratio) };
}

extern fn objc_getClass(name: c.String) Obj;
extern fn sel_registerName(name: c.String) Obj;
extern fn objc_msgSend() void;
extern fn objc_allocateClassPair(base: Obj, name: c.String, extra: usize) ?Obj;
extern fn objc_registerClassPair(cls: Obj) void;
extern fn objc_disposeClassPair(cls: Obj) void;
extern fn class_addMethod(cls: Obj, sel: Obj, imp: *const anyopaque, encoding: c.String) bool;
extern fn objc_setAssociatedObject(obj: Obj, key: *const anyopaque, value: ?Obj, policy: usize) void;
extern fn objc_getAssociatedObject(obj: Obj, key: *const anyopaque) ?Obj;
extern fn CGColorSpaceCreateDeviceRGB() ?Obj;
extern fn CGColorSpaceRelease(space: Obj) void;
extern fn CGBitmapContextCreate(data: Obj, w: usize, h: usize, bits: usize, stride: usize, space: Obj, info: u32) ?Obj;
extern fn CGContextRelease(ctx: Obj) void;
extern fn CGBitmapContextCreateImage(ctx: Obj) ?Obj;
extern fn CGImageRelease(image: Obj) void;

const sel = sel_registerName;
fn object(obj: Obj, name: c.String) Obj {
    const call: *const fn (Obj, Obj) callconv(.c) Obj = @ptrCast(&objc_msgSend);
    return call(obj, sel(name));
}
fn send(obj: Obj, name: c.String) void {
    const call: *const fn (Obj, Obj) callconv(.c) void = @ptrCast(&objc_msgSend);
    call(obj, sel(name));
}
fn maybe(obj: Obj, name: c.String) ?Obj {
    const call: *const fn (Obj, Obj) callconv(.c) ?Obj = @ptrCast(&objc_msgSend);
    return call(obj, sel(name));
}
fn set(obj: Obj, name: c.String, value: ?Obj) void {
    const call: *const fn (Obj, Obj, ?Obj) callconv(.c) void = @ptrCast(&objc_msgSend);
    call(obj, sel(name), value);
}
fn hidden(obj: Obj, value: bool) void {
    const call: *const fn (Obj, Obj, bool) callconv(.c) void = @ptrCast(&objc_msgSend);
    call(obj, sel("setHidden:"), value);
}

// The runtime shares its class namespace across all plugins in a host.
var view_class: ?Obj = null;
fn viewClass() ?Obj {
    if (view_class) |class| return class;
    var buf: [96]u8 = undefined;
    var suffix: u32 = 0;
    while (suffix < 1024) : (suffix += 1) {
        const name = std.fmt.bufPrintSentinel(&buf, "GrainView_{x}_{d}", .{ @intFromPtr(&view_class), suffix }, 0) catch unreachable;
        const class = objc_allocateClassPair(objc_getClass("NSImageView"), name, 0) orelse continue;
        inline for (.{ .{ "mouseDown:", &down }, .{ "mouseDragged:", &drag }, .{ "mouseUp:", &up }, .{ "rightMouseDown:", &rightDown }, .{ "rightMouseDragged:", &drag }, .{ "rightMouseUp:", &up }, .{ "grainTick:", &tick }, .{ "scrollWheel:", &scrollWheel }, .{ "keyDown:", &keyDown }, .{ "keyUp:", &keyUp } }) |pair| {
            if (!class_addMethod(class, sel(pair[0]), @ptrCast(pair[1]), "v@:@")) {
                objc_disposeClassPair(class);
                return null;
            }
        }
        // Drawing scales the surface. The first click in an inactive window
        // should already reach a control.
        if (!class_addMethod(class, sel("drawRect:"), @ptrCast(&drawRect), "v@:{CGRect={CGPoint=dd}{CGSize=dd}}") or
            !class_addMethod(class, sel("acceptsFirstResponder"), @ptrCast(&acceptFocus), "B@:") or
            !class_addMethod(class, sel("resignFirstResponder"), @ptrCast(&resignFocus), "B@:") or
            !class_addMethod(class, sel("draggingEntered:"), @ptrCast(&dragEnter), "Q@:@") or
            !class_addMethod(class, sel("performDragOperation:"), @ptrCast(&drop), "B@:@") or
            !class_addMethod(class, sel("acceptsFirstMouse:"), @ptrCast(&firstMouse), "B@:@"))
        {
            objc_disposeClassPair(class);
            return null;
        }
        objc_registerClassPair(class);
        view_class = class;
        return class;
    }
    return null;
}

fn firstMouse(_: Obj, _: Obj, _: ?Obj) callconv(.c) bool {
    return true;
}
fn drawRect(obj: Obj, _: Obj, _: Frame) callconv(.c) void {
    const v = View.from(obj) orelse return;
    const image = maybe(obj, "image") orelse return;
    const context = maybe(objc_getClass("NSGraphicsContext"), "currentContext") orelse return;
    const factor: *const fn (Obj, Obj) callconv(.c) f64 = @ptrCast(&objc_msgSend);
    const backing = if (maybe(obj, "window")) |window| factor(window, sel("backingScaleFactor")) else 1;
    // Whole pixel multiples stay crisp. Other sizes need smoothing to keep
    // every stroke of the font the same weight.
    const pixels = v.size.w * backing / Screen.columns;
    const interpolate: *const fn (Obj, Obj, usize) callconv(.c) void = @ptrCast(&objc_msgSend);
    interpolate(context, sel("setImageInterpolation:"), if (pixels >= 1 and pixels == @round(pixels)) 1 else 3);
    const draw: *const fn (Obj, Obj, Frame) callconv(.c) void = @ptrCast(&objc_msgSend);
    draw(image, sel("drawInRect:"), .{ .origin = .{ .x = 0, .y = 0 }, .size = v.size });
}

pub const View = struct {
    plugin: *const c.Plugin,
    image_view: Obj,
    timer: ?Obj = null,
    editor: Editor = .{},
    size: Size = fit(Screen.width),
    wheel: f64 = 0,
    fn resized(self: *View, s: Size) void {
        self.size = s;
        const frame: *const fn (Obj, Obj, Size) callconv(.c) void = @ptrCast(&objc_msgSend);
        frame(self.image_view, sel("setFrameSize:"), s);
        const display: *const fn (Obj, Obj, bool) callconv(.c) void = @ptrCast(&objc_msgSend);
        display(self.image_view, sel("setNeedsDisplay:"), true);
    }
    fn from(obj: Obj) ?*View {
        return @ptrCast(@alignCast(objc_getAssociatedObject(obj, @ptrCast(&view_class)) orelse return null));
    }

    fn paint(self: *View) void {
        self.editor.draw(instance(self.plugin));
        if (self.editor.screen.pixels.len == 0) return;
        const rgb = CGColorSpaceCreateDeviceRGB() orelse return;
        defer CGColorSpaceRelease(rgb);
        // kCGBitmapByteOrder32Little | kCGImageAlphaNoneSkipFirst
        const ctx = CGBitmapContextCreate(self.editor.screen.pixels.ptr, Screen.columns, Screen.rows, 8, Screen.columns * 4, rgb, 0x2006) orelse return;
        defer CGContextRelease(ctx);
        const cg = CGBitmapContextCreateImage(ctx) orelse return;
        defer CGImageRelease(cg);
        const size = Size{ .w = Screen.width, .h = Screen.height };
        const init: *const fn (Obj, Obj, Obj, Size) callconv(.c) ?Obj = @ptrCast(&objc_msgSend);
        const image = init(object(objc_getClass("NSImage"), "alloc"), sel("initWithCGImage:size:"), cg, size) orelse return;
        defer send(image, "release");
        set(self.image_view, "setImage:", image);
    }
    fn pause(self: *View) void {
        if (self.timer) |timer| {
            send(timer, "invalidate");
            send(timer, "release");
            self.timer = null;
        }

        self.editor.finish(instance(self.plugin));
        hidden(self.image_view, true);
    }
};

fn location(obj: Obj, event: Obj) Point {
    const get: *const fn (Obj, Obj) callconv(.c) Point = @ptrCast(&objc_msgSend);
    return surface(obj, get(event, sel("locationInWindow")));
}
/// Window coordinates to surface points, whatever the size of the view.
fn surface(obj: Obj, at: Point) Point {
    const size = (View.from(obj) orelse unreachable).size;
    const convert: *const fn (Obj, Obj, Point, ?Obj) callconv(.c) Point = @ptrCast(&objc_msgSend);
    var pt = convert(obj, sel("convertPoint:fromView:"), at, null);
    const flipped: *const fn (Obj, Obj) callconv(.c) bool = @ptrCast(&objc_msgSend);
    if (!flipped(obj, sel("isFlipped"))) pt.y = size.h - pt.y;
    const scaling = Screen.width / size.w;
    return .{ .x = @floor(pt.x * scaling), .y = @floor(pt.y * scaling) };
}
extern const NSPasteboardTypeFileURL: Obj;
fn dragEnter(_: Obj, _: Obj, _: Obj) callconv(.c) usize {
    return 1;
}
fn drop(obj: Obj, _: Obj, sender: Obj) callconv(.c) bool {
    const v = View.from(obj) orelse return false;
    const read: *const fn (Obj, Obj, Obj) callconv(.c) ?Obj = @ptrCast(&objc_msgSend);
    const string = read(object(sender, "draggingPasteboard"), sel("stringForType:"), NSPasteboardTypeFileURL) orelse return false;
    const url = read(objc_getClass("NSURL"), sel("URLWithString:"), string) orelse return false;
    const isFile: *const fn (Obj, Obj) callconv(.c) bool = @ptrCast(&objc_msgSend);
    if (!isFile(url, sel("isFileURL"))) return false;
    const get: *const fn (Obj, Obj) callconv(.c) Point = @ptrCast(&objc_msgSend);
    const convert: *const fn (Obj, Obj, Point, ?Obj) callconv(.c) Point = @ptrCast(&objc_msgSend);
    const flipped: *const fn (Obj, Obj) callconv(.c) bool = @ptrCast(&objc_msgSend);
    const pt = convert(obj, sel("convertPoint:fromView:"), get(sender, sel("draggingLocation")), null);
    const x = pt.x * Screen.width / v.size.w;
    const y = (if (flipped(obj, sel("isFlipped"))) pt.y else v.size.h - pt.y) * Screen.height / v.size.h;
    const pad = if (v.editor.tab == 1) Editor.padAt(@intFromFloat(x), @intFromFloat(y)) else null;
    return stage(v, url, pad orelse 16);
}
fn stage(v: *View, url: Obj, i: usize) bool {
    const sample = decode(url, i == 16) catch {
        v.editor.say("couldn't read that file · try WAV, AIFF or MP3", .{});
        return false;
    };
    if (v.editor.pending) |old| old.release();
    v.editor.rename = null;
    v.editor.pending = sample;
    v.editor.destination = i;
    v.paint();
    return true;
}
fn down(obj: Obj, _: Obj, event: Obj) callconv(.c) void {
    click(obj, event, false);
}
fn rightDown(obj: Obj, _: Obj, event: Obj) callconv(.c) void {
    click(obj, event, true);
}
fn click(obj: Obj, event: Obj, right: bool) void {
    const v = View.from(obj) orelse return;
    const pt = location(obj, event);
    // Control-click is the other button on a trackpad.
    const flags: *const fn (Obj, Obj) callconv(.c) usize = @ptrCast(&objc_msgSend);

    const focus: *const fn (Obj, Obj, Obj) callconv(.c) bool = @ptrCast(&objc_msgSend);
    if (maybe(obj, "window")) |win| _ = focus(win, sel("makeFirstResponder:"), obj);
    const mods = flags(event, sel("modifierFlags"));
    const clicks: *const fn (Obj, Obj) callconv(.c) isize = @ptrCast(&objc_msgSend);
    v.editor.shift = mods & 0x20000 != 0;
    v.editor.double = clicks(event, sel("clickCount")) == 2;
    v.editor.press(instance(v.plugin), @intFromFloat(pt.x), @intFromFloat(pt.y), right or mods & 0x40000 != 0);
    clipboard(v);
    if (v.editor.open) |i| {
        v.editor.open = null;
        const panel = object(objc_getClass("NSOpenPanel"), "openPanel");
        const run: *const fn (Obj, Obj) callconv(.c) isize = @ptrCast(&objc_msgSend);
        if (run(panel, sel("runModal")) == 1) {
            const url = object(panel, "URL");
            const current = View.from(obj) orelse return;
            _ = stage(current, url, i);
        }
    }
    if (View.from(obj)) |cur| cur.paint();
}
extern const NSPasteboardTypeString: Obj;
/// Share codes travel through the system clipboard.
fn clipboard(v: *View) void {
    const kind = v.editor.clip;
    v.editor.clip = .none;
    if (kind == .none) return;
    const p = instance(v.plugin);
    const board = object(objc_getClass("NSPasteboard"), "generalPasteboard");
    if (kind == .paste) {
        const read: *const fn (Obj, Obj, Obj) callconv(.c) ?Obj = @ptrCast(&objc_msgSend);
        const string = read(board, sel("stringForType:"), NSPasteboardTypeString) orelse return v.editor.say("the clipboard has no text", .{});
        const chars: *const fn (Obj, Obj) callconv(.c) ?c.String = @ptrCast(&objc_msgSend);
        const text = chars(string, sel("UTF8String")) orelse return v.editor.say("the clipboard has no text", .{});
        return v.editor.paste(p, std.mem.span(text));
    }
    var buf: [share.max + 1]u8 = undefined;
    const code = if (kind == .copy) share.setup(p, buf[0..share.max]) else share.slots(p, buf[0..share.max]);
    if (code.len == 0) return v.editor.say("no saved slots yet · press save, then click a slot", .{});
    buf[code.len] = 0;
    const make: *const fn (Obj, Obj, [*]const u8) callconv(.c) ?Obj = @ptrCast(&objc_msgSend);
    const string = make(objc_getClass("NSString"), sel("stringWithUTF8String:"), &buf) orelse return;
    const clear: *const fn (Obj, Obj) callconv(.c) isize = @ptrCast(&objc_msgSend);
    _ = clear(board, sel("clearContents"));
    const put: *const fn (Obj, Obj, Obj, Obj) callconv(.c) bool = @ptrCast(&objc_msgSend);
    if (!put(board, sel("setString:forType:"), string, NSPasteboardTypeString)) return v.editor.say("the clipboard refused the code", .{});
    v.editor.say("{s} copied as a code · recordings are not included", .{if (kind == .copy) @as([]const u8, "this setup") else "every saved slot"});
}
fn scrollWheel(obj: Obj, _: Obj, event: Obj) callconv(.c) void {
    const v = View.from(obj) orelse return;
    const number: *const fn (Obj, Obj) callconv(.c) f64 = @ptrCast(&objc_msgSend);
    const flag: *const fn (Obj, Obj) callconv(.c) bool = @ptrCast(&objc_msgSend);
    const flags: *const fn (Obj, Obj) callconv(.c) usize = @ptrCast(&objc_msgSend);
    const mods = flags(event, sel("modifierFlags"));
    // Coasting after the fingers lift would overshoot the value.
    const coasting: *const fn (Obj, Obj) callconv(.c) usize = @ptrCast(&objc_msgSend);
    if (coasting(event, sel("momentumPhase")) != 0) return;
    const precise = flag(event, sel("hasPreciseScrollingDeltas"));
    // macOS turns a shifted vertical scroll into a horizontal one.
    const dy = number(event, sel("scrollingDeltaY"));
    v.wheel += if (dy != 0) dy else number(event, sel("scrollingDeltaX"));
    const unit: f64 = if (precise) 6 else 1;
    if (!precise and v.wheel != 0 and @abs(v.wheel) < 1) v.wheel = std.math.sign(v.wheel);
    const steps = std.math.clamp(@trunc(v.wheel / unit), -20, 20);
    if (steps == 0) return;
    v.wheel = 0;
    const pt = location(obj, event);
    v.editor.shift = mods & 0x20000 != 0;
    v.editor.scroll(instance(v.plugin), @intFromFloat(pt.x), @intFromFloat(pt.y), @intFromFloat(steps));
    v.paint();
}
/// Asking for the pointer once per frame avoids a tracking area that must follow every resize.
fn trackHover(obj: Obj, v: *View) void {
    v.editor.hover_x = -1;
    v.editor.hover_y = -1;
    const window = maybe(obj, "window") orelse return;
    const get: *const fn (Obj, Obj) callconv(.c) Point = @ptrCast(&objc_msgSend);
    const pt = surface(obj, get(window, sel("mouseLocationOutsideOfEventStream")));
    if (pt.x < 0 or pt.y < 0 or pt.x >= Screen.width or pt.y >= Screen.height) return;
    v.editor.hover_x = @intFromFloat(pt.x);
    v.editor.hover_y = @intFromFloat(pt.y);
}
fn drag(obj: Obj, _: Obj, event: Obj) callconv(.c) void {
    const v = View.from(obj) orelse return;
    const pt = location(obj, event);
    const flags: *const fn (Obj, Obj) callconv(.c) usize = @ptrCast(&objc_msgSend);
    v.editor.shift = flags(event, sel("modifierFlags")) & 0x20000 != 0;
    v.editor.move(instance(v.plugin), @intFromFloat(pt.x), @intFromFloat(pt.y));
}
fn up(obj: Obj, _: Obj, _: Obj) callconv(.c) void {
    if (View.from(obj)) |v| v.editor.finish(instance(v.plugin));
}
fn tick(obj: Obj, _: Obj, _: Obj) callconv(.c) void {
    const v = View.from(obj) orelse return;
    trackHover(obj, v);
    v.editor.animate(instance(v.plugin));
    v.paint();
}
fn acceptFocus(_: Obj, _: Obj) callconv(.c) bool {
    return true;
}
fn resignFocus(obj: Obj, _: Obj) callconv(.c) bool {
    up(obj, obj, obj);
    return true;
}
fn keyDown(obj: Obj, _: Obj, event: Obj) callconv(.c) void {
    keyboard(obj, event, true);
}
fn keyUp(obj: Obj, _: Obj, event: Obj) callconv(.c) void {
    keyboard(obj, event, false);
}
fn keyboard(obj: Obj, event: Obj, pressed: bool) void {
    const v = View.from(obj) orelse return;
    const code: *const fn (Obj, Obj) callconv(.c) u16 = @ptrCast(&objc_msgSend);
    const flags: *const fn (Obj, Obj) callconv(.c) usize = @ptrCast(&objc_msgSend);
    const repeats: *const fn (Obj, Obj) callconv(.c) bool = @ptrCast(&objc_msgSend);
    const key = code(event, sel("keyCode"));
    const mods = flags(event, sel("modifierFlags"));

    if (v.editor.rename != null and mods & 0x1c0000 == 0) {
        if (pressed) {
            const str: *const fn (Obj, Obj) callconv(.c) c.String = @ptrCast(&objc_msgSend);
            const text = std.mem.span(str(object(event, "charactersIgnoringModifiers"), sel("UTF8String")));
            if (text.len == 1) v.editor.typeName(instance(v.plugin), text[0]);
        }
        return;
    }
    if (mods & 0x1c0000 == 0) {
        // Only the arrow keys act again while held.
        if (pressed and (key < 123 or key > 126) and repeats(event, sel("isARepeat"))) return;
        v.editor.shift = mods & 0x20000 != 0;
        if (v.editor.key(instance(v.plugin), key, pressed)) return;
    }
    if (maybe(obj, "nextResponder")) |next| set(next, if (pressed) "keyDown:" else "keyUp:", event);
}
fn supports(_: *const c.Plugin, api: ?c.String, floating: bool) callconv(.c) bool {
    return !floating and std.mem.eql(u8, std.mem.span(api orelse return false), "cocoa");
}
fn preferred(_: *const c.Plugin, api: *c.String, floating: *bool) callconv(.c) bool {
    api.* = "cocoa";
    floating.* = false;
    return true;
}
fn create(p: *const c.Plugin, api: ?c.String, floating: bool) callconv(.c) bool {
    if (!supports(p, api, floating) or instance(p).view != null) return false;
    const cls = viewClass() orelse return false;
    const init: *const fn (Obj, Obj, Frame) callconv(.c) ?Obj = @ptrCast(&objc_msgSend);
    const size = fit(Screen.width);
    const obj = init(object(cls, "alloc"), sel("initWithFrame:"), .{ .origin = .{ .x = 0, .y = 0 }, .size = size }) orelse return false;
    const v = std.heap.page_allocator.create(View) catch {
        send(obj, "release");
        return false;
    };
    v.* = .{ .plugin = p, .image_view = obj, .size = size };
    objc_setAssociatedObject(obj, @ptrCast(&view_class), v, 0); // Non-owning. The plugin owns the allocation.
    const array: *const fn (Obj, Obj, Obj) callconv(.c) Obj = @ptrCast(&objc_msgSend);
    set(obj, "registerForDraggedTypes:", array(objc_getClass("NSArray"), sel("arrayWithObject:"), NSPasteboardTypeFileURL));
    hidden(obj, true);
    instance(p).view = v;
    return true;
}
fn destroy(p: *const c.Plugin) callconv(.c) void {
    const v = instance(p).view orelse return;
    instance(p).view = null;
    v.pause();
    objc_setAssociatedObject(v.image_view, @ptrCast(&view_class), null, 0);
    send(v.image_view, "removeFromSuperview");
    set(v.image_view, "setImage:", null);
    send(v.image_view, "release");
    if (v.editor.pending) |sample| sample.release();
    v.editor.deinit();
    std.heap.page_allocator.destroy(v);
}
fn parent(p: *const c.Plugin, window: *const c.Window) callconv(.c) bool {
    const v = instance(p).view orelse return false;
    if (!supports(p, window.api, false)) return false;
    set(window.handle orelse return false, "addSubview:", v.image_view);
    return true;
}
fn show(p: *const c.Plugin) callconv(.c) bool {
    const v = instance(p).view orelse return false;
    if (v.timer == null) {
        const schedule: *const fn (Obj, Obj, f64, Obj, Obj, ?Obj, bool) callconv(.c) ?Obj = @ptrCast(&objc_msgSend);
        const timer = schedule(objc_getClass("NSTimer"), sel("scheduledTimerWithTimeInterval:target:selector:userInfo:repeats:"), 1.0 / 30.0, v.image_view, sel("grainTick:"), null, true) orelse return false;
        v.timer = object(timer, "retain");
    }
    v.paint();
    hidden(v.image_view, false);
    return true;
}
fn hide(p: *const c.Plugin) callconv(.c) bool {
    const v = instance(p).view orelse return false;
    v.pause();
    return true;
}
fn getSize(p: *const c.Plugin, w: *u32, h: *u32) callconv(.c) bool {
    // VST3 asks before it attaches the view.
    const size = if (instance(p).view) |v| v.size else fit(Screen.width);
    w.* = @intFromFloat(size.w);
    h.* = @intFromFloat(size.h);
    return true;
}
fn adjustSize(_: *const c.Plugin, w: *u32, h: *u32) callconv(.c) bool {
    const size = fit(@floatFromInt(w.*));
    w.* = @intFromFloat(size.w);
    h.* = @intFromFloat(size.h);
    return true;
}
fn setSize(p: *const c.Plugin, w: u32, h: u32) callconv(.c) bool {
    const v = instance(p).view orelse return false;
    const size = fit(@floatFromInt(w));
    if (size.w != @as(f64, @floatFromInt(w)) or size.h != @as(f64, @floatFromInt(h))) return false;
    v.resized(size);
    return true;
}
fn scale(_: *const c.Plugin, _: f64) callconv(.c) bool {
    return false;
}
fn resize(_: *const c.Plugin) callconv(.c) bool {
    return true;
}
fn hints(_: *const c.Plugin, out: *c.ResizeHints) callconv(.c) bool {
    out.* = .{ .horizontal = true, .vertical = true, .keep_ratio = true, .ratio_w = Screen.width, .ratio_h = Screen.height };
    return true;
}
fn transient(_: *const c.Plugin, _: *const c.Window) callconv(.c) bool {
    return false;
}
fn title(_: *const c.Plugin, _: c.String) callconv(.c) void {}

pub const gui = c.Gui{
    .is_api_supported = supports,
    .get_preferred_api = preferred,
    .create = create,
    .destroy = destroy,
    .set_scale = scale,
    .get_size = getSize,
    .can_resize = resize,
    .get_resize_hints = hints,
    .adjust_size = adjustSize,
    .set_size = setSize,
    .set_parent = parent,
    .set_transient = transient,
    .suggest_title = title,
    .show = show,
    .hide = hide,
};

const project = @import("project.zig");
const share = @import("share.zig");
const Format = extern struct {
    rate: f64 = 44100,
    format: u32 = 0x6c70636d,
    flags: u32 = 12,
    packet_bytes: u32 = 4,
    frames: u32 = 1,
    frame_bytes: u32 = 4,
    channels: u32 = 2,
    bits: u32 = 16,
    reserved: u32 = 0,
};
const Buffers = extern struct { count: u32 = 1, buffer: extern struct { channels: u32 = 2, bytes: u32, data: *anyopaque } };
extern fn ExtAudioFileOpenURL(Obj, *Obj) i32;
extern fn ExtAudioFileSetProperty(Obj, u32, u32, *const Format) i32;
extern fn ExtAudioFileRead(Obj, *u32, *Buffers) i32;
extern fn ExtAudioFileDispose(Obj) i32;
fn decode(url: Obj, source: bool) !*project.Sample {
    var file: Obj = undefined;
    if (ExtAudioFileOpenURL(url, &file) != 0) return error.Open;
    defer _ = ExtAudioFileDispose(file);
    if (ExtAudioFileSetProperty(file, 0x63666d74, @sizeOf(Format), &.{}) != 0) return error.Format;
    const max: usize = 44100 * @as(usize, if (source) 60 else 15);
    const temp = try project.alloc.alloc(project.Pcm, max + 1);
    defer project.alloc.free(temp);
    var n: usize = 0;
    while (n <= max) {
        var count: u32 = @intCast(@min(16384, max + 1 - n));
        var list = Buffers{ .buffer = .{ .bytes = count * 4, .data = &temp[n] } };
        if (ExtAudioFileRead(file, &count, &list) != 0) return error.Decode;
        if (count == 0) break;
        n += count;
    }
    // Encoders pad the start with silence. Skip up to half a second of it.
    var start: usize = 0;
    while (start < @min(n, 22050) and @max(@abs(@as(i32, temp[start][0])), @abs(@as(i32, temp[start][1]))) < 98) start += 1;
    if (start == 22050 or start == n) start = 0;
    if (n - start < 2) return error.Empty;
    const sample = try project.Sample.create(@min(n, max) - start);
    sample.trimmed = n > max;
    @memcpy(sample.pcm, temp[start..][0..sample.pcm.len]);
    const str: *const fn (Obj, Obj) callconv(.c) c.String = @ptrCast(&objc_msgSend);
    const name = std.mem.span(str(object(url, "lastPathComponent"), sel("UTF8String")));
    const len = @min(name.len, sample.name.len);
    @memcpy(sample.name[0..len], name[0..len]);
    return sample;
}

extern fn CFURLCreateFromFileSystemRepresentation(?Obj, [*]const u8, isize, bool) ?Obj;
extern fn CFRelease(Obj) void;
extern fn objc_autoreleasePoolPush() Obj;
extern fn objc_autoreleasePoolPop(Obj) void;
test "Core Audio imports a mono WAV at the source bank rate" {
    if (@import("builtin").os.tag != .macos) return error.SkipZigTest;
    const pool = objc_autoreleasePoolPush();
    defer objc_autoreleasePoolPop(pool);
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    var bytes: [44 + 2048]u8 = undefined;
    @memcpy(bytes[0..44], "RIFF\x24\x08\x00\x00WAVEfmt \x10\x00\x00\x00\x01\x00\x01\x00\x22\x56\x00\x00\x44\xac\x00\x00\x02\x00\x10\x00data\x00\x08\x00\x00");
    for (0..1024) |j| std.mem.writeInt(i16, bytes[44 + 2 * j ..][0..2], if (j % 100 < 50) 5000 else -5000, .little);
    try tmp.dir.writeFile(std.testing.io, .{ .sub_path = "mono.wav", .data = &bytes });
    var path: [4096]u8 = undefined;
    const n = try tmp.dir.realPathFile(std.testing.io, "mono.wav", &path);
    const url = CFURLCreateFromFileSystemRepresentation(null, &path, @intCast(n), false) orelse return error.Url;
    defer CFRelease(url);
    const sample = try decode(url, false);
    defer sample.release();
    try std.testing.expectEqualStrings("mono.wav", std.mem.sliceTo(&sample.name, 0));
    try std.testing.expect(sample.pcm.len >= 2047 and sample.pcm.len <= 2049);
    for (sample.pcm[40]) |ch| try std.testing.expect(ch > 4000);
}
