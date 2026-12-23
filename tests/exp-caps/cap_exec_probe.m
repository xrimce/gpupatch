// Standalone capability execution experiments. No driver or shared-source edits.
// Each invocation runs exactly one case; run through run_probes.py (30s deadline).
#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#import <objc/runtime.h>
#include <math.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>

static const char *where = "startup";
static void stage(const char *name) { where = name; printf("STAGE %s\n", name); }
static int fail(NSError *error, const char *detail) {
    printf("FAIL stage=%s detail=%s error=%s\n", where, detail,
           error ? error.description.UTF8String : "none supplied");
    return 1;
}
static id<MTLLibrary> library(id<MTLDevice> d, NSString *source, MTLCompileOptions *options) {
    NSError *error = nil;
    id<MTLLibrary> lib = [d newLibraryWithSource:source options:options error:&error];
    if (!lib) fail(error, "newLibraryWithSource returned nil");
    return lib;
}
static id<MTLComputePipelineState> compute(id<MTLDevice> d, id<MTLFunction> fn) {
    NSError *error = nil;
    if (!fn) { fail(nil, "missing kernel"); return nil; }
    id<MTLComputePipelineState> ps = [d newComputePipelineStateWithFunction:fn error:&error];
    if (!ps) fail(error, "newComputePipelineState returned nil");
    return ps;
}
static BOOL complete(id<MTLCommandBuffer> cb) {
    if (!cb) { fail(nil, "nil command buffer"); return NO; }
    stage("submit/wait");
    [cb commit];
    [cb waitUntilCompleted]; // Outer Python supervisor enforces a hard 30s limit.
    printf("COMMAND status=%lu error=%s\n", (unsigned long)cb.status,
           cb.error ? cb.error.description.UTF8String : "none");
    return cb.status == MTLCommandBufferStatusCompleted && !cb.error;
}
static int dispatch(id<MTLDevice> d, id<MTLComputePipelineState> ps, NSUInteger count,
                    void (^bind)(id<MTLComputeCommandEncoder>)) {
    stage("compute-encoder");
    id<MTLCommandQueue> q = [d newCommandQueue];
    id<MTLCommandBuffer> cb = [q commandBuffer];
    id<MTLComputeCommandEncoder> enc = [cb computeCommandEncoder];
    if (!q || !cb || !enc) return fail(nil, "queue/command buffer/encoder unavailable");
    [enc setComputePipelineState:ps];
    bind(enc);
    [enc dispatchThreads:MTLSizeMake(count,1,1) threadsPerThreadgroup:MTLSizeMake(count,1,1)];
    [enc endEncoding];
    return complete(cb) ? 0 : fail(cb.error, "GPU command failed");
}
static id<MTLTexture> mipTexture(id<MTLDevice> d) {
    MTLTextureDescriptor *td = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatR32Float width:16 height:16 mipmapped:YES];
    td.storageMode = MTLStorageModeShared;
    td.usage = MTLTextureUsageShaderRead;
    id<MTLTexture> tex = [d newTextureWithDescriptor:td];
    for (NSUInteger level = 0; tex && level < tex.mipmapLevelCount; ++level) {
        NSUInteger width = 16 >> level;
        float pixels[256];
        for (NSUInteger i = 0; i < width*width; ++i) pixels[i] = (float)(level+1)/10.0f;
        [tex replaceRegion:MTLRegionMake2D(0,0,width,width) mipmapLevel:level
                withBytes:pixels bytesPerRow:width*sizeof(float)];
    }
    return tex;
}

static int lodSample(id<MTLDevice> d) {
    stage("compile-explicit-level-and-gradient");
    id<MTLLibrary> lib = library(d, @"#include <metal_stdlib>\nusing namespace metal;\n"
        "kernel void probe(texture2d<float> t [[texture(0)]], device float *out [[buffer(0)]]) {\n"
        "constexpr sampler s(coord::normalized,address::clamp_to_edge,filter::nearest,mip_filter::nearest);\n"
        "out[0]=t.sample(s,float2(0.5),level(2.0)).x;\n"
        "out[1]=t.sample(s,float2(0.5),gradient2d(float2(0.25,0),float2(0,0.25))).x; }\n", nil);
    if (!lib) return 1;
    stage("pipeline");
    id<MTLComputePipelineState> ps = compute(d, [lib newFunctionWithName:@"probe"]);
    if (!ps) return 1;
    stage("resources");
    id<MTLTexture> tex = mipTexture(d);
    const float initial[] = {-123,-123};
    id<MTLBuffer> dst = [d newBufferWithBytes:initial length:sizeof(initial) options:MTLResourceStorageModeShared];
    if (!tex || !dst || !dst.contents) return fail(nil, "resources unavailable");
    int rc = dispatch(d, ps, 1, ^(id<MTLComputeCommandEncoder> enc) {
        [enc setTexture:tex atIndex:0]; [enc setBuffer:dst offset:0 atIndex:0];
    });
    if (rc) return rc;
    stage("readback");
    const float *out = dst.contents;
    BOOL ok = YES;
    for (unsigned i=0; i<2; ++i) {
        printf("CHECK %s expected=0.3 actual=%g\n", i ? "explicit-gradients" : "explicit-level", out[i]);
        ok &= isfinite(out[i]) && fabsf(out[i]-0.3f)<0.001f;
    }
    printf("%s explicit LOD/gradient sampling (NOT a LOD-query test)\n", ok?"PASS":"FAIL");
    return ok ? 0 : 1;
}

static int lodComputeQuery(id<MTLDevice> d) {
    // Record stage legality separately: Metal LOD-query intrinsics use derivatives.
    stage("compile-compute-lod-query");
    id<MTLLibrary> lib = library(d, @"#include <metal_stdlib>\nusing namespace metal;\n"
        "kernel void probe(texture2d<float> t [[texture(0)]],device float *out [[buffer(0)]]) {\n"
        "constexpr sampler s(coord::normalized,filter::nearest,mip_filter::nearest);\n"
        "out[0]=t.calculate_clamped_lod(s,float2(0.5)); }\n", nil);
    if (!lib) return 1;
    stage("pipeline-compute-lod-query");
    id<MTLComputePipelineState> ps = compute(d, [lib newFunctionWithName:@"probe"]);
    if (!ps) return 1;
    id<MTLTexture> tex = mipTexture(d);
    const float initial = -123;
    id<MTLBuffer> dst = [d newBufferWithBytes:&initial length:sizeof(initial) options:MTLResourceStorageModeShared];
    if (!tex || !dst || !dst.contents) return fail(nil, "resources unavailable");
    int rc = dispatch(d, ps, 1, ^(id<MTLComputeCommandEncoder> enc) {
        [enc setTexture:tex atIndex:0]; [enc setBuffer:dst offset:0 atIndex:0];
    });
    if (rc) return rc;
    printf("UNPROVEN compute LOD query actual=%g (implicit derivatives not a defined reference)\n", *(const float *)dst.contents);
    return 77;
}

static int lodFragmentQuery(id<MTLDevice> d) {
    stage("compile-fragment-lod-query");
    id<MTLLibrary> lib = library(d, @"#include <metal_stdlib>\nusing namespace metal;\n"
        "struct V { float4 position [[position]]; float2 uv; };\n"
        "vertex V vs(uint i [[vertex_id]]) { float2 p[3]={float2(-1,-1),float2(3,-1),float2(-1,3)}; V v; v.position=float4(p[i],0,1); v.uv=(p[i]+1)*0.5; return v; }\n"
        "fragment float4 fs(V v [[stage_in]],texture2d<float> t [[texture(0)]]) {\n"
        "constexpr sampler s(coord::normalized,address::clamp_to_edge,filter::nearest,mip_filter::nearest);\n"
        "return float4(t.calculate_clamped_lod(s,v.uv),t.calculate_unclamped_lod(s,v.uv),t.sample(s,v.uv,level(2.0)).x,1); }\n", nil);
    if (!lib) return 1;
    stage("render-pipeline");
    MTLRenderPipelineDescriptor *pd = [MTLRenderPipelineDescriptor new];
    pd.vertexFunction = [lib newFunctionWithName:@"vs"];
    pd.fragmentFunction = [lib newFunctionWithName:@"fs"];
    pd.colorAttachments[0].pixelFormat = MTLPixelFormatRGBA32Float;
    NSError *error = nil;
    id<MTLRenderPipelineState> ps = [d newRenderPipelineStateWithDescriptor:pd error:&error];
    if (!ps) return fail(error, "render pipeline returned nil");
    stage("resources");
    id<MTLTexture> input = mipTexture(d);
    MTLTextureDescriptor *td = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA32Float width:4 height:4 mipmapped:NO];
    td.storageMode = MTLStorageModeShared; td.usage = MTLTextureUsageRenderTarget;
    id<MTLTexture> target = [d newTextureWithDescriptor:td];
    id<MTLCommandQueue> q = [d newCommandQueue];
    id<MTLCommandBuffer> cb = [q commandBuffer];
    if (!input || !target || !q || !cb) return fail(nil, "resources unavailable");
    MTLRenderPassDescriptor *rp = [MTLRenderPassDescriptor renderPassDescriptor];
    rp.colorAttachments[0].texture = target;
    rp.colorAttachments[0].loadAction = MTLLoadActionClear;
    rp.colorAttachments[0].storeAction = MTLStoreActionStore;
    rp.colorAttachments[0].clearColor = MTLClearColorMake(-123,-123,-123,-123);
    stage("render-encoder");
    id<MTLRenderCommandEncoder> enc = [cb renderCommandEncoderWithDescriptor:rp];
    if (!enc) return fail(nil, "nil render encoder");
    [enc setRenderPipelineState:ps]; [enc setFragmentTexture:input atIndex:0];
    [enc drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3];
    [enc endEncoding];
    if (!complete(cb)) return fail(cb.error, "render failed");
    stage("readback");
    float out[16][4];
    memset(out,0,sizeof(out));
    [target getBytes:out bytesPerRow:4*4*sizeof(float) fromRegion:MTLRegionMake2D(0,0,4,4) mipmapLevel:0];
    BOOL ok = YES;
    for (unsigned i=0; i<16; ++i) {
        printf("CHECK pixel=%u expected=(2,2,0.3,1) actual=(%g,%g,%g,%g)\n", i,out[i][0],out[i][1],out[i][2],out[i][3]);
        const float expected[] = {2,2,0.3f,1};
        for (unsigned c=0; c<4; ++c) ok &= isfinite(out[i][c]) && fabsf(out[i][c]-expected[c])<0.05f;
    }
    printf("%s fragment LOD queries with known derivatives\n", ok?"PASS":"FAIL");
    return ok ? 0 : 1;
}

static int indirect(id<MTLDevice> d) {
    stage("create-ICB");
    SEL make = @selector(newIndirectCommandBufferWithDescriptor:maxCommandCount:options:);
    printf("SELECTOR %s responds=%d\n", sel_getName(make), [d respondsToSelector:make]);
    if (![d respondsToSelector:make]) return fail(nil, "ICB creation API absent");
    MTLIndirectCommandBufferDescriptor *desc = [MTLIndirectCommandBufferDescriptor new];
    desc.commandTypes = MTLIndirectCommandTypeConcurrentDispatch;
    desc.inheritPipelineState = NO; desc.inheritBuffers = NO; desc.maxKernelBufferBindCount = 1;
    id<MTLIndirectCommandBuffer> icb = [d newIndirectCommandBufferWithDescriptor:desc maxCommandCount:1 options:MTLResourceStorageModeShared];
    printf("ICB object=%p class=%s (API has no NSError parameter)\n", icb,icb?object_getClassName(icb):"nil");
    if (!icb) return fail(nil, "ICB creation returned nil");
    stage("compile");
    id<MTLLibrary> lib = library(d,@"#include <metal_stdlib>\nusing namespace metal;\nkernel void probe(device uint *out [[buffer(0)]],uint i [[thread_position_in_grid]]) { out[i]=i*3+7; }\n",nil);
    if (!lib) return 1;
    stage("ICB-pipeline");
    MTLComputePipelineDescriptor *pd = [MTLComputePipelineDescriptor new];
    pd.computeFunction = [lib newFunctionWithName:@"probe"];
    pd.supportIndirectCommandBuffers = YES;
    NSError *error = nil;
    id<MTLComputePipelineState> ps = [d newComputePipelineStateWithDescriptor:pd options:MTLPipelineOptionNone reflection:nil error:&error];
    if (!ps) return fail(error, "ICB-compatible pipeline returned nil");
    stage("encode-ICB");
    const uint32_t initial[4] = {0xdeadbeef,0xdeadbeef,0xdeadbeef,0xdeadbeef};
    id<MTLBuffer> dst = [d newBufferWithBytes:initial length:sizeof(initial) options:MTLResourceStorageModeShared];
    if (!dst || !dst.contents) return fail(nil, "output allocation");
    id<MTLIndirectComputeCommand> command = [icb indirectComputeCommandAtIndex:0];
    if (!command) return fail(nil, "nil indirect compute command");
    [command setComputePipelineState:ps]; [command setKernelBuffer:dst offset:0 atIndex:0];
    [command concurrentDispatchThreadgroups:MTLSizeMake(1,1,1) threadsPerThreadgroup:MTLSizeMake(4,1,1)];
    id<MTLCommandQueue> q = [d newCommandQueue];
    id<MTLCommandBuffer> cb = [q commandBuffer];
    id<MTLComputeCommandEncoder> enc = [cb computeCommandEncoder];
    if (!q || !cb || !enc) return fail(nil, "queue/command buffer/encoder unavailable");
    stage("execute-ICB");
    [enc useResource:dst usage:MTLResourceUsageWrite];
    [enc executeCommandsInBuffer:icb withRange:NSMakeRange(0,1)]; [enc endEncoding];
    if (!complete(cb)) return fail(cb.error, "ICB GPU execution failed");
    stage("readback");
    const uint32_t *out = dst.contents; BOOL ok = YES;
    for (unsigned i=0;i<4;++i) { printf("CHECK i=%u expected=%u actual=%u\n",i,i*3+7,out[i]); ok &= out[i]==i*3+7; }
    printf("%s CPU-encoded ICB compute dispatch\n",ok?"PASS":"FAIL");
    return ok?0:1;
}

static int raytrace(id<MTLDevice> d) {
    SEL make = @selector(newAccelerationStructureWithSize:);
    printf("SELECTOR %s responds=%d\n",sel_getName(make),[d respondsToSelector:make]);
    if (![d respondsToSelector:make]) return fail(nil,"AS creation API absent");
    stage("compile-ray-intersection-kernel");
    id<MTLLibrary> lib = library(d,@"#include <metal_stdlib>\n#include <metal_raytracing>\nusing namespace metal;\nusing namespace raytracing;\n"
        "kernel void probe(primitive_acceleration_structure scene [[buffer(0)]],device float4 *out [[buffer(1)]],uint i [[thread_position_in_grid]]) {\n"
        "ray r; r.origin=i==0?float3(0,0,1):float3(3,0,1); r.direction=float3(0,0,-1); r.min_distance=0.001; r.max_distance=10;\n"
        "intersector<triangle_data> trace; auto h=trace.intersect(r,scene); bool hit=h.type==intersection_type::triangle;\n"
        "out[i]=float4(hit?1.0f:0.0f,hit?float(h.primitive_id):-1.0f,hit?h.distance:-1.0f,123.0f); }\n",nil);
    if (!lib) return 1;
    stage("ray-pipeline");
    id<MTLComputePipelineState> ps = compute(d,[lib newFunctionWithName:@"probe"]);
    if (!ps) return 1;
    stage("AS-sizes");
    const float vertices[] = {-1,-1,0, 1,-1,0, 0,1,0};
    id<MTLBuffer> vb = [d newBufferWithBytes:vertices length:sizeof(vertices) options:MTLResourceStorageModeShared];
    if (!vb) return fail(nil,"vertex allocation");
    MTLAccelerationStructureTriangleGeometryDescriptor *geometry = [MTLAccelerationStructureTriangleGeometryDescriptor descriptor];
    geometry.vertexBuffer=vb; geometry.vertexStride=3*sizeof(float); geometry.triangleCount=1; geometry.opaque=YES;
    MTLPrimitiveAccelerationStructureDescriptor *desc = [MTLPrimitiveAccelerationStructureDescriptor descriptor];
    desc.geometryDescriptors=@[geometry];
    MTLAccelerationStructureSizes sizes = [d accelerationStructureSizesWithDescriptor:desc];
    printf("AS sizes acceleration=%lu buildScratch=%lu\n",(unsigned long)sizes.accelerationStructureSize,(unsigned long)sizes.buildScratchBufferSize);
    if (!sizes.accelerationStructureSize) return fail(nil,"zero AS size");
    stage("AS-allocation");
    id<MTLAccelerationStructure> as = [d newAccelerationStructureWithSize:sizes.accelerationStructureSize];
    id<MTLBuffer> scratch = [d newBufferWithLength:MAX(sizes.buildScratchBufferSize,(NSUInteger)256) options:MTLResourceStorageModePrivate];
    if (!as || !scratch) return fail(nil,"AS/scratch allocation returned nil");
    id<MTLCommandQueue> q = [d newCommandQueue];
    id<MTLCommandBuffer> cb = [q commandBuffer];
    stage("AS-build-encoder");
    id<MTLAccelerationStructureCommandEncoder> enc = [cb accelerationStructureCommandEncoder];
    if (!q || !cb || !enc) return fail(nil,"AS command encoder unavailable");
    [enc buildAccelerationStructure:as descriptor:desc scratchBuffer:scratch scratchBufferOffset:0];
    [enc endEncoding];
    if (!complete(cb)) return fail(cb.error,"AS build command failed");
    stage("intersection-resources");
    const float initial[8] = {-123,-123,-123,-123,-123,-123,-123,-123};
    id<MTLBuffer> dst = [d newBufferWithBytes:initial length:sizeof(initial) options:MTLResourceStorageModeShared];
    if (!dst || !dst.contents) return fail(nil,"intersection output allocation");
    int rc=dispatch(d,ps,2,^(id<MTLComputeCommandEncoder> e) {
        [e setAccelerationStructure:as atBufferIndex:0]; [e setBuffer:dst offset:0 atIndex:1];
    });
    if (rc) return rc;
    stage("readback");
    const float expected[8] = {1,0,1,123,0,-1,-1,123};
    const float *out = dst.contents; BOOL ok=YES;
    for (unsigned i=0;i<8;++i) { printf("CHECK ray=%u component=%u expected=%g actual=%g\n",i/4,i%4,expected[i],out[i]); ok &= isfinite(out[i]) && fabsf(out[i]-expected[i])<0.001f; }
    printf("%s built triangle AS + compute hit/miss intersections\n",ok?"PASS":"FAIL");
    return ok?0:1;
}

static int dynamicLibrary(id<MTLDevice> d) {
    stage("dynamic-library-selector");
    SEL make=@selector(newDynamicLibrary:error:);
    printf("SELECTOR %s responds=%d\n",sel_getName(make),[d respondsToSelector:make]);
    if (![d respondsToSelector:make]) return fail(nil,"dynamic library API absent");
    stage("compile-dynamic-library");
    MTLCompileOptions *opts=[MTLCompileOptions new];
    opts.libraryType=MTLLibraryTypeDynamic; opts.installName=@"@executable_path/exp-dynamic.metallib";
    id<MTLLibrary> lib=library(d,@"#include <metal_stdlib>\nusing namespace metal;\nfloat exp_transform(float x) { return x*3.0f+7.0f; }\n",opts);
    if (!lib) return 1;
    stage("newDynamicLibrary");
    NSError *error=nil;
    id<MTLDynamicLibrary> dyn=[d newDynamicLibrary:lib error:&error];
    if (!dyn) return fail(error,"newDynamicLibrary returned nil");
    stage("compile-dependent-kernel");
    MTLCompileOptions *caller=[MTLCompileOptions new]; caller.libraries=@[dyn];
    id<MTLLibrary> linked=library(d,@"#include <metal_stdlib>\nusing namespace metal;\nextern float exp_transform(float);\nkernel void probe(device float *out [[buffer(0)]],uint i [[thread_position_in_grid]]) { out[i]=exp_transform(float(i)); }\n",caller);
    if (!linked) return 1;
    stage("dynamic-library-pipeline");
    MTLComputePipelineDescriptor *pd=[MTLComputePipelineDescriptor new];
    pd.computeFunction=[linked newFunctionWithName:@"probe"]; pd.preloadedLibraries=@[dyn];
    id<MTLComputePipelineState> ps=[d newComputePipelineStateWithDescriptor:pd options:MTLPipelineOptionNone reflection:nil error:&error];
    if (!ps) return fail(error,"dependent pipeline returned nil");
    const float initial[]={-123,-123,-123,-123};
    id<MTLBuffer> dst=[d newBufferWithBytes:initial length:sizeof(initial) options:MTLResourceStorageModeShared];
    if (!dst || !dst.contents) return fail(nil,"output allocation");
    int rc=dispatch(d,ps,4,^(id<MTLComputeCommandEncoder> enc){ [enc setBuffer:dst offset:0 atIndex:0]; });
    if (rc) return rc;
    stage("readback");
    const float *out=dst.contents; BOOL ok=YES;
    for (unsigned i=0;i<4;++i) { printf("CHECK i=%u expected=%u actual=%g\n",i,i*3+7,out[i]); ok &= isfinite(out[i]) && fabsf(out[i]-(float)(i*3+7))<0.001f; }
    printf("%s dynamic-library external call/dispatch/readback\n",ok?"PASS":"FAIL");
    return ok?0:1;
}

static int functionPointers(id<MTLDevice> d) {
    stage("compile-visible-function-and-kernel");
    id<MTLLibrary> lib=library(d,@"#include <metal_stdlib>\nusing namespace metal;\n"
        "[[visible]] uint transform(uint x) { return x*3+7; }\n"
        "kernel void probe(device uint *out [[buffer(0)]],visible_function_table<uint(uint)> table [[buffer(1)]],uint i [[thread_position_in_grid]]) { out[i]=table[0](i); }\n",nil);
    if (!lib) return 1;
    stage("linked-function-pipeline");
    id<MTLFunction> fn=[lib newFunctionWithName:@"transform"];
    id<MTLFunction> kernel=[lib newFunctionWithName:@"probe"];
    if (!fn || !kernel) return fail(nil,"missing visible function/kernel");
    MTLLinkedFunctions *links=[MTLLinkedFunctions new]; links.functions=@[fn];
    MTLComputePipelineDescriptor *pd=[MTLComputePipelineDescriptor new]; pd.computeFunction=kernel; pd.linkedFunctions=links;
    NSError *error=nil;
    id<MTLComputePipelineState> ps=[d newComputePipelineStateWithDescriptor:pd options:MTLPipelineOptionNone reflection:nil error:&error];
    if (!ps) return fail(error,"linked pipeline returned nil");
    stage("visible-function-table");
    SEL make=@selector(newVisibleFunctionTableWithDescriptor:);
    printf("SELECTOR %s responds=%d\n",sel_getName(make),[ps respondsToSelector:make]);
    if (![ps respondsToSelector:make]) return fail(nil,"visible function table API absent");
    MTLVisibleFunctionTableDescriptor *td=[MTLVisibleFunctionTableDescriptor visibleFunctionTableDescriptor]; td.functionCount=1;
    id<MTLVisibleFunctionTable> table=[ps newVisibleFunctionTableWithDescriptor:td];
    id<MTLFunctionHandle> handle=[ps functionHandleWithFunction:fn];
    if (!table || !handle) return fail(nil,"visible function table/handle returned nil");
    [table setFunction:handle atIndex:0];
    const uint32_t initial[]={0xdeadbeef,0xdeadbeef,0xdeadbeef,0xdeadbeef};
    id<MTLBuffer> dst=[d newBufferWithBytes:initial length:sizeof(initial) options:MTLResourceStorageModeShared];
    if (!dst || !dst.contents) return fail(nil,"output allocation");
    int rc=dispatch(d,ps,4,^(id<MTLComputeCommandEncoder> enc){
        [enc setBuffer:dst offset:0 atIndex:0]; [enc setVisibleFunctionTable:table atBufferIndex:1];
    });
    if (rc) return rc;
    stage("readback");
    const uint32_t *out=dst.contents; BOOL ok=YES;
    for (unsigned i=0;i<4;++i) { printf("CHECK i=%u expected=%u actual=%u\n",i,i*3+7,out[i]); ok &= out[i]==i*3+7; }
    printf("%s visible-function-table indirect call/dispatch/readback\n",ok?"PASS":"FAIL");
    return ok?0:1;
}

int main(int argc, const char **argv) {
    setvbuf(stdout,NULL,_IONBF,0);
    @autoreleasepool {
        @try {
            if (argc!=2) { fprintf(stderr,"one case required: lod-sample|lod-query-compute|lod-query|icb|rt|dynlib|functions\n"); return 2; }
            stage("create-device");
            id<MTLDevice> d=MTLCreateSystemDefaultDevice();
            if (!d) return fail(nil,"no Metal device");
            printf("DEVICE name=%s class=%s\n",d.name.UTF8String,object_getClassName(d));
            printf("CAPS ray=%d lod=%d dynlib=%d renderDynlib=%d functions=%d renderFunctions=%d Apple9=%d Metal3=%d\n",
                   d.supportsRaytracing,d.supportsQueryTextureLOD,d.supportsDynamicLibraries,d.supportsRenderDynamicLibraries,
                   d.supportsFunctionPointers,d.supportsFunctionPointersFromRender,[d supportsFamily:(MTLGPUFamily)1009],[d supportsFamily:(MTLGPUFamily)5001]);
            if (!strcmp(argv[1],"lod-sample")) return lodSample(d);
            if (!strcmp(argv[1],"lod-query-compute")) return lodComputeQuery(d);
            if (!strcmp(argv[1],"lod-query")) return lodFragmentQuery(d);
            if (!strcmp(argv[1],"icb")) return indirect(d);
            if (!strcmp(argv[1],"rt")) return raytrace(d);
            if (!strcmp(argv[1],"dynlib")) return dynamicLibrary(d);
            if (!strcmp(argv[1],"functions")) return functionPointers(d);
            return 2;
        } @catch (NSException *exception) {
            printf("EXCEPTION stage=%s name=%s reason=%s\n",where,exception.name.UTF8String,exception.reason.UTF8String);
            return 3;
        }
    }
}
