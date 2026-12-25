// Isolated VideoToolbox capability/session/decode probe; no driver modification.
#import <Foundation/Foundation.h>
#import <VideoToolbox/VideoToolbox.h>
#import <VideoToolbox/VTUtilities.h>
#import <CoreMedia/CoreMedia.h>
#import <CoreVideo/CoreVideo.h>
#include <dlfcn.h>
#include <mach/mach_time.h>
#include <stdatomic.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static int failures;
static void fourcc(uint32_t value, char text[5]) {
    text[0]=(char)(value>>24); text[1]=(char)(value>>16);
    text[2]=(char)(value>>8); text[3]=(char)value; text[4]=0;
}
static const char *codecName(CMVideoCodecType codec) {
    if (codec==kCMVideoCodecType_AV1) return "AV1";
    if (codec==kCMVideoCodecType_HEVC) return "HEVC";
    if (codec==kCMVideoCodecType_H264) return "H264";
    return "unknown";
}
static void inspectSession(const char *label, VTDecompressionSessionRef session) {
    CFTypeRef value = NULL;
    OSStatus status = VTSessionCopyProperty(session,
        kVTDecompressionPropertyKey_UsingHardwareAcceleratedVideoDecoder, NULL, &value);
    const char *shown = value && CFGetTypeID(value)==CFBooleanGetTypeID() ?
        (CFBooleanGetValue((CFBooleanRef)value)?"YES":"NO") : "NULL/wrong-type";
    printf("SESSION_PROPERTY %s key=UsingHardwareAcceleratedVideoDecoder status=%d value=%s\n",
           label,(int)status,shown);
    if (value) CFRelease(value);
    value = VTSessionCopyProperty(session,kVTDecompressionPropertyKey_UsingGPURegistryID,NULL,&value);
    if (value && CFGetTypeID(value)==CFNumberGetTypeID()) {
        int64_t gpu=0;CFNumberGetValue((CFNumberRef)value,kCFNumberLongLongType,&gpu);
        printf("SESSION_PROPERTY %s key=UsingGPURegistryID status=%d value=%lld\n",label,(int)status,(long long)gpu);
    } else {
        printf("SESSION_PROPERTY %s key=UsingGPURegistryID value=NULL/typeID=%lu\n",label,
               value?(unsigned long)CFGetTypeID(value):0UL);
    }
    if (value) CFRelease(value);
}

typedef struct DecodeState {
    atomic_int callbacks;
    atomic_int successes;
    atomic_int dropped;
    atomic_int empty;
    atomic_int callbackErrors;
    OSStatus lastStatus;
    size_t firstNonEmpty;
    int formats[8];
    int formatCount;
} DecodeState;

static void output(void *context, void *source, OSStatus status, VTDecodeInfoFlags info,
                   CVImageBufferRef image, CMTime pts, CMTime duration) {
    (void)source; (void)pts; (void)duration;
    DecodeState *state=context;
    atomic_fetch_add(&state->callbacks,1);
    if (status) {state->lastStatus=status;atomic_fetch_add(&state->callbackErrors,1);}
    if ((info & kVTDecodeInfo_FrameDropped) || !image || status) {
        atomic_fetch_add(&state->dropped,1);
        printf("DECODE_OUTPUT callback=%d status=%d dropped=%d image=%s\n",
               atomic_load(&state->callbacks),(int)status,(int)!!(info&kVTDecodeInfo_FrameDropped),image?"present":"NULL");
        return;
    }
    atomic_fetch_add(&state->successes,1);
    size_t width=CVPixelBufferGetWidth(image),height=CVPixelBufferGetHeight(image);
    size_t planes=CVPixelBufferGetPlaneCount(image);
    OSType format=CVPixelBufferGetPixelFormatType(image);
    if (state->formatCount<8) state->formats[state->formatCount++]=(int)format;
    CVPixelBufferLockBaseAddress(image,kCVPixelBufferLock_ReadOnly);
    size_t nonempty=0;
    uint64_t hash=1469598103934665603ULL;
    const uint8_t *row=CVPixelBufferGetBaseAddressOfPlane(image,0);
    size_t stride=CVPixelBufferGetBytesPerRowOfPlane(image,0);
    if (row) {
        for (size_t x=0;x<stride && x<width*4;++x) {hash^=row[x];hash*=1099511628211ULL;}
        for (size_t y=0;y<height;++y) for (size_t x=0;x<width;++x)
            if (row[y*stride+x]) ++nonempty;
    }
    CVPixelBufferUnlockBaseAddress(image,kCVPixelBufferLock_ReadOnly);
    if (!nonempty) atomic_fetch_add(&state->empty,1);
    if (!state->firstNonEmpty) state->firstNonEmpty=nonempty;
    char name[5];fourcc(format,name);
    printf("DECODE_OUTPUT callback=%d status=0 dropped=0 format=%s size=%zux%zu planes=%zu nonzero_luma_first_plane_bytes=%zu luma_hash=%016llx\n",
           atomic_load(&state->callbacks),name,width,height,planes,nonempty,(unsigned long long)hash);
}

static void decodeFile(const char *path, CMVideoCodecType codec, const char *label,
                       VTDecompressionSessionRef session) {
    FILE *f=fopen(path,"rb");
    if (!f) {printf("FAIL %s cannot open IVF %s\n",label,path);++failures;return;}
    unsigned char header[32];
    if (fread(header,1,32,f)!=32 || memcmp(header,"DKIF",4)) {fclose(f);printf("FAIL invalid IVF header\n");++failures;return;}
    unsigned width=header[12]|header[13]<<8,height=header[14]|header[15]<<8;
    char actualCodec[5];memcpy(actualCodec,header+8,4);actualCodec[4]=0;
    printf("IVF %s width=%u height=%u fourcc=%s\n",path,width,height,actualCodec);
    unsigned char **frames=NULL;uint32_t *sizes=NULL;unsigned n=0,capacity=0;
    for (;;) {
        uint32_t size;unsigned char frameHeader[12];
        if (fread(frameHeader,1,12,f)!=12) break;
        if (fread(&size,1,4,f)!=4 || size>16*1024*1024) {printf("FAIL IVF frame header\n");fclose(f);++failures;goto done;}
        if (n==capacity) {
            capacity=capacity?capacity*2:16;
            frames=realloc(frames,capacity*sizeof(*frames));sizes=realloc(sizes,capacity*sizeof(*sizes));
        }
        if (!frames || !sizes) {printf("FAIL IVF allocation\n");fclose(f);++failures;goto done;}
        frames[n]=malloc(size);
        if (!frames[n] || fread(frames[n],1,size,f)!=size) {printf("FAIL IVF frame body\n");fclose(f);++failures;goto done;}
        sizes[n]=size;++n;
    }
    fclose(f);
    if (!n) {printf("FAIL zero IVF frames\n");++failures;goto done;}
    printf("IVF frames=%u\n",n);
    unsigned frameErrors=0,decodeErrors=0;
    CFDictionaryRef extensions=CFDictionaryCreate(NULL,NULL,NULL,0,&kCFTypeDictionaryKeyCallBacks,&kCFTypeDictionaryValueCallBacks);
    CMVideoFormatDescriptionRef description=NULL;
    OSStatus status=CMVideoFormatDescriptionCreate(NULL,codec,width,height,extensions,&description);
    CFRelease(extensions);
    printf("OPERATION CMVideoFormatDescriptionCreate %s OSStatus=%d\n",label,(int)status);
    if (status || !description) {printf("FAIL format description create for %s\n",label);++failures;goto done;}
    DecodeState state;
    memset(&state,0,sizeof(state));
    atomic_init(&state.callbacks,0);atomic_init(&state.successes,0);atomic_init(&state.dropped,0);
    atomic_init(&state.empty,0);atomic_init(&state.callbackErrors,0);
    static CFStringRef keys[1];static CFBooleanRef values[1];
    static CFDictionaryRef attrs;
    static dispatch_once_t once;
    dispatch_once(&once,^{
        keys[0]=kCVPixelBufferPixelFormatTypeKey;
        values[0]=kCFBooleanTrue;
        attrs=CFDictionaryCreate(NULL,(const void **)keys,(const void **)values,0,
            &kCFTypeDictionaryKeyCallBacks,&kCFTypeDictionaryValueCallBacks);
    });
    // No destination constraint: observe the decoder's native output format.
    (void)attrs;
    VTDecompressionOutputCallbackRecord callbacks={.decompressionOutputCallback=output,.decompressionOutputRefCon=&state};
    VTDecompressionSessionRef decodeSession=NULL;
    status=VTDecompressionSessionCreate(NULL,description,NULL,NULL,&callbacks,&decodeSession);
    printf("OPERATION decode-session-from-sample %s OSStatus=%d\n",label,(int)status);
    if (status || !decodeSession) {
        printf("FAIL cannot create decode session from IVF description\n");++failures;
        CFRelease(description);goto done;
    }
    inspectSession(label,decodeSession);
    uint64_t start=mach_absolute_time();
    for (unsigned i=0;i<n;++i) {
        CMBlockBufferRef block=NULL;
        status=CMBlockBufferCreateWithMemoryBlock(NULL,(void *)frames[i],sizes[i],kCFAllocatorNull,NULL,0,sizes[i],0,&block);
        if (status || !block) {printf("FAIL block buffer frame=%u status=%d\n",i,(int)status);++frameErrors;continue;}
        CMSampleTimingInfo timing={.duration=CMTimeMake(1,15),.presentationTimeStamp=CMTimeMake((int64_t)i,15),.decodeTimeStamp=kCMTimeInvalid};
        size_t sizesArray[1]={sizes[i]};
        CMSampleBufferRef sample=NULL;
        status=CMSampleBufferCreate(NULL,block,1,NULL,NULL,description,1,1,sizesArray,1,&timing,&sample);
        CFRelease(block);
        if (status || !sample) {printf("FAIL sample buffer frame=%u status=%d\n",i,(int)status);++frameErrors;continue;}
        VTDecodeInfoFlags info=0;
        status=VTDecompressionSessionDecodeFrame(decodeSession,sample,0,NULL,&info);
        if (status) {
            printf("DECODE_CALL frame=%u status=%d info=0x%x\n",i,(int)status,(unsigned)info);++decodeErrors;
        } else if (info & kVTDecodeInfo_FrameDropped) {
            printf("DECODE_CALL frame=%u status=0 dropped=1\n",i);++frameErrors;
        }
        CFRelease(sample);
        if (status || (info&kVTDecodeInfo_FrameDropped)) break; // first failure, no retry loop
    }
    OSStatus waitStatus=VTDecompressionSessionWaitForAsynchronousFrames(decodeSession);
    double elapsed=(double)(mach_absolute_time()-start)/1e9;
    mach_timebase_info_data_t tb;mach_timebase_info(&tb);
    elapsed=elapsed*(double)tb.numer/(double)tb.denom;
    printf("DECODE_SUMMARY %s codec=%s frames=%u callbacks=%d successes=%d dropped=%d empty=%d callback_errors=%d call_errors=%u frame_setup_errors=%u wait_status=%d last_callback_status=%d elapsed_seconds=%.6f first_nonzero_bytes=%zu\n",
           label,codecName(codec),n,atomic_load(&state.callbacks),atomic_load(&state.successes),
           atomic_load(&state.dropped),atomic_load(&state.empty),atomic_load(&state.callbackErrors),
           decodeErrors,frameErrors,(int)waitStatus,(int)state.lastStatus,elapsed,state.firstNonEmpty);
    if (decodeErrors || frameErrors || waitStatus || atomic_load(&state.callbackErrors) ||
        atomic_load(&state.dropped) || atomic_load(&state.empty) ||
        atomic_load(&state.successes)!=n)
        ++failures;
    VTDecompressionSessionInvalidate(decodeSession);
    CFRelease(decodeSession);
    CFRelease(description);
done:
    for (unsigned i=0;i<n;++i) free(frames[i]);
    free(frames);free(sizes);
}

int main(int argc, const char **argv) {
    setvbuf(stdout,NULL,_IONBF,0);
    @autoreleasepool {
        printf("TARGET pid=%d name=%s\n",getpid(),getprogname());
        printf("RUNTIME OS=%s\n",[[NSProcessInfo processInfo].operatingSystemVersionString UTF8String]);
        // Optional x86 native decoder registration: explicit experiment only.
        const char *registerEnv=getenv("VT_PROBE_REGISTER_AV1");
        if (registerEnv && !strcmp(registerEnv,"1")) {
            printf("EXPERIMENT VTRegisterSupplementalVideoDecoderIfAvailable(AV1)\n");
            VTRegisterSupplementalVideoDecoderIfAvailable(kCMVideoCodecType_AV1);
        }
        const CMVideoCodecType codecs[]={kCMVideoCodecType_AV1,kCMVideoCodecType_HEVC,kCMVideoCodecType_H264};
        const char *names[]={"AV1","HEVC","H264"};
        for (unsigned i=0;i<3;++i) {
            char four[5];fourcc(codecs[i],four);
            Boolean supported=VTIsHardwareDecodeSupported(codecs[i]);
            printf("HARDWARE_SUPPORT codec=%s fourcc=%s VTIsHardwareDecodeSupported=%d\n",names[i],four,supported);
        }
        for (unsigned i=0;i<2;++i) {
            CMVideoCodecType codec=codecs[i];const char *name=names[i];char four[5];fourcc(codec,four);
            CFDictionaryRef extensions=CFDictionaryCreate(NULL,NULL,NULL,0,&kCFTypeDictionaryKeyCallBacks,&kCFTypeDictionaryValueCallBacks);
            CMVideoFormatDescriptionRef description=NULL;
            OSStatus status=CMVideoFormatDescriptionCreate(NULL,codec,320,240,extensions,&description);
            CFRelease(extensions);
            printf("FORMAT_CODE %s fourcc=%s OSStatus=%d\n",name,four,(int)status);
            if (status || !description) {++failures;continue;}
            for (unsigned hw=0;hw<2;++hw) {
                CFTypeRef keys[1];CFTypeRef values[1];
                keys[0]=kVTVideoDecoderSpecification_EnableHardwareAcceleratedVideoDecoder;
                values[0]=hw?kCFBooleanTrue:kCFBooleanFalse;
                CFDictionaryRef spec=CFDictionaryCreate(NULL,keys,values,1,
                    &kCFTypeDictionaryKeyCallBacks,&kCFTypeDictionaryValueCallBacks);
                VTDecompressionSessionRef session=NULL;
                status=VTDecompressionSessionCreate(NULL,description,spec,NULL,NULL,&session);
                printf("SESSION_CREATE codec=%s fourcc=%s enable_hw=%d OSStatus=%d created=%d\n",
                       name,four,(int)hw,(int)status,session!=NULL);
                CFRelease(spec);
                if (session) {inspectSession(name,session);
                    if (argc==2 && !strcmp(names[0],name) && hw) decodeFile(argv[1],codec,"AV1-hw-enabled",session);
                    VTDecompressionSessionInvalidate(session);CFRelease(session);
                }
            }
            CFRelease(description);
        }
        printf("SUMMARY failures=%d\n",failures);
        return failures ? 1 : 0;
    }
}
