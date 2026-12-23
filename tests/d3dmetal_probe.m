// Standalone prerequisite samples, NOT a D3DMetal or Direct3D conformance test.
// Each case runs in its own process; 77 means skipped/unavailable, not passed.
#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#import <objc/runtime.h>
#import <dispatch/dispatch.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include <math.h>

static id<MTLComputePipelineState> pipeline(id<MTLDevice> d, NSString *body) {
    NSError *error = nil;
    NSString *source = [@"#include <metal_stdlib>\nusing namespace metal;\n" stringByAppendingString:body];
    MTLCompileOptions *options = [MTLCompileOptions new];
    options.languageVersion = MTLLanguageVersion3_0;
    id<MTLLibrary> lib = [d newLibraryWithSource:source options:options error:&error];
    if (!lib) { printf("FAIL shader compile: %s\n", error.description.UTF8String); return nil; }
    id<MTLFunction> function = [lib newFunctionWithName:@"probe"];
    if (!function) { printf("FAIL missing probe function\n"); return nil; }
    id<MTLComputePipelineState> result = [d newComputePipelineStateWithFunction:function error:&error];
    if (!result) printf("FAIL pipeline: %s\n", error.description.UTF8String);
    return result;
}

static BOOL execute(id<MTLDevice> d, id<MTLComputePipelineState> ps,
                    MTLSize grid, MTLSize group, void (^bind)(id<MTLComputeCommandEncoder>)) {
    id<MTLCommandQueue> q = [d newCommandQueue];
    id<MTLCommandBuffer> cb = [q commandBuffer];
    id<MTLComputeCommandEncoder> enc = [cb computeCommandEncoder];
    if (!q || !cb || !enc) { printf("FAIL queue/command buffer/encoder\n"); return NO; }
    [enc setComputePipelineState:ps];
    bind(enc);
    [enc dispatchThreads:grid threadsPerThreadgroup:group];
    [enc endEncoding];
    dispatch_semaphore_t done = dispatch_semaphore_create(0);
    [cb addCompletedHandler:^(id<MTLCommandBuffer> completed) {
        (void)completed;
        dispatch_semaphore_signal(done);
    }];
    [cb commit];
    if (dispatch_semaphore_wait(done, dispatch_time(DISPATCH_TIME_NOW, 15 * NSEC_PER_SEC))) {
        printf("FAIL GPU completion deadline (15 seconds)\n"); return NO;
    }
    if (cb.status != MTLCommandBufferStatusCompleted || cb.error) {
        printf("FAIL GPU command: %s\n", cb.error.description.UTF8String ?: "incomplete"); return NO;
    }
    return YES;
}

static void capabilities(id<MTLDevice> d) {
#if defined(__x86_64__)
    printf("architecture=x86_64\n");
#else
    printf("architecture=arm64\n");
#endif
    printf("device=%s class=%s\n", d.name.UTF8String, object_getClassName(d));
    printf("Apple5=%d Apple7=%d Apple9=%d Metal3=%d Metal4=%d\n",
           [d supportsFamily:(MTLGPUFamily)1005], [d supportsFamily:(MTLGPUFamily)1007],
           [d supportsFamily:(MTLGPUFamily)1009], [d supportsFamily:(MTLGPUFamily)5001],
           [d supportsFamily:(MTLGPUFamily)5002]);
    printf("argumentBuffersTier=%d raw=%lu readWriteTextureTier=%lu\n",
           d.argumentBuffersSupport == MTLArgumentBuffersTier2 ? 2 : 1,
           (unsigned long)d.argumentBuffersSupport, (unsigned long)d.readWriteTextureSupport);
#define CAP(property) printf(#property "=%d\n", (int)d.property)
    CAP(hasUnifiedMemory);
    CAP(supports32BitFloatFiltering);
    CAP(supports32BitMSAA);
    CAP(supportsQueryTextureLOD);
    CAP(supportsBCTextureCompression);
    CAP(supportsPullModelInterpolation);
    CAP(supportsShaderBarycentricCoordinates);
    CAP(rasterOrderGroupsSupported);
    CAP(supportsDynamicLibraries);
    CAP(supportsRenderDynamicLibraries);
    CAP(supportsFunctionPointers);
    CAP(supportsFunctionPointersFromRender);
    CAP(supportsRaytracing);
    CAP(supportsRaytracingFromRender);
#undef CAP
    printf("maxBufferLength=%lu maxArgumentBufferSamplerCount=%lu\n",
           (unsigned long)d.maxBufferLength, (unsigned long)d.maxArgumentBufferSamplerCount);
    const char *selectors[] = {"supportsFamily:", "hostSupportsFamily:"};
    for (unsigned i = 0; i < sizeof(selectors)/sizeof(*selectors); ++i) {
        Method m = class_getInstanceMethod(object_getClass(d), sel_registerName(selectors[i]));
        printf("method=%s ABI=%s\n", selectors[i], m ? method_getTypeEncoding(m) : "MISSING");
    }
}

static int argument_buffers(id<MTLDevice> d) {
    NSString *body = @"struct Args { device const uint *src [[id(0)]]; device uint *dst [[id(1)]]; };\n"
        "kernel void probe(constant Args &a [[buffer(0)]], uint i [[thread_position_in_grid]]) { a.dst[i]=a.src[i]+7; }\n";
    NSError *error = nil;
    NSString *source = [@"#include <metal_stdlib>\nusing namespace metal;\n" stringByAppendingString:body];
    id<MTLLibrary> lib = [d newLibraryWithSource:source options:nil error:&error];
    id<MTLFunction> fn = [lib newFunctionWithName:@"probe"];
    if (!lib || !fn) { printf("FAIL argument-buffer compile: %s\n", error.description.UTF8String); return 1; }
    id<MTLComputePipelineState> ps = [d newComputePipelineStateWithFunction:fn error:&error];
    id<MTLArgumentEncoder> ae = [fn newArgumentEncoderWithBufferIndex:0];
    if (!ps || !ae) { printf("FAIL argument-buffer pipeline/encoder: %s\n", error.description.UTF8String); return 1; }
    uint32_t values[16];
    for (unsigned i = 0; i < 16; ++i) values[i] = 10 * i;
    id<MTLBuffer> src = [d newBufferWithBytes:values length:sizeof(values) options:MTLResourceStorageModeShared];
    id<MTLBuffer> dst = [d newBufferWithLength:sizeof(values) options:MTLResourceStorageModeShared];
    id<MTLBuffer> args = [d newBufferWithLength:ae.encodedLength options:MTLResourceStorageModeShared];
    if (!src || !dst || !args || !dst.contents) return 1;
    [ae setArgumentBuffer:args offset:0];
    [ae setBuffer:src offset:0 atIndex:0];
    [ae setBuffer:dst offset:0 atIndex:1];
    if (!execute(d, ps, MTLSizeMake(16,1,1), MTLSizeMake(16,1,1), ^(id<MTLComputeCommandEncoder> enc) {
        [enc setBuffer:args offset:0 atIndex:0];
        [enc useResource:src usage:MTLResourceUsageRead];
        [enc useResource:dst usage:MTLResourceUsageWrite];
    })) return 1;
    const uint32_t *out = dst.contents;
    for (unsigned i = 0; i < 16; ++i) if (out[i] != values[i] + 7) return 1;
    printf("PASS argument-buffer encode/dispatch/readback (basic subset, not full Tier 2)\n");
    return 0;
}

static int gpu_addresses(id<MTLDevice> d) {
    if (d.argumentBuffersSupport != MTLArgumentBuffersTier2) {
        printf("SKIP GPU pointer tables: Argument Buffers Tier 2 not advertised\n"); return 77;
    }
    id<MTLComputePipelineState> ps = pipeline(d,
        @"struct Leaf { device const uint *src; };\n"
        "struct Root { device const Leaf *leaves; device uint *dst; };\n"
        "kernel void probe(constant Root &r [[buffer(0)]], uint i [[thread_position_in_grid]]) { r.dst[i]=r.leaves[i&1].src[i]+7; }\n");
    if (!ps) return 1;
    uint32_t a[16], b[16];
    for (unsigned i = 0; i < 16; ++i) { a[i] = 10*i; b[i] = 100*i; }
    id<MTLBuffer> first = [d newBufferWithBytes:a length:sizeof(a) options:MTLResourceStorageModeShared];
    id<MTLBuffer> second = [d newBufferWithBytes:b length:sizeof(b) options:MTLResourceStorageModeShared];
    id<MTLBuffer> dst = [d newBufferWithLength:sizeof(a) options:MTLResourceStorageModeShared];
    if (!first || !second || !dst || !dst.contents) return 1;
    if (!first.gpuAddress || !second.gpuAddress || !dst.gpuAddress) {
        printf("SKIP zero GPU virtual address\n"); return 77;
    }
    uint64_t leavesData[] = {first.gpuAddress, second.gpuAddress};
    id<MTLBuffer> leaves = [d newBufferWithBytes:leavesData length:sizeof(leavesData) options:MTLResourceStorageModeShared];
    if (!leaves || !leaves.gpuAddress) return 1;
    uint64_t rootData[] = {leaves.gpuAddress, dst.gpuAddress};
    id<MTLBuffer> root = [d newBufferWithBytes:rootData length:sizeof(rootData) options:MTLResourceStorageModeShared];
    if (!root) return 1;
    if (!execute(d, ps, MTLSizeMake(16,1,1), MTLSizeMake(16,1,1), ^(id<MTLComputeCommandEncoder> enc) {
        [enc setBuffer:root offset:0 atIndex:0];
        [enc useResource:leaves usage:MTLResourceUsageRead];
        [enc useResource:first usage:MTLResourceUsageRead];
        [enc useResource:second usage:MTLResourceUsageRead];
        [enc useResource:dst usage:MTLResourceUsageWrite];
    })) return 1;
    const uint32_t *out = dst.contents;
    for (unsigned i = 0; i < 16; ++i) if (out[i] != ((i&1) ? b[i] : a[i]) + 7) return 1;
    printf("PASS GPU-address nested pointer tables/dispatch/readback\n");
    return 0;
}

static int wave_ops(id<MTLDevice> d) {
    id<MTLComputePipelineState> ps = pipeline(d,
        @"kernel void probe(device uint *out [[buffer(0)]], uint i [[thread_index_in_threadgroup]]) { out[2*i]=simd_sum(i+1); out[2*i+1]=simd_shuffle_xor(i,1); }\n");
    if (!ps) return 1;
    NSUInteger width = ps.threadExecutionWidth;
    if (!width || width > ps.maxTotalThreadsPerThreadgroup || (width & 1)) return 1;
    id<MTLBuffer> dst = [d newBufferWithLength:width*2*sizeof(uint32_t) options:MTLResourceStorageModeShared];
    if (!dst || !dst.contents) return 1;
    if (!execute(d, ps, MTLSizeMake(width,1,1), MTLSizeMake(width,1,1), ^(id<MTLComputeCommandEncoder> enc) {
        [enc setBuffer:dst offset:0 atIndex:0];
    })) return 1;
    const uint32_t *out = dst.contents;
    for (NSUInteger i = 0; i < width; ++i)
        if (out[2*i] != width*(width+1)/2 || out[2*i+1] != (i^1)) return 1;
    printf("PASS SIMD reduction/shuffle/readback width=%lu\n", (unsigned long)width);
    return 0;
}

static int rw_texture(id<MTLDevice> d) {
    if (!d.readWriteTextureSupport) { printf("SKIP read/write textures not advertised\n"); return 77; }
    id<MTLComputePipelineState> ps = pipeline(d,
        @"kernel void probe(texture2d<uint,access::read_write> tex [[texture(0)]], uint2 p [[thread_position_in_grid]]) { uint4 v=tex.read(p); tex.write(v+uint4(7),p); }\n");
    if (!ps) return 1;
    MTLTextureDescriptor *td = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatR32Uint width:4 height:4 mipmapped:NO];
    td.usage = MTLTextureUsageShaderRead | MTLTextureUsageShaderWrite;
    td.storageMode = MTLStorageModeShared;
    id<MTLTexture> tex = [d newTextureWithDescriptor:td];
    if (!tex) return 1;
    uint32_t values[16], out[16] = {0};
    for (unsigned i = 0; i < 16; ++i) values[i] = i*10;
    MTLRegion region = MTLRegionMake2D(0,0,4,4);
    [tex replaceRegion:region mipmapLevel:0 withBytes:values bytesPerRow:4*sizeof(uint32_t)];
    if (!execute(d, ps, MTLSizeMake(4,4,1), MTLSizeMake(4,4,1), ^(id<MTLComputeCommandEncoder> enc) {
        [enc setTexture:tex atIndex:0];
    })) return 1;
    [tex getBytes:out bytesPerRow:4*sizeof(uint32_t) fromRegion:region mipmapLevel:0];
    for (unsigned i = 0; i < 16; ++i) if (out[i] != values[i]+7) return 1;
    printf("PASS R32Uint read/write texture/dispatch/readback\n");
    return 0;
}

static void bits(uint8_t block[16], unsigned *offset, unsigned value, unsigned count) {
    for (unsigned i = 0; i < count; ++i, ++*offset)
        block[*offset / 8] |= ((value >> i) & 1) << (*offset % 8);
}

static int bc_texture(id<MTLDevice> d) {
    if (!d.supportsBCTextureCompression) { printf("SKIP BC texture compression not advertised\n"); return 77; }
    id<MTLComputePipelineState> ps = pipeline(d,
        @"kernel void probe(texture2d<float,access::sample> tex [[texture(0)]], device float4 *out [[buffer(0)]]) { constexpr sampler s(coord::normalized,address::clamp_to_edge,filter::nearest); out[0]=tex.sample(s,float2(0.5)); }\n");
    if (!ps) return 1;
    struct {
        const char *name;
        MTLPixelFormat format;
        NSUInteger size;
        uint8_t block[16];
    } samples[] = {
        {"BC1", MTLPixelFormatBC1_RGBA, 8, {0,0xf8}},
        {"BC3", MTLPixelFormatBC3_RGBA, 16, {255,255,0,0,0,0,0,0,0,0xf8}},
        {"BC5", MTLPixelFormatBC5_RGUnorm, 16, {255,255}},
        {"BC7", MTLPixelFormatBC7_RGBAUnorm, 16, {0}},
    };
    // BC7 mode 6, equal endpoints: approximately opaque red. All indices zero.
    unsigned offset = 0;
    bits(samples[3].block, &offset, 1u << 6, 7);
    unsigned endpoints[] = {127,127,0,0,0,0,127,127};
    for (unsigned i = 0; i < 8; ++i) bits(samples[3].block, &offset, endpoints[i], 7);
    bits(samples[3].block, &offset, 3, 2);
    for (unsigned s = 0; s < sizeof(samples)/sizeof(*samples); ++s) {
        MTLTextureDescriptor *td = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:samples[s].format width:4 height:4 mipmapped:NO];
        td.usage = MTLTextureUsageShaderRead;
        td.storageMode = MTLStorageModeShared;
        id<MTLTexture> tex = [d newTextureWithDescriptor:td];
        const float sentinel[4] = {-123,-123,-123,-123};
        id<MTLBuffer> dst = [d newBufferWithBytes:sentinel length:sizeof(sentinel) options:MTLResourceStorageModeShared];
        if (!tex || !dst || !dst.contents) { printf("FAIL %s allocation\n", samples[s].name); return 1; }
        [tex replaceRegion:MTLRegionMake2D(0,0,4,4) mipmapLevel:0 withBytes:samples[s].block bytesPerRow:samples[s].size];
        if (!execute(d, ps, MTLSizeMake(1,1,1), MTLSizeMake(1,1,1), ^(id<MTLComputeCommandEncoder> enc) {
            [enc setTexture:tex atIndex:0];
            [enc setBuffer:dst offset:0 atIndex:0];
        })) return 1;
        const float *out = dst.contents;
        if (!isfinite(out[0]) || !isfinite(out[1]) || !isfinite(out[2]) || !isfinite(out[3]) ||
            fabsf(out[0]-1)>0.01f || fabsf(out[1])>0.01f || fabsf(out[2])>0.01f || fabsf(out[3]-1)>0.01f) {
            printf("FAIL %s RGBA=(%g,%g,%g,%g)\n", samples[s].name, out[0],out[1],out[2],out[3]);
            return 1;
        }
        printf("PASS %s compressed texture/sample/readback\n", samples[s].name);
    }
    return 0;
}

int main(int argc, const char **argv) {
    @autoreleasepool {
        setvbuf(stdout, NULL, _IONBF, 0);
        if (argc != 2) { fprintf(stderr, "usage: %s caps|arguments|addresses|wave|rwtexture|bc\n", argv[0]); return 2; }
        id<MTLDevice> d = MTLCreateSystemDefaultDevice();
        if (!d) { printf("FAIL no Metal device\n"); return 99; }
        if (!strcmp(argv[1], "caps")) { capabilities(d); return 0; }
        if (!strcmp(argv[1], "arguments")) return argument_buffers(d);
        if (!strcmp(argv[1], "addresses")) return gpu_addresses(d);
        if (!strcmp(argv[1], "wave")) return wave_ops(d);
        if (!strcmp(argv[1], "rwtexture")) return rw_texture(d);
        if (!strcmp(argv[1], "bc")) return bc_texture(d);
        fprintf(stderr, "unknown case: %s\n", argv[1]);
        return 2;
    }
}
