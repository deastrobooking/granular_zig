// macOS smoke host. Compile against the public CLAP headers (see README).
#import <AppKit/AppKit.h>
#include <clap/clap.h>
#include <assert.h>
#include <dlfcn.h>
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
    assert(argc==2);
    [NSApplication sharedApplication];
    void *lib=dlopen(argv[1],RTLD_LOCAL|RTLD_NOW);
    if(!lib){fprintf(stderr,"%s\n",dlerror());return 1;}
    const clap_plugin_entry_t *entry=dlsym(lib,"clap_entry");
    assert(entry && entry->init(argv[1]));
    const clap_plugin_factory_t *factory=entry->get_factory(CLAP_PLUGIN_FACTORY_ID);
    clap_host_t h={CLAP_VERSION,NULL,"Smoke","Grain","","1",ext,ignore,ignore,ignore};
    const clap_plugin_t *p=factory->create_plugin(factory,&h,"com.deastrobooking.grain");
    assert(p && p->init(p) && p->activate(p,44100,1,4096));
    const clap_plugin_gui_t *gui=p->get_extension(p,CLAP_EXT_GUI);
    NSView *parent=[[NSView alloc] initWithFrame:NSMakeRect(0,0,1000,744)];
    clap_window_t win={.api=CLAP_WINDOW_API_COCOA,.cocoa=(__bridge void*)parent};
    for(int i=0;i<2;++i){
        assert(gui->create(p,win.api,false) && gui->set_parent(p,&win) && gui->show(p));
        assert(parent.subviews.count==1);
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
    printf("CLAP editor and stereo output passed, energy %.3f\n",energy);
 }
}
