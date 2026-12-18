// macOS smoke host. Compile against the public CLAP headers (see README).
#import <AppKit/AppKit.h>
#include <clap/clap.h>
#include <assert.h>
#include <dlfcn.h>
#import <objc/runtime.h>
// Optional file argument exercises AppKit drop handling and the import confirmation.
@interface DropInfo : NSObject
@property(nonatomic,strong) NSPasteboard *draggingPasteboard;
@end
@implementation DropInfo
- (NSPoint)draggingLocation {return NSMakePoint(100,100);}
@end
static void clickView(NSView *view, NSPoint local) {
    if (!view.isFlipped) local.y = NSHeight(view.bounds) - local.y;
    NSPoint pt = [view convertPoint:local toView:nil];
    NSEvent *event = [NSEvent mouseEventWithType:NSEventTypeLeftMouseDown location:pt
        modifierFlags:0 timestamp:0 windowNumber:0 context:nil eventNumber:1 clickCount:1 pressure:1];
    [view mouseDown:event];
    [view mouseUp:event];
}
// Share codes use a private pasteboard here, so the user's clipboard stays as it was.
static NSPasteboard *board;
static id privateBoard(id self, SEL cmd) {return board;}
static void scrollView(NSView *view, NSPoint local, int lines) {
    if (!view.isFlipped) local.y = NSHeight(view.bounds) - local.y;
    NSPoint want = [view convertPoint:local toView:nil];
    CGEventRef raw = CGEventCreateScrollWheelEvent(NULL, kCGScrollEventUnitLine, 1, lines);
    CGEventSetLocation(raw, CGPointZero);
    NSPoint zero = [NSEvent eventWithCGEvent:raw].locationInWindow;
    CGEventSetLocation(raw, CGPointMake(want.x - zero.x, zero.y - want.y));
    NSEvent *event = [NSEvent eventWithCGEvent:raw];
    assert(fabs(event.locationInWindow.x - want.x) < 1 && fabs(event.locationInWindow.y - want.y) < 1);
    [view scrollWheel:event];
    CFRelease(raw);
}
static void typeKey(NSView *view, unsigned short code, NSString *text, NSEventModifierFlags mods) {
    for (int up = 0; up < 2; ++up) {
        NSEvent *event = [NSEvent keyEventWithType:up ? NSEventTypeKeyUp : NSEventTypeKeyDown location:NSZeroPoint
            modifierFlags:mods timestamp:0 windowNumber:0 context:nil characters:text
            charactersIgnoringModifiers:text isARepeat:NO keyCode:code];
        if (up) [view keyUp:event]; else [view keyDown:event];
    }
}
static double param(const clap_plugin_t *p, const char *name) {
    const clap_plugin_params_t *params=p->get_extension(p,CLAP_EXT_PARAMS);
    for (uint32_t i=0;i<params->count(p);++i) {
        clap_param_info_t info;
        double v=0;
        assert(params->get_info(p,i,&info));
        if (!strcasecmp(info.name,name)) {assert(params->get_value(p,info.id,&v)); return v;}
    }
    fprintf(stderr,"no parameter named %s\n",name);
    abort();
}
static void ignore(const clap_host_t *h) {}
static const void *ext(const clap_host_t *h, const char *name) {return NULL;}
static uint32_t size(const clap_input_events_t *list) {return 1;}
static const clap_event_header_t *get(const clap_input_events_t *list, uint32_t i) {
    static const clap_event_note_t note = {
        .header={.size=sizeof(note), .type=CLAP_EVENT_NOTE_ON,.time=100},
        .key=60,.note_id=15,.velocity=.9
    };
    return &note.header;
}
static bool push(const clap_output_events_t *l,const clap_event_header_t *e) {return true;}
int main(int argc, const char **argv) {
 @autoreleasepool {
    assert(argc==2 || argc==3);
    [NSApplication sharedApplication];
    board=[NSPasteboard pasteboardWithUniqueName];
    method_setImplementation(class_getClassMethod([NSPasteboard class],@selector(generalPasteboard)),(IMP)privateBoard);
    void *lib=dlopen(argv[1],RTLD_LOCAL|RTLD_NOW);
    if(!lib){fprintf(stderr,"%s\n",dlerror());return 1;}
    const clap_plugin_entry_t *entry=dlsym(lib,"clap_entry");
    assert(entry && entry->init(argv[1]));
    const clap_plugin_factory_t *factory=entry->get_factory(CLAP_PLUGIN_FACTORY_ID);
    clap_host_t h={CLAP_VERSION,NULL,"Smoke","Grain","","1",ext,ignore,ignore,ignore};
    const clap_plugin_t *p=factory->create_plugin(factory,&h,"com.deastrobooking.grain");
    assert(p && p->init(p) && p->activate(p,44100,1,4096));
    const clap_plugin_gui_t *gui=p->get_extension(p,CLAP_EXT_GUI);
    NSView *parent=[[NSView alloc] initWithFrame:NSMakeRect(0,0,1120,780)];
    clap_window_t win={.api=CLAP_WINDOW_API_COCOA,.cocoa=(__bridge void*)parent};
    for(int i=0;i<2;++i){
        assert(gui->create(p,win.api,false) && gui->set_parent(p,&win) && gui->show(p));
        assert(parent.subviews.count==1);
        if (argc==3 && i==0) {
            NSView *view=parent.subviews.firstObject;
            DropInfo *drop=[DropInfo new];
            drop.draggingPasteboard=[NSPasteboard pasteboardWithUniqueName];
            NSURL *file=[NSURL fileURLWithPath:[NSString stringWithUTF8String:argv[2]]];
            assert([drop.draggingPasteboard writeObjects:@[file]]);
            assert([view performDragOperation:(id<NSDraggingInfo>)drop]);
            const clap_plugin_params_t *params=p->get_extension(p,CLAP_EXT_PARAMS);
            double source=-1;
            assert(params->get_value(p,5,&source) && source==0);
            clickView(view,NSMakePoint(910,765));
            assert(params->get_value(p,5,&source) && source==6);
            clickView(view,NSMakePoint(887,25));
            assert(params->get_value(p,5,&source) && source==0);
            [drop.draggingPasteboard releaseGlobally];
        }
        if (i==0) {
            NSView *view=parent.subviews.firstObject;
            double size=param(p,"Grain size"), cloud=param(p,"Cloud");
            clickView(view,NSMakePoint(667,324)); // Bank
            clickView(view,NSMakePoint(836,398)); // Copy setup
            assert([[board stringForType:NSPasteboardTypeString] hasPrefix:@"GRAIN3:"]);
            clickView(view,NSMakePoint(50,324)); // Cloud
            scrollView(view,NSMakePoint(206,416),5);
            assert(param(p,"Grain size")>size);
            typeKey(view,35,@"p",0); // a note in the DAW
            assert(param(p,"Cloud")==cloud);
            typeKey(view,35,@"P",NSEventModifierFlagShift);
            assert(param(p,"Cloud")==1-cloud);
            clickView(view,NSMakePoint(667,324));
            clickView(view,NSMakePoint(1044,398)); // Paste code
            assert(param(p,"Grain size")==size && param(p,"Cloud")==cloud);
            [board clearContents];
            clickView(view,NSMakePoint(1044,398));
            assert(param(p,"Grain size")==size);
            clickView(view,NSMakePoint(50,324));
        }
        uint32_t w=1250,height=0;
        assert(gui->adjust_size(p,&w,&height) && gui->set_size(p,w,height));
        [[NSRunLoop mainRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:.08]];
        assert([(NSImageView*)parent.subviews.firstObject image]!=nil);
        assert(gui->hide(p));
        gui->destroy(p);
        assert(parent.subviews.count==0);
    }
    assert(p->start_processing(p));
    float l[4096]={0},r[4096]={0}, *channels[]={l,r};
    clap_audio_buffer_t buf={.data32=channels,.channel_count=2};
    clap_input_events_t in={NULL,size,get};
    clap_output_events_t out={NULL,push};
    clap_process_t process={.frames_count=4096,.audio_outputs=&buf,.audio_outputs_count=1,.in_events=&in,.out_events=&out};
    assert(p->process(p,&process)!=CLAP_PROCESS_ERROR);
    double energy=0;
    for(int i=0;i<4096;++i){
        if(i<100)assert(l[i]==0 && r[i]==0);
        energy+=l[i]*l[i]+r[i]*r[i];
    }
    assert(energy>0 && isfinite(energy));
    p->stop_processing(p);
    p->deactivate(p);
    p->destroy(p);
    entry->deinit();
    [board releaseGlobally];
    printf("CLAP editor and stereo output passed, energy %.3f\n",energy);
 }
}
