// Checked execution samples only: fragment LOD queries and CPU-encoded ICBs.
// Exit 0=checked pass, 1=failure, 77=unavailable. Run with a hard process timeout.
#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#import <objc/runtime.h>
#include <math.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>

static const char *currentStage = "startup";
static void stage(const char *name) { currentStage = name; printf("STAGE %s\n", name); }
static int failure(NSError *error, const char *detail) {
    fprintf(stderr, "FAIL stage=%s detail=%s error=%s\n", currentStage, detail,
            error ? error.description.UTF8String : "none supplied");
    return 1;
}
static int unavailable(const char *detail) {
    printf("SKIP stage=%s detail=%s\n", currentStage, detail);
    return 77;
}
static id<MTLLibrary> library(id<MTLDevice> d, NSString *source) {
    NSError *error = nil;
    id<MTLLibrary> lib = [d newLibraryWithSource:source options:nil error:&error];
    if (!lib) failure(error, "shader compilation");
    return lib;
}
static BOOL complete(id<MTLCommandBuffer> cb) {
    stage("submit/wait");
    [cb commit];
    [cb waitUntilCompleted]; // The test harness must impose a hard process deadline.
    printf("COMMAND status=%lu error=%s\n", (unsigned long)cb.status,
           cb.error ? cb.error.description.UTF8String : "none");
    return cb.status == MTLCommandBufferStatusCompleted && !cb.error;
}

static int lodQuery(id<MTLDevice> d) {
    stage("compile-fragment-lod-query");
    // Do not skip on supportsQueryTextureLOD: the false-negative getter is tested.
    id<MTLLibrary> lib = library(d, @"#include <metal_stdlib>\nusing namespace metal;\n"
        "struct V { float4 position [[position]]; float2 uv; };\n"
        "vertex V vs(uint i [[vertex_id]]) { float2 p[3]={float2(-1,-1),float2(3,-1),float2(-1,3)}; V v; v.position=float4(p[i],0,1); v.uv=(p[i]+1)*0.5; return v; }\n"
        "fragment float4 fs(V v [[stage_in]],texture2d<float> t [[texture(0)]]) {\n"
        "constexpr sampler s(coord::normalized,address::clamp_to_edge,filter::nearest,mip_filter::nearest);\n"
        "return float4(t.calculate_clamped_lod(s,v.uv),t.calculate_unclamped_lod(s,v.uv),t.sample(s,v.uv,level(2.0)).x,1); }\n");
    if (!lib) return 1;
    stage("render-pipeline");
    MTLRenderPipelineDescriptor *pd = [MTLRenderPipelineDescriptor new];
    pd.vertexFunction = [lib newFunctionWithName:@"vs"];
    pd.fragmentFunction = [lib newFunctionWithName:@"fs"];
    if (!pd.vertexFunction || !pd.fragmentFunction) return failure(nil, "missing render functions");
    pd.colorAttachments[0].pixelFormat = MTLPixelFormatRGBA32Float;
    NSError *error = nil;
    id<MTLRenderPipelineState> ps = [d newRenderPipelineStateWithDescriptor:pd error:&error];
    if (!ps) return failure(error, "render pipeline");
    stage("resources");
    MTLTextureDescriptor *inputDesc = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatR32Float width:16 height:16 mipmapped:YES];
    inputDesc.storageMode = MTLStorageModeShared;
    inputDesc.usage = MTLTextureUsageShaderRead;
    id<MTLTexture> input = [d newTextureWithDescriptor:inputDesc];
    if (!input) return failure(nil, "input texture allocation");
    for (NSUInteger mip = 0; mip < input.mipmapLevelCount; ++mip) {
        NSUInteger width = 16 >> mip;
        float pixels[256];
        for (NSUInteger i = 0; i < width*width; ++i) pixels[i] = (float)(mip+1)/10.0f;
        [input replaceRegion:MTLRegionMake2D(0,0,width,width) mipmapLevel:mip
                  withBytes:pixels bytesPerRow:width*sizeof(float)];
    }
    MTLTextureDescriptor *targetDesc = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA32Float width:4 height:4 mipmapped:NO];
    targetDesc.storageMode = MTLStorageModeShared;
    targetDesc.usage = MTLTextureUsageRenderTarget;
    id<MTLTexture> target = [d newTextureWithDescriptor:targetDesc];
    id<MTLCommandQueue> q = [d newCommandQueue];
    id<MTLCommandBuffer> cb = [q commandBuffer];
    if (!target || !q || !cb) return failure(nil, "target/queue/command buffer allocation");
    float output[16][4];
    for (unsigned i = 0; i < 16; ++i)
        for (unsigned c = 0; c < 4; ++c) output[i][c] = -123;
    [target replaceRegion:MTLRegionMake2D(0,0,4,4) mipmapLevel:0
               withBytes:output bytesPerRow:4*4*sizeof(float)];
    MTLRenderPassDescriptor *rp = [MTLRenderPassDescriptor renderPassDescriptor];
    rp.colorAttachments[0].texture = target;
    rp.colorAttachments[0].loadAction = MTLLoadActionClear;
    rp.colorAttachments[0].storeAction = MTLStoreActionStore;
    rp.colorAttachments[0].clearColor = MTLClearColorMake(-123,-123,-123,-123);
    stage("render-encoder");
    id<MTLRenderCommandEncoder> enc = [cb renderCommandEncoderWithDescriptor:rp];
    if (!enc) return failure(nil, "render encoder");
    [enc setRenderPipelineState:ps];
    [enc setFragmentTexture:input atIndex:0];
    [enc drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3];
    [enc endEncoding];
    if (!complete(cb)) return failure(cb.error, "render GPU completion");
    stage("readback");
    [target getBytes:output bytesPerRow:4*4*sizeof(float)
         fromRegion:MTLRegionMake2D(0,0,4,4) mipmapLevel:0];
    // UV changes by 1/4 per pixel on a 16-wide texture: log2(16/4) = 2.
    const float expected[4] = {2,2,0.3f,1};
    BOOL ok = YES;
    for (unsigned i = 0; i < 16; ++i) {
        printf("CHECK pixel=%u expected=(2,2,0.3,1) actual=(%g,%g,%g,%g)\n",
               i,output[i][0],output[i][1],output[i][2],output[i][3]);
        for (unsigned c = 0; c < 4; ++c)
            ok &= isfinite(output[i][c]) && fabsf(output[i][c]-expected[c]) < 0.05f;
    }
    printf("%s fragment LOD queries full-readback=16 (fragment subset only)\n", ok?"PASS":"FAIL");
    return ok ? 0 : 1;
}

static int indirect(id<MTLDevice> d) {
    stage("create-ICB");
    SEL make = @selector(newIndirectCommandBufferWithDescriptor:maxCommandCount:options:);
    if (![d respondsToSelector:make]) return unavailable("ICB creation API absent");
    MTLIndirectCommandBufferDescriptor *desc = [MTLIndirectCommandBufferDescriptor new];
    desc.commandTypes = MTLIndirectCommandTypeConcurrentDispatch;
    desc.inheritPipelineState = NO; desc.inheritBuffers = NO; desc.maxKernelBufferBindCount = 1;
    id<MTLIndirectCommandBuffer> icb = [d newIndirectCommandBufferWithDescriptor:desc maxCommandCount:1 options:MTLResourceStorageModeShared];
    printf("ICB creation=%s class=%s (no NSError parameter)\n", icb?"OK":"nil", icb?object_getClassName(icb):"nil");
    if (!icb) return failure(nil, "ICB creation returned nil");
    stage("compile");
    id<MTLLibrary> lib = library(d, @"#include <metal_stdlib>\nusing namespace metal;\nkernel void probe(device uint *out [[buffer(0)]],uint i [[thread_position_in_grid]]) { out[i]=i*3+7; }\n");
    if (!lib) return 1;
    stage("pipeline");
    MTLComputePipelineDescriptor *pd = [MTLComputePipelineDescriptor new];
    pd.computeFunction = [lib newFunctionWithName:@"probe"];
    if (!pd.computeFunction) return failure(nil, "missing kernel");
    pd.supportIndirectCommandBuffers = YES;
    NSError *error = nil;
    id<MTLComputePipelineState> ps = [d newComputePipelineStateWithDescriptor:pd options:MTLPipelineOptionNone reflection:nil error:&error];
    if (!ps) return failure(error, "ICB pipeline creation");
    stage("encode-ICB");
    const uint32_t initial[4] = {0xdeadbeef,0xdeadbeef,0xdeadbeef,0xdeadbeef};
    id<MTLBuffer> dst = [d newBufferWithBytes:initial length:sizeof(initial) options:MTLResourceStorageModeShared];
    if (!dst || !dst.contents) return failure(nil, "output allocation");
    id<MTLIndirectComputeCommand> command = [icb indirectComputeCommandAtIndex:0];
    if (!command) return failure(nil, "indirect command unavailable");
    [command setComputePipelineState:ps]; [command setKernelBuffer:dst offset:0 atIndex:0];
    [command concurrentDispatchThreadgroups:MTLSizeMake(1,1,1) threadsPerThreadgroup:MTLSizeMake(4,1,1)];
    id<MTLCommandQueue> q = [d newCommandQueue];
    id<MTLCommandBuffer> cb = [q commandBuffer];
    id<MTLComputeCommandEncoder> enc = [cb computeCommandEncoder];
    if (!q || !cb || !enc) return failure(nil, "queue/command buffer/encoder");
    stage("execute-ICB");
    [enc useResource:dst usage:MTLResourceUsageWrite];
    [enc executeCommandsInBuffer:icb withRange:NSMakeRange(0,1)];
    [enc endEncoding];
    if (!complete(cb)) return failure(cb.error, "ICB GPU completion");
    stage("readback");
    const uint32_t *out = dst.contents;
    BOOL ok = YES;
    for (unsigned i = 0; i < 4; ++i) {
        printf("CHECK i=%u expected=%u actual=%u\n", i,i*3+7,out[i]);
        ok &= out[i] == i*3+7;
    }
    printf("%s CPU-encoded ICB compute dispatch full-readback=4; indirect-render=UNTESTED GPU-written-ICB=UNTESTED\n", ok?"PASS":"FAIL");
    return ok ? 0 : 1;
}

int main(int argc, const char **argv) {
    setvbuf(stdout, NULL, _IONBF, 0);
    if (argc != 2 || (strcmp(argv[1], "lod-query") && strcmp(argv[1], "icb"))) {
        fprintf(stderr, "usage: %s lod-query|icb\n", argv[0]);
        return 1;
    }
    @autoreleasepool {
        @try {
            stage("device");
            id<MTLDevice> d = MTLCreateSystemDefaultDevice();
            if (!d) return unavailable("no Metal device");
            printf("device=%s class=%s supportsQueryTextureLOD=%d Apple9=%d Metal3=%d\n",
                   d.name.UTF8String,object_getClassName(d),d.supportsQueryTextureLOD,
                   [d supportsFamily:(MTLGPUFamily)1009],[d supportsFamily:(MTLGPUFamily)5001]);
            return !strcmp(argv[1], "lod-query") ? lodQuery(d) : indirect(d);
        } @catch (NSException *exception) {
            fprintf(stderr, "FAIL stage=%s exception=%s reason=%s\n", currentStage,
                    exception.name.UTF8String,exception.reason.UTF8String);
            return 1;
        }
    }
}
