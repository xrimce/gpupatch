// CPU-encoded indirect compute execution + complete readback, not GPU-written ICB.
// Build: clang -Wall -Wextra -Werror -fobjc-arc -O2 -framework Foundation -framework Metal icb_probe.m -o icb_probe
// Run in an isolated process with an external hard deadline.
#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#import <objc/runtime.h>
#include <stdint.h>
#include <stdio.h>

static const char *stage="startup";
#define STAGE(name) do { stage=(name); printf("STAGE %s\n",stage); } while (0)
static int failure(NSError *error, const char *detail) {
    fprintf(stderr,"ICB FAIL stage=%s detail=%s error=%s\n",stage,detail,
            error ? error.description.UTF8String : "none supplied");
    return 1;
}

int main(void) {
    setvbuf(stdout,NULL,_IONBF,0);
    @autoreleasepool {
        @try {
            STAGE("device");
            id<MTLDevice> d=MTLCreateSystemDefaultDevice();
            if (!d) { printf("SKIP no Metal device\n"); return 77; }
            printf("device=%s class=%s supportsQueryTextureLOD=%d Apple9=%d Metal3=%d\n",
                   d.name.UTF8String,object_getClassName(d),d.supportsQueryTextureLOD,
                   [d supportsFamily:(MTLGPUFamily)1009],[d supportsFamily:(MTLGPUFamily)5001]);
            STAGE("create-ICB");
            SEL make=@selector(newIndirectCommandBufferWithDescriptor:maxCommandCount:options:);
            if (![d respondsToSelector:make]) { printf("SKIP ICB API absent\n"); return 77; }
            MTLIndirectCommandBufferDescriptor *desc=[MTLIndirectCommandBufferDescriptor new];
            desc.commandTypes=MTLIndirectCommandTypeConcurrentDispatch;
            desc.inheritPipelineState=NO; desc.inheritBuffers=NO; desc.maxKernelBufferBindCount=1;
            id<MTLIndirectCommandBuffer> icb=[d newIndirectCommandBufferWithDescriptor:desc maxCommandCount:1 options:MTLResourceStorageModeShared];
            printf("ICB creation=%s class=%s (no NSError parameter)\n",icb?"OK":"nil",icb?object_getClassName(icb):"nil");
            if (!icb) return failure(nil,"ICB creation returned nil");
            STAGE("compile");
            NSError *error=nil;
            id<MTLLibrary> lib=[d newLibraryWithSource:@"#include <metal_stdlib>\nusing namespace metal;\nkernel void probe(device uint *out [[buffer(0)]],uint i [[thread_position_in_grid]]) { out[i]=i*3+7; }\n" options:nil error:&error];
            if (!lib) return failure(error,"shader compilation");
            id<MTLFunction> fn=[lib newFunctionWithName:@"probe"];
            if (!fn) return failure(nil,"missing kernel");
            STAGE("pipeline");
            MTLComputePipelineDescriptor *pd=[MTLComputePipelineDescriptor new];
            pd.computeFunction=fn; pd.supportIndirectCommandBuffers=YES;
            id<MTLComputePipelineState> ps=[d newComputePipelineStateWithDescriptor:pd options:MTLPipelineOptionNone reflection:nil error:&error];
            if (!ps) return failure(error,"ICB pipeline creation");
            STAGE("encode-ICB");
            const uint32_t initial[4]={0xdeadbeef,0xdeadbeef,0xdeadbeef,0xdeadbeef};
            id<MTLBuffer> dst=[d newBufferWithBytes:initial length:sizeof(initial) options:MTLResourceStorageModeShared];
            if (!dst || !dst.contents) return failure(nil,"output allocation");
            id<MTLIndirectComputeCommand> command=[icb indirectComputeCommandAtIndex:0];
            if (!command) return failure(nil,"indirect command unavailable");
            [command setComputePipelineState:ps]; [command setKernelBuffer:dst offset:0 atIndex:0];
            [command concurrentDispatchThreadgroups:MTLSizeMake(1,1,1) threadsPerThreadgroup:MTLSizeMake(4,1,1)];
            id<MTLCommandQueue> q=[d newCommandQueue];
            id<MTLCommandBuffer> cb=[q commandBuffer];
            id<MTLComputeCommandEncoder> enc=[cb computeCommandEncoder];
            if (!q || !cb || !enc) return failure(nil,"queue/command buffer/encoder");
            STAGE("execute-ICB");
            [enc useResource:dst usage:MTLResourceUsageWrite];
            [enc executeCommandsInBuffer:icb withRange:NSMakeRange(0,1)];
            [enc endEncoding]; [cb commit]; [cb waitUntilCompleted];
            printf("COMMAND status=%lu error=%s\n",(unsigned long)cb.status,cb.error?cb.error.description.UTF8String:"none");
            if (cb.status!=MTLCommandBufferStatusCompleted || cb.error) return failure(cb.error,"GPU execution");
            STAGE("readback");
            const uint32_t *out=dst.contents;
            BOOL ok=YES;
            for (unsigned i=0;i<4;++i) {
                printf("CHECK i=%u expected=%u actual=%u\n",i,i*3+7,out[i]);
                ok &= out[i]==i*3+7;
            }
            printf("%s CPU-encoded ICB compute dispatch full-readback=4; indirect-render=UNTESTED GPU-written-ICB=UNTESTED\n",ok?"PASS":"FAIL");
            return ok?0:1;
        } @catch (NSException *exception) {
            fprintf(stderr,"ICB EXCEPTION stage=%s name=%s reason=%s\n",stage,exception.name.UTF8String,exception.reason.UTF8String);
            return 1;
        }
    }
}
