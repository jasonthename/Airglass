#import <AppKit/AppKit.h>
#import <QuartzCore/QuartzCore.h>
#include <libavformat/avformat.h>
#include <libavcodec/avcodec.h>
#include <libswscale/swscale.h>
#include <libavutil/time.h>
#include <stdatomic.h>

static NSWindow *window;
static id latest;
static NSObject *lock;
static double lastPicture;
static BOOL first;
static pid_t parent;
static _Atomic bool closing;
static int interrupt(void *opaque) { return atomic_load(&closing); }

static void releaseData(void *ctx,const void *bytes,size_t sz) { av_free((void*)bytes); }
static CGImageRef picture(AVFrame *f, struct SwsContext **scaler) {
    int w=f->width,h=f->height;
    if(w<=0 || h<=0 || w>8192 || h>8192 || (int64_t)w*h>17000000) return NULL;
    *scaler=sws_getCachedContext(*scaler,w,h,f->format,w,h,AV_PIX_FMT_BGRA,SWS_FAST_BILINEAR,NULL,NULL,NULL);
    if(!*scaler) return NULL;
    int stride[4]={(w*4+63)&~63};
    size_t size=(size_t)stride[0]*h;
    uint8_t *data[4]={av_malloc(size)};
    if(!data[0]) return NULL;
    if(sws_scale(*scaler,(const uint8_t* const*)f->data,f->linesize,0,h,data,stride)!=h) { av_free(data[0]); return NULL; }
    CGDataProviderRef provider=CGDataProviderCreateWithData(NULL,data[0],size,releaseData);
    CGColorSpaceRef cs=CGColorSpaceCreateDeviceRGB();
    CGImageRef result=CGImageCreate(w,h,8,32,stride[0],cs,kCGBitmapByteOrder32Little|kCGImageAlphaNoneSkipFirst,provider,NULL,false,kCGRenderingIntentDefault);
    CGColorSpaceRelease(cs);
    CGDataProviderRelease(provider);
    return result;
}

static int readStream(const char *url, BOOL bench) {
    AVFormatContext *input=avformat_alloc_context();
    AVCodecContext *decoder=NULL;
    AVDictionary *opts=NULL;
    AVPacket *packet=av_packet_alloc();
    AVFrame *frame=av_frame_alloc();
    struct SwsContext *scaler=NULL;
    if(!input || !packet || !frame) return 1;
    input->interrupt_callback=(AVIOInterruptCB){interrupt,NULL};
    av_dict_set(&opts,"rtsp_transport","tcp",0);
    av_dict_set(&opts,"allowed_media_types","video",0);
    av_dict_set(&opts,"reorder_queue_size","0",0);
    av_dict_set(&opts,"protocol_whitelist","rtsp,tcp,rtp",0);
    input->max_delay=0;
    int rc=avformat_open_input(&input,url,av_find_input_format("rtsp"),&opts);
    av_dict_free(&opts);
    if(rc<0) goto done;
    int v=-1;
    for(unsigned i=0;i<input->nb_streams;i++) if(input->streams[i]->codecpar->codec_type==AVMEDIA_TYPE_VIDEO){v=i;break;}
    if(v<0) {rc=-1;goto done;}
    AVCodecParameters *params=input->streams[v]->codecpar;
    const AVCodec *codec=avcodec_find_decoder(params->codec_id);
    if(!codec || !(decoder=avcodec_alloc_context3(codec))) {rc=-1;goto done;}
    if((rc=avcodec_parameters_to_context(decoder,params))<0) goto done;
    decoder->thread_type=FF_THREAD_SLICE;
    decoder->thread_count=4;
    decoder->flags|=AV_CODEC_FLAG_LOW_DELAY;
    if((rc=avcodec_open2(decoder,codec,NULL))<0) goto done;
    BOOL synced=NO;
    while(!atomic_load(&closing) && (rc=av_read_frame(input,packet))>=0) {
        if(packet->stream_index==v) {
            if(packet->flags&AV_PKT_FLAG_KEY) synced=YES;
            int64_t start=av_gettime_relative();
            if(synced && avcodec_send_packet(decoder,packet)>=0) {
                while(avcodec_receive_frame(decoder,frame)==0) {
                    @autoreleasepool {
                        CGImageRef image=picture(frame,&scaler);
                        if(image) {
                            if(bench) {
                                printf("%lld %lld %d %d %lld\n",(long long)av_gettime(),(long long)frame->pts,frame->width,frame->height,(long long)(av_gettime_relative()-start));
                                fflush(stdout);
                                CGImageRelease(image);
                            } else {
                                @synchronized(lock) { latest=CFBridgingRelease(image); }
                            }
                        }
                    }
                    av_frame_unref(frame);
                }
            }
        }
        av_packet_unref(packet);
    }
done:
    if(bench && rc<0) fprintf(stderr,"%s\n",av_err2str(rc));
    sws_freeContext(scaler);
    av_frame_free(&frame);
    av_packet_free(&packet);
    avcodec_free_context(&decoder);
    avformat_close_input(&input);
    return rc;
}

@interface Delegate : NSObject <NSApplicationDelegate>
@end
@implementation Delegate
- (BOOL)applicationShouldTerminateAfterLastWindowClosed:(NSApplication*)sender { return YES; }
- (void)applicationWillTerminate:(NSNotification*)notification { atomic_store(&closing,true); }
- (void)applicationDidFinishLaunching:(NSNotification*)note {
    lock=[NSObject new];
    parent=getppid();
    BOOL managed=[NSProcessInfo.processInfo.arguments containsObject:@"--once"];
    window=[[NSWindow alloc] initWithContentRect:NSMakeRect(0,0,840,472) styleMask:NSWindowStyleMaskTitled|NSWindowStyleMaskClosable|NSWindowStyleMaskResizable|NSWindowStyleMaskMiniaturizable backing:NSBackingStoreBuffered defer:NO];
    window.releasedWhenClosed=NO;
    window.title=@"Airglass Direct  ·  Waiting for a video keyframe";
    window.backgroundColor=NSColor.blackColor;
    window.contentView.wantsLayer=YES;
    window.contentView.layer.contentsGravity=kCAGravityResizeAspect;
    [window center];
    [window makeKeyAndOrderFront:nil];
    [NSApp activateIgnoringOtherApps:YES];
    lastPicture=CACurrentMediaTime();
    [NSRunLoop.mainRunLoop addTimer:[NSTimer timerWithTimeInterval:1.0/60.0 repeats:YES block:^(NSTimer *timer){
        if (managed && getppid()!=parent) { [NSApp terminate:nil]; return; }
        id img=nil;
        @synchronized(lock) { img=latest; latest=nil; }
        double now=CACurrentMediaTime();
        if(img) {
            if(!first || now-lastPicture>1) window.title=@"Airglass Direct  ·  Latest frame";
            first=YES; lastPicture=now;
            [CATransaction begin]; [CATransaction setDisableActions:YES];
            window.contentView.layer.contents=img;
            [CATransaction commit];
        } else if(now-lastPicture>=2) {
            NSString *status=[NSString stringWithFormat:@"Airglass Direct  ·  %@  ·  %.0f s",first?@"No new frames":@"Waiting for video",floor(now-lastPicture)];
            if(![window.title isEqualToString:status]) window.title=status;
        }
    }] forMode:NSRunLoopCommonModes];
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INTERACTIVE,0),^{
        while(!atomic_load(&closing)) {
            readStream("rtsp://127.0.0.1:18554/live/airglass",NO);
            av_usleep(800000);
        }
    });
}
@end
int main(int argc, const char **argv) {
    @autoreleasepool {
        av_log_set_level(AV_LOG_ERROR);
        if(argc>1 && !strcmp(argv[1],"--bench")) {
            readStream(argc==4 && !strcmp(argv[2],"--test") ? argv[3] : "rtsp://127.0.0.1:18554/live/airglass",YES);
            return 0;
        }
        [NSApplication sharedApplication];
        __attribute__((objc_precise_lifetime)) Delegate *delegate=[Delegate new]; NSApp.delegate=delegate;
        [NSApp setActivationPolicy:NSApplicationActivationPolicyRegular];
        [NSApp run];
        (void)delegate;
    }
    return 0;
}
