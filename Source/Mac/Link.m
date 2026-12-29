#include "Parse.h"
#if __has_include(<Cocoa/Cocoa.h>)
#import <Cocoa/Cocoa.h>
#import <Network/Network.h>
#import <Security/Security.h>
#else
#import "AppKitLite.h"
#endif
#import <CommonCrypto/CommonDigest.h>
#include <sys/stat.h>
#include <unistd.h>
#include <fcntl.h>
#include <math.h>
static NSString *str(const char *s){return [NSString stringWithUTF8String:s?s:""] ?: @"";}
static NSColor *rgb(unsigned c,CGFloat a){return [NSColor colorWithSRGBRed:(c>>16)/255.0 green:((c>>8)&255)/255.0 blue:(c&255)/255.0 alpha:a];}
static void later(double secs,dispatch_block_t block){ dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(secs*NSEC_PER_SEC)),dispatch_get_main_queue(),block); }
static NSString *cfg(NSString *f){
    return [[NSHomeDirectory() stringByAppendingPathComponent:@"Library/Application Support/CallDockLink"] stringByAppendingPathComponent:f];
}
static BOOL readConfig(NSString *name,char *buf,size_t capacity){
    int fd=open(cfg(name).UTF8String,O_RDONLY|O_NOFOLLOW);
    if(fd<0)return NO;
    struct stat st;
    BOOL ok=fstat(fd,&st)==0 && S_ISREG(st.st_mode) && st.st_uid==getuid() && (st.st_mode&0077)==0 && st.st_size>0 && st.st_size<(off_t)capacity;
    ssize_t n=ok?read(fd,buf,capacity-1):0;close(fd);
    if(n<=0 || n!=st.st_size)return NO;
    buf[n]=0;buf[strcspn(buf,"\r\n")]=0;return YES;
}
static BOOL matches(sec_trust_t peer,NSString *hex){
    SecTrustRef trust=sec_trust_copy_ref(peer);
    if(!trust)return NO;
    SecCertificateRef leaf=SecTrustGetCertificateAtIndex(trust,0);
    CFDataRef buf=leaf?SecCertificateCopyData(leaf):NULL;
    BOOL ok=NO;
    if(buf){
        unsigned char digest[CC_SHA256_DIGEST_LENGTH];char actual[65];
        CC_SHA256(CFDataGetBytePtr(buf),(CC_LONG)CFDataGetLength(buf),digest);
        for(int i=0;i<32;i++)snprintf(actual+2*i,3,"%02x",digest[i]);
        ok=[str(actual) isEqualToString:hex];CFRelease(buf);
    }
    CFRelease(trust);return ok;
}
static NSImage *symbol(NSString *name){
    return [NSImage imageWithSystemSymbolName:name accessibilityDescription:nil] ?:
        [NSImage imageWithSystemSymbolName:@"phone.fill" accessibilityDescription:nil];
}
static NSTextField *label(NSView *view, CGFloat y,CGFloat h, CGFloat sz, CGFloat weight, unsigned col){
    NSTextField *l=[NSTextField wrappingLabelWithString:@""];
    l.font=[NSFont systemFontOfSize:sz weight:weight];l.textColor=rgb(col,1);
    l.frame=NSMakeRect(16,y,344,h);l.alignment=NSTextAlignmentCenter;l.maximumNumberOfLines=3;
    [view addSubview:l];return l;
}
static NSButton *button(NSView *view,NSRect frame,NSString *title,id target,SEL sel){
    NSButton *b=[NSButton buttonWithTitle:title target:target action:sel];
    b.bezelStyle=NSBezelStyleRounded;b.controlSize=NSControlSizeLarge;b.frame=frame;
    [view addSubview:b];return b;
}
@interface Canvas:NSView
@property double phase;
@property BOOL ringing;
@property unsigned colour;
@end
@implementation Canvas
- (void)drawRect:(NSRect)r{
    [super drawRect:r];
    [rgb(0x091724,1)setFill];[[NSBezierPath bezierPathWithRoundedRect:self.bounds xRadius:0 yRadius:0]fill];
    [rgb(0x14293a,1)setFill];[[NSBezierPath bezierPathWithRoundedRect:NSMakeRect(23,67,330,70) xRadius:18 yRadius:18]fill];
    [rgb(self.colour,.1)setFill];[[NSBezierPath bezierPathWithRoundedRect:NSMakeRect(65,401,246,31) xRadius:15 yRadius:15]fill];
    if(self.ringing)for(int i=0;i<2;i++){
        double f=fmod(self.phase+i*.5,1.0),rad=44+30*f;
        [rgb(self.colour,.20*(1-f))setFill];[[NSBezierPath bezierPathWithOvalInRect:NSMakeRect(188-rad,327-rad,rad*2,rad*2)]fill];
    }
    [rgb(self.colour,.10)setFill];[[NSBezierPath bezierPathWithOvalInRect:NSMakeRect(133,272,110,110)]fill];
    [rgb(self.colour,.18)setFill];[[NSBezierPath bezierPathWithOvalInRect:NSMakeRect(144,283,88,88)]fill];
}
@end

@interface Mac:NSObject<NSApplicationDelegate>{
    NSWindow *_window; NSStatusItem *_status;
    Canvas *_surface;
    NSImageView *_icon;
    NSButton *_left,*_right,*_address,*_test;
    NSTextField *_badge,*_title,*_detail,*_route,*_explain;
    NSTimer *_animation;
    NSAlert *_sheet;
    Pair _pair;
    char _manual[65],_partial[1024];
    size_t _used;
    int _state,_out,_attempt,_tip,_preview,_previewID,_pending,_last;
    BOOL _online,_wasHidden,_showing,_acked,_hasPair,_guard;
    NSUInteger _guardKey;
    NSString *_transport,*_hint;
    unsigned long long _rev;
    NSUInteger _generation,_request;
    nw_connection_t _conn;
}
@end

@implementation Mac
- (void)show:(id)sender{
    [NSApplication.sharedApplication activateIgnoringOtherApps:YES];
    if(_window.miniaturized)[_window deminiaturize:nil];
    [_window makeKeyAndOrderFront:nil];
}
- (BOOL)applicationShouldHandleReopen:(NSApplication*)app hasVisibleWindows:(BOOL)visible{[self show:nil];return YES;}
- (BOOL)applicationShouldTerminateAfterLastWindowClosed:(NSApplication *)app{return NO;}
- (void)applicationDidFinishLaunching:(NSNotification*)note{
    NSMenu *bar=[[NSMenu alloc]initWithTitle:@"CallDock Link"];
    NSMenu *main=[[NSMenu alloc]initWithTitle:@"CallDock Link"];
    [bar addItemWithTitle:@"CallDock Link" action:NULL keyEquivalent:@""].submenu=main;
    [main addItemWithTitle:@"Show window" action:@selector(show:) keyEquivalent:@"1"].target=self;
    [main addItemWithTitle:@"Reconnect" action:@selector(reset:) keyEquivalent:@"r"].target=self;
    [main addItemWithTitle:@"Test ring" action:@selector(preview:) keyEquivalent:@"t"].target=self;
    [main addItem:NSMenuItem.separatorItem];
    [main addItemWithTitle:@"Hide CallDock Link" action:@selector(hide:) keyEquivalent:@"h"];
    [main addItemWithTitle:@"Quit CallDock Link" action:@selector(terminate:) keyEquivalent:@"q"];
    NSMenu *edit=[[NSMenu alloc]initWithTitle:@"Edit"];
    [bar addItemWithTitle:@"Edit" action:NULL keyEquivalent:@""].submenu=edit;
    [edit addItemWithTitle:@"Cut" action:@selector(cut:) keyEquivalent:@"x"];
    [edit addItemWithTitle:@"Copy" action:@selector(copy:) keyEquivalent:@"c"];
    [edit addItemWithTitle:@"Paste" action:@selector(paste:) keyEquivalent:@"v"];
    [edit addItemWithTitle:@"Select All" action:@selector(selectAll:) keyEquivalent:@"a"];
    NSApplication.sharedApplication.mainMenu=bar;
    _status=[NSStatusBar.systemStatusBar statusItemWithLength:NSVariableStatusItemLength];
    _status.button.image=symbol(@"phone");_status.button.target=self;_status.button.action=@selector(show:);
    _window=[[NSWindow alloc]initWithContentRect:NSMakeRect(0,0,376,450)
        styleMask:NSWindowStyleMaskTitled|NSWindowStyleMaskClosable|NSWindowStyleMaskMiniaturizable backing:NSBackingStoreBuffered defer:NO];
    _window.title=@"CallDock Link";_window.releasedWhenClosed=NO;
    _window.collectionBehavior=NSWindowCollectionBehaviorCanJoinAllSpaces|NSWindowCollectionBehaviorFullScreenAuxiliary;
    _surface=[[Canvas alloc]initWithFrame:NSMakeRect(0,0,376,450)];_window.contentView=_surface;
    _badge=label(_surface,406,19,12,NSFontWeightSemibold,0x6df0c7);
    _icon=[[NSImageView alloc]initWithFrame:NSMakeRect(167,306,42,42)];
    _icon.imageScaling=NSImageScaleProportionallyUpOrDown;[_surface addSubview:_icon];
    _title=label(_surface,218,38,26,NSFontWeightBold,0xf7fbff);
    _detail=label(_surface,180,42,13,0,0xb9ccda);
    _left=button(_surface,NSMakeRect(21,141,163,42),@"Test ring",self,@selector(left:));
    _right=button(_surface,NSMakeRect(192,141,163,42),@"Connect",self,@selector(right:));
    _route=label(_surface,104,21,14,NSFontWeightSemibold,0xeef7fd);
    _explain=label(_surface,80,20,12,0,0xc4d7e6);
    _route.stringValue=@"Voice stays on your Realme";
    _explain.stringValue=@"Use its microphone or a headset paired to it.";
    _address=button(_surface,NSMakeRect(21,13,163,41),@"Phone address",self,@selector(address:));
    _test=button(_surface,NSMakeRect(192,13,163,41),@"Reconnect",self,@selector(reset:));
    [_window center];[self show:nil];[self reset:nil];
}
- (void)pulse:(NSTimer*)t{
    if(!_window.visible || _window.miniaturized || NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion){
        [_animation invalidate];_animation=nil;_icon.frameCenterRotation=0;return;
    }
    _surface.phase=fmod(_surface.phase+1.0/36,1.0);
    _icon.frameCenterRotation=(_surface.phase<.36)?sin(18.84956*_surface.phase*3)*7:0;
    _surface.needsDisplay=YES;
}
- (void)render{
    int st=_preview?_preview:(_online?_state:-2);
    NSString *title=@"Connecting",*detail=@"Start the link on your phone.\nChecking saved addresses…",*ic=@"antenna.radiowaves.left.and.right";
    NSString *left=@"Test ring",*right=@"Retry";
    unsigned color=0x80c5ff;
    if(!_hasPair){title=@"Pair your Realme";detail=@"Connect your phone by USB and run install.sh.\nMatch the code before you tap Link & start.";ic=@"cable.connector";}
    else if(!_online && _attempt>0){title=@"Phone offline";detail=@"Check your phone’s address and network.\nThe link will retry automatically.";}
    if(st==0){title=@"Ready for calls";detail=@"You can close this window.\nA SIM call will bring it back.";ic=@"phone.fill";color=0x67ebbe;right=@"Call…";}
    if(st==1){title=_preview?@"Test incoming call":@"Incoming SIM call";ic=@"phone.arrow.down.left.fill";color=0x6ef2c4;
        detail=_preview?@"Preview only. Your phone is unaffected.":@"Answering can open the phone’s microphone\nwherever your phone is.";
        left=@"Decline";right=@"Answer";}
    if(st==2){title=_preview?@"Test call":@"Call in progress";detail=_preview?@"Click End call to finish this preview.":@"Dialing, connected or on hold.\nAudio is on the phone.";ic=@"phone.fill";color=0x6ef2c4;left=@"Hide";right=@"End call";}
    if(st==3 || st==-1){title=st==3?@"Call waiting":@"Check phone";ic=@"iphone";detail=@"Manage this call directly on your phone.";color=0xffbc75;right=@"Use phone";left=@"Hide";}
    if(_hint && !_preview)detail=_hint;
    _surface.colour=color;_surface.ringing=st==1;_surface.needsDisplay=YES;
    _badge.stringValue=_preview?@"PREVIEW   ·   NO REAL CALL":(_online?[NSString stringWithFormat:@"CONNECTED   ·   %@",_transport]:@"CALLDOCK    /    LINK");
    _badge.textColor=rgb(color,1);
    _title.stringValue=title;_detail.stringValue=detail;
    _icon.image=symbol(ic);_icon.contentTintColor=rgb(color,1);
    _right.title=right;_left.title=left;
    _left.bezelColor=st==1?NSColor.systemRedColor:nil;
    _right.bezelColor=st==1?NSColor.systemGreenColor:st==2?NSColor.systemRedColor:nil;
    _left.enabled=!_pending && !_guard;_right.enabled=st!=-1 && st!=3 && !_pending && !_guard;
    _address.enabled=_hasPair && st<=0 && !_preview && !_pending;
    _test.enabled=st<=0 && !_preview && !_pending;
    _status.button.image=symbol(st==1?@"phone.arrow.down.left.fill":st==2?@"phone.fill":@"phone");
    _status.button.toolTip=title;
    if(st==1 && !_showing){
        _showing=YES;_wasHidden=!_window.visible || _window.miniaturized;
        _window.level=NSFloatingWindowLevel;
        if(_window.miniaturized)[_window deminiaturize:nil];
        [_window orderFrontRegardless];[NSApplication.sharedApplication requestUserAttention:NSInformationalRequest];NSBeep();
        if(!NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion)
            _animation=[NSTimer scheduledTimerWithTimeInterval:1.0/24 target:self selector:@selector(pulse:) userInfo:nil repeats:YES];
    } else if(st!=1 && _showing){
        _showing=NO;_window.level=NSNormalWindowLevel;
        [_animation invalidate];_animation=nil;_surface.phase=0;_icon.frameCenterRotation=0;
        if(_wasHidden && st!=2)[_window orderOut:nil];
    }
}
- (void)hint:(NSString*)h{
    _hint=h;int key=++_tip;[self render];
    later(5,^{if(key==self->_tip){self->_hint=nil;[self render];}});
}
- (void)dismiss{
    if(_sheet && _sheet.window.sheetParent==_window)[_window endSheet:_sheet.window returnCode:0];
}
- (void)clearConnection{
    _generation++;_online=NO;_used=0;_pending=0;_request++;_acked=NO;_rev=0;
    if(_conn){nw_connection_cancel(_conn);_conn=nil;}
}
- (void)learn:(const char*)list persist:(BOOL)save{
    if(!list || !*list || strlen(list)>750 || !_hasPair)return;
    char data[768],clean[790]="";strcpy(data,list);
    char *ctx=NULL,*ip=strtok_r(data," ",&ctx);
    int count=0;
    while(ip && count<12){
        if(!address(ip))return;
        if(count)strcat(clean," ");
        strcat(clean,ip);
        strcpy(_pair.host[count++],ip);ip=strtok_r(NULL," ",&ctx);
    }
    if(!count)return;
    _pair.count=count;_last=0;
    if(!save)return;
    char before[800];
    if(readConfig(@"networks",before,sizeof before) && !strcmp(before,clean))return;
    int fd=open(cfg(@"networks").UTF8String,O_WRONLY|O_CREAT|O_TRUNC|O_NOFOLLOW,0600);
    if(fd>=0){ssize_t sent=write(fd,clean,strlen(clean));(void)sent;close(fd);}
}
- (void)reset:(id)sender{
    if(_sheet || _pending || (_online && _state>0))return;
    [self clearConnection];_attempt=0;_last=0;_hint=nil;_preview=0;
    char b[2048];_manual[0]=0;
    _hasPair=readConfig(@"pair",b,sizeof b) && parsePair(b,&_pair);
    if(readConfig(@"networks",b,sizeof b))[self learn:b persist:NO];
    if(readConfig(@"address",b,sizeof b) && address(b))strcpy(_manual,b);
    [self render];if(_hasPair)[self connectNext];
}
- (void)lost:(NSUInteger)g{
    if(g!=_generation)return;
    BOOL was=_online;
    if(was)[self dismiss];
    [self clearConnection];NSUInteger current=_generation;
    if(was){_attempt=0;_hint=nil;}
    _attempt++;if(!_preview || was)[self render];
    int n=_pair.count+(_pair.usb>0)+(_manual[0]!=0);
    int rounds=_attempt/(n?n:1);double wait=rounds==0?.15:rounds==1?4:rounds==2?12:rounds==3?30:60;
    later(wait,^{ if(self->_generation==current)[self connectNext]; });
}
- (void)connectNext{
    int n=_pair.count+(_pair.usb>0)+(_manual[0]!=0);
    if(!_hasPair || n==0){[self hint:@"No address saved. Add the one shown\nin CallDock Link on Android."];return;}
    int pos=(_last+_attempt)%n;
    const char *host=NULL;char port[12]="47681";
    if(_manual[0] && pos--==0)host=_manual;
    else if(_pair.usb && pos--==0){host="127.0.0.1";snprintf(port,sizeof port,"%u",_pair.usb);}
    else if(pos>=0 && pos<_pair.count)host=_pair.host[pos];
    if(!host)return;
    NSUInteger g=++_generation;
    _transport=!strcmp(host,"127.0.0.1")?@"USB":address(host)==6?@"IPv6":@"LOCAL IPv4";
    NSString *pin=str(_pair.pin);
    nw_endpoint_t end=nw_endpoint_create_host(host,port);
    if(!end){[self lost:g];return;}
    nw_parameters_t parameters=nw_parameters_create_secure_tcp(^(nw_protocol_options_t tls){
        sec_protocol_options_t opts=nw_tls_copy_sec_protocol_options(tls);
        sec_protocol_options_set_verify_block(opts,^(sec_protocol_metadata_t meta,sec_trust_t trust,sec_protocol_verify_complete_t done){
            (void)meta;done(matches(trust,pin));
        },dispatch_get_main_queue());
    },NW_PARAMETERS_DEFAULT_CONFIGURATION);
    _conn=nw_connection_create(end,parameters);
    if(!_conn){[self lost:g];return;}
    nw_connection_set_queue(_conn,dispatch_get_main_queue());
    nw_connection_set_state_changed_handler(_conn,^(nw_connection_state_t state,nw_error_t error){
        (void)error;
        if(self->_generation!=g)return;
        if(state==nw_connection_state_ready){
            [self write:[NSString stringWithFormat:@"LINK %s",self->_pair.token]];
            [self read:g];
        }else if(state==nw_connection_state_failed || state==nw_connection_state_cancelled || state==nw_connection_state_waiting)
            [self lost:g];
    });
    nw_connection_start(_conn);
    later(6,^{if(g==self->_generation && !self->_online)[self lost:g];});
}
- (void)write:(NSString*)line{
    if(!_conn)return;
    NSUInteger g=_generation;
    NSString *s=[NSString stringWithFormat:@"%@\n",line];
    const char *bytes=s.UTF8String;
    dispatch_data_t packet=dispatch_data_create(bytes,strlen(bytes),NULL,DISPATCH_DATA_DESTRUCTOR_DEFAULT);
    nw_connection_send(_conn,packet,NW_CONNECTION_DEFAULT_MESSAGE_CONTEXT,true,^(nw_error_t e){
        if(e)[self lost:g];
    });
}
- (void)keepAlive:(NSUInteger)g{
    later(90,^{
        if(self->_generation!=g || !self->_online)return;
        self->_acked=NO;[self write:@"PING"];
        later(12,^{if(g==self->_generation && !self->_acked)[self lost:g];});
        [self keepAlive:g];
    });
}
- (void)receiveLine:(const char*)line run:(NSUInteger)g{
    if(!strncmp(line,"ADDR ",5) && _online){[self learn:line+5 persist:YES];return;}
    if(!strcmp(line,"PONG")){_acked=YES;return;}
    if(!strcmp(line,"SENT")){
        _pending=0;_request++;
        [self hint:@"Request sent. Check the phone if the call\ndoesn’t change or asks for a SIM."];return;
    }
    if(!strncmp(line,"NO ",3)){
        _pending=0;_request++;
        [self hint:!strcmp(line+3,"STALE")?@"Call state changed. Try again if needed.":@"The phone declined that action.\nCheck permissions and call status."];return;
    }
    int state,out;unsigned long long revision;
    if(!frame(line,&revision,&state,&out)){[self lost:g];return;}
    if(!_online){
        int n=_pair.count+(_pair.usb>0)+(_manual[0]!=0);
        if(n)_last=(_last+_attempt)%n;
        _attempt=0;_online=YES;_hint=nil;[self keepAlive:g];
    }
    if(state!=_state || _rev!=revision){
        if(_state!=state)_hint=nil;
        [self dismiss];_pending=0;_request++;
    }
    if(state!=0 && _preview){
        _preview=0;_previewID++;
        if(_showing){_showing=NO;[_animation invalidate];_animation=nil;_icon.frameCenterRotation=0;_window.level=NSNormalWindowLevel;}
    }
    if((state==1 || state==2) && (_state!=state || _rev==0)){
        _guard=YES;NSUInteger key=++_guardKey;
        later(.65,^{if(key==self->_guardKey){self->_guard=NO;[self render];}});
    }
    _state=state;_out=out;_rev=revision;[self render];
}
- (void)read:(NSUInteger)g{
    if(g!=_generation || !_conn)return;
    nw_connection_receive(_conn,1,2048,^(dispatch_data_t data,nw_content_context_t ctx,bool final,nw_error_t err){
        (void)ctx;
        if(g!=self->_generation)return;
        if(data){
            const void *raw=NULL;size_t len=0;
            dispatch_data_t __attribute__((objc_precise_lifetime)) flat=dispatch_data_create_map(data,&raw,&len);
            if(!flat){[self lost:g];return;}
            const unsigned char *p=raw;
            for(size_t i=0;i<len && g==self->_generation;i++){
                if(p[i]=='\n'){
                    self->_partial[self->_used]=0;self->_used=0;
                    [self receiveLine:self->_partial run:g];
                }else if(p[i]<32 || p[i]>126 || self->_used>=sizeof(self->_partial)-1){
                    [self lost:g];return;
                }else self->_partial[self->_used++]=p[i];
            }
        }
        if(err || final)[self lost:g];else [self read:g];
    });
}
- (void)sendAction:(NSString*)action rev:(unsigned long long)rev generation:(NSUInteger)g number:(NSString*)number{
    if(!_online || _preview || rev!=_rev || g!=_generation || _pending || _guard)return;
    _pending=1;NSUInteger r=++_request;
    [self write:[NSString stringWithFormat:@"%@ %llu%@",action,rev,number?[NSString stringWithFormat:@" %@",number]:@""]];
    [self hint:@"Waiting for the phone…"];
    later(6,^{
        if(self->_request==r && self->_pending){
            [self lost:g];[self hint:@"No confirmation. Check the phone.\nThe request will not be repeated."];
        }
    });
}
- (void)dialog:(NSString*)title info:(NSString*)text field:(NSTextField*)field action:(NSString*)action completion:(dispatch_block_t)done{
    if(_sheet)return;
    NSAlert *a=[NSAlert new];a.messageText=title;a.informativeText=text;
    if(field)a.accessoryView=field;
    [a addButtonWithTitle:action];[a addButtonWithTitle:@"Cancel"];_sheet=a;
    [a beginSheetModalForWindow:_window completionHandler:^(NSInteger code){
        self->_sheet=nil;
        if(code==NSAlertFirstButtonReturn)done();
    }];
    if(field)[a.window makeFirstResponder:field];
}
- (void)address:(id)sender{
    NSTextField *entry=[[NSTextField alloc]initWithFrame:NSMakeRect(0,0,320,26)];
    entry.stringValue=str(_manual);entry.placeholderString=@"IPv6 or local Wi-Fi address";
    [self dialog:@"Phone address" info:@"Copy the current IP from your phone. Enter the address alone, without brackets or a port. Clear to use the addresses saved at pairing." field:entry action:@"Save" completion:^{
        NSString *value=entry.stringValue;
        if(value.length && !address(value.UTF8String)){[self hint:@"Enter a global or private IPv6 address,\nor a private Wi-Fi IPv4 address."];return;}
        int fd=open(cfg(@"address").UTF8String,O_WRONLY|O_CREAT|O_TRUNC|O_NOFOLLOW,0600);
        if(fd<0){[self hint:@"Cannot save. Run the USB installer again."];return;}
        const char *raw=value.UTF8String;ssize_t n=write(fd,raw,strlen(raw));close(fd);
        if(n!=(ssize_t)strlen(raw)){[self hint:@"Could not save the address."];return;}
        [self reset:nil];
    }];
}
- (void)dial{
    if(!_out){[self hint:@"Turn on “Allow outgoing mobile calls”\nin CallDock Link on Android."];return;}
    unsigned long long rev=_rev;NSUInteger g=_generation;
    NSTextField *entry=[[NSTextField alloc]initWithFrame:NSMakeRect(0,0,270,26)];
    entry.placeholderString=@"10-digit Indian mobile or +91";
    [self dialog:@"Call from your SIM" info:@"Enter a regular Indian mobile number. For emergencies use your phone directly." field:entry action:@"Review" completion:^{
        char normal[16];
        if(!mobile(entry.stringValue.UTF8String,normal)){[self hint:@"Use a 10-digit Indian mobile number,\nwith an optional +91."];return;}
        NSString *number=str(normal);
        later(.15,^{
            if(self->_rev!=rev || self->_generation!=g || !self->_online)return;
            [self dialog:[NSString stringWithFormat:@"Call %@?",number] info:@"This places a real call on your phone. Its microphone may turn on where it is. Audio stays there. Carrier charges may apply." field:nil action:@"Place call" completion:^{
                [self sendAction:@"DIAL" rev:rev generation:g number:number];
            }];
        });
    }];
}
- (void)preview:(id)sender{
    if(_sheet || _pending || (_online && _state!=0))return;
    _preview=1;_hint=nil;int key=++_previewID;[self render];
    later(17,^{if(key==self->_previewID){self->_preview=0;[self render];}});
}
- (void)left:(id)sender{
    if(_preview){_preview=0;_previewID++;[self render];return;}
    if(!_online || _state==0){[self preview:nil];return;}
    if(_state==1)[self sendAction:@"DECLINE" rev:_rev generation:_generation number:nil];
    else [_window orderOut:nil];
}
- (void)right:(id)sender{
    if(_preview){_preview=_preview==1?2:0;[self render];return;}
    if(!_online){[self reset:nil];return;}
    if(_state==0){[self dial];return;}
    unsigned long long rev=_rev;NSUInteger g=_generation;
    if(_state==1)[self dialog:@"Answer on your Realme?" info:@"The caller may hear people near your phone. You won’t hear or speak through this Mac." field:nil action:@"Answer on phone" completion:^{
        [self sendAction:@"ANSWER" rev:rev generation:g number:nil];
    }];
    if(_state==2)[self sendAction:@"END" rev:rev generation:g number:nil];
}
@end
static Mac *controller;
int main(void){
    @autoreleasepool {
        NSApplication *app=NSApplication.sharedApplication;
        [app setActivationPolicy:NSApplicationActivationPolicyRegular];
        controller=[Mac new];app.delegate=controller;[app run];
    }
    return 0;
}
