#import <AVFoundation/AVFoundation.h>
#import <VideoToolbox/VideoToolbox.h>
static int frames;
static void output(void *a,void *b,OSStatus s,VTDecodeInfoFlags flags,CVImageBufferRef img,CMTime pts,CMTime d){
    if(s || !img || CVPixelBufferLockBaseAddress(img,kCVPixelBufferLock_ReadOnly)) { printf("bad callback %d\n",s); return; }
    unsigned hash=0;
    if(CVPixelBufferGetPlaneCount(img)){
        unsigned char *p=CVPixelBufferGetBaseAddressOfPlane(img,0);
        for(int i=0;i<CVPixelBufferGetHeightOfPlane(img,0);i++,p+=CVPixelBufferGetBytesPerRowOfPlane(img,0))
            for(int j=0;j<CVPixelBufferGetWidthOfPlane(img,0);j++) hash=hash*31+p[j];
    }
    printf("%.4f %zux%zu Y=%08x\n",CMTimeGetSeconds(pts),CVPixelBufferGetWidth(img),CVPixelBufferGetHeight(img),hash);
    CVPixelBufferUnlockBaseAddress(img,kCVPixelBufferLock_ReadOnly);
    frames++;
}
int main(int argc,char **argv){ @autoreleasepool {
    setbuf(stdout,NULL);
    AVAsset *asset=[AVURLAsset URLAssetWithURL:[NSURL fileURLWithPath:@(argv[1])] options:nil];
    AVAssetTrack *track=[asset tracksWithMediaType:AVMediaTypeVideo].firstObject;
    if(!track) return 1;
    AVAssetReader *r=[AVAssetReader assetReaderWithAsset:asset error:nil];
    AVAssetReaderTrackOutput *o=[AVAssetReaderTrackOutput assetReaderTrackOutputWithTrack:track outputSettings:nil];
    [r addOutput:o]; if(![r startReading]) return 2;
    CMSampleBufferRef sample=[o copyNextSampleBuffer];
    while(sample && !CMSampleBufferGetNumSamples(sample)){CFRelease(sample);sample=[o copyNextSampleBuffer];}
    if(!sample) return 3;
    CMFormatDescriptionRef fmt=CMSampleBufferGetFormatDescription(sample);
    OSType codec=CMFormatDescriptionGetMediaSubType(fmt);
    printf("codec=%08x AV1=%d\n",codec,codec==kCMVideoCodecType_AV1);
    NSDictionary *spec=@{(__bridge id)kVTVideoDecoderSpecification_EnableHardwareAcceleratedVideoDecoder:@(strcmp(argv[2],"disable")!=0),(__bridge id)kVTVideoDecoderSpecification_RequireHardwareAcceleratedVideoDecoder:@(!strcmp(argv[2],"require"))};
    VTDecompressionSessionRef session=NULL;
    VTDecompressionOutputCallbackRecord cb={output,NULL};
    OSStatus s=VTDecompressionSessionCreate(NULL,fmt,(__bridge CFDictionaryRef)spec,NULL,&cb,&session);
    printf("create=%d\n",s); if(s) return 4;
    double start=CFAbsoluteTimeGetCurrent(); int n=0;
    do {
        if(!CMSampleBufferGetNumSamples(sample)){CFRelease(sample);continue;}
        n++; s=VTDecompressionSessionDecodeFrame(session,sample,0,NULL,NULL);
        CFRelease(sample); if(s){printf("decode=%d\n",s);break;}
    } while((sample=[o copyNextSampleBuffer]));
    OSStatus finish=VTDecompressionSessionFinishDelayedFrames(session);
    OSStatus wait=VTDecompressionSessionWaitForAsynchronousFrames(session);
    printf("input=%d frames=%d finish=%d wait=%d elapsed_ms=%.2f\n",n,frames,finish,wait,1000*(CFAbsoluteTimeGetCurrent()-start));
    CFTypeRef hw=NULL;
    s=VTSessionCopyProperty(session,kVTDecompressionPropertyKey_UsingHardwareAcceleratedVideoDecoder,NULL,&hw);
    printf("property=%d HW=%d\n",s,hw?CFBooleanGetValue(hw):-1);
    VTDecompressionSessionInvalidate(session); CFRelease(session);
    return frames==15?0:5;
}}
