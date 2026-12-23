#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#include <stdio.h>

// Fixed workload: repeated blit submissions, empty submissions, full readback.
// This exercises command storage, not advanced-family feature completeness.
int main(void) {
    @autoreleasepool {
        setvbuf(stdout, NULL, _IONBF, 0);
        id<MTLDevice> d = MTLCreateSystemDefaultDevice();
        if (!d) return 99;
        id<MTLBuffer> buf = [d newBufferWithLength:4096 options:MTLResourceStorageModeShared];
        id<MTLCommandQueue> q = [d newCommandQueue];
        if (!buf || !q) return 1;
        const unsigned submissions = 64, fills = 2048;
        for (unsigned s = 0; s < submissions; ++s) {
            @autoreleasepool {
                id<MTLCommandBuffer> cb = [q commandBuffer];
                id<MTLBlitCommandEncoder> enc = [cb blitCommandEncoder];
                if (!cb || !enc) return 2;
                uint8_t value = (uint8_t)(s + 1);
                for (unsigned i = 0; i < fills; ++i)
                    [enc fillBuffer:buf range:NSMakeRange(0, buf.length) value:value];
                [enc endEncoding];
                [cb commit]; [cb waitUntilCompleted];
                if (cb.status != MTLCommandBufferStatusCompleted || cb.error) {
                    printf("STRESS FAIL submission=%u error=%s\n", s, cb.error.description.UTF8String ?: "incomplete");
                    return 3;
                }
                const uint8_t *bytes = buf.contents;
                if (!bytes) return 4;
                for (NSUInteger i = 0; i < buf.length; ++i)
                    if (bytes[i] != value) { printf("STRESS FAIL readback submission=%u byte=%lu\n", s, (unsigned long)i); return 5; }
            }
        }
        for (unsigned i = 0; i < 2; ++i) {
            id<MTLCommandBuffer> cb = [q commandBuffer];
            if (!cb) return 6;
            [cb commit]; [cb waitUntilCompleted];
            if (cb.status != MTLCommandBufferStatusCompleted || cb.error) return 7;
        }
        printf("STRESS PASS submissions=%u fills=%u empty=2 full-readbacks=%u\n",
               submissions, submissions * fills, submissions);
        return 0;
    }
}
