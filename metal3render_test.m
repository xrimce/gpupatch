// metal3render_test.m — does "Metal 3" actually render on the paravirt device?
//  1) BASIC: classic vertex/fragment triangle -> offscreen texture -> readback
//  2) MESH: valid MSL mesh shader -> classic mesh pipeline -> GPU readback.
//     MTLMeshRenderPipelineDescriptor is the correct classic API name.
//  3) RAYTRACE: report the capability query; allocation alone is not proof.
// Build: clang -fobjc-arc -framework Foundation -framework Metal -O2 -o metal3render_test metal3render_test.m
// Run:   ./metal3render_test
//        DYLD_INSERT_LIBRARIES=$PWD/libapple7fix.dylib AP7_METAL3=1 ./metal3render_test

#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#import <objc/runtime.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static id<MTLTexture> makeTarget(id<MTLDevice> d) {
    MTLTextureDescriptor *td = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatBGRA8Unorm width:64 height:64 mipmapped:NO];
    td.usage = MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead;
    td.storageMode = MTLStorageModeShared;
    return [d newTextureWithDescriptor:td];
}

static void readCenter(id<MTLTexture> tex, uint8_t px[4]) {
    [tex getBytes:px bytesPerRow:4 fromRegion:MTLRegionMake2D(32,32,1,1) mipmapLevel:0];
}

static int basic_triangle(id<MTLDevice> d, id<MTLTexture> tex) {
    if (!tex) { printf("BASIC FAIL target allocation\n"); return 1; }
    NSError *err = nil;
    NSString *src = @"#include <metal_stdlib>\nusing namespace metal;\nstruct VOut{ float4 pos [[position]]; };\nvertex VOut vs(uint vid [[vertex_id]]){ float2 p[3]={float2(-0.8,-0.8),float2(0.8,-0.8),float2(0.0,0.8)}; VOut o; o.pos=float4(p[vid],0,1); return o; }\nfragment float4 fs(VOut in [[stage_in]]){ return float4(0.1,0.9,0.3,1.0); }\n";
    id<MTLLibrary> lib = [d newLibraryWithSource:src options:nil error:&err];
    if (!lib) { printf("BASIC FAIL library: %s\n", [[err description] UTF8String]); return 1; }
    MTLRenderPipelineDescriptor *pd = [[MTLRenderPipelineDescriptor alloc] init];
    pd.vertexFunction = [lib newFunctionWithName:@"vs"];
    pd.fragmentFunction = [lib newFunctionWithName:@"fs"];
    pd.colorAttachments[0].pixelFormat = MTLPixelFormatBGRA8Unorm;
    id<MTLRenderPipelineState> ps = [d newRenderPipelineStateWithDescriptor:pd error:&err];
    if (!ps) { printf("BASIC FAIL pipeline: %s\n", [[err description] UTF8String]); return 2; }
    id<MTLCommandQueue> q = [d newCommandQueue];
    id<MTLCommandBuffer> cb = [q commandBuffer];
    if (!q || !cb) { printf("BASIC FAIL queue/command buffer\n"); return 3; }
    MTLRenderPassDescriptor *rp = [MTLRenderPassDescriptor renderPassDescriptor];
    rp.colorAttachments[0].texture = tex;
    rp.colorAttachments[0].loadAction = MTLLoadActionClear;
    rp.colorAttachments[0].storeAction = MTLStoreActionStore;
    rp.colorAttachments[0].clearColor = MTLClearColorMake(0,0,0,1);
    id<MTLRenderCommandEncoder> enc = [cb renderCommandEncoderWithDescriptor:rp];
    if (!enc) { printf("BASIC FAIL encoder\n"); return 3; }
    [enc setRenderPipelineState:ps];
    [enc drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3];
    [enc endEncoding];
    [cb commit]; [cb waitUntilCompleted];
    if (cb.status != MTLCommandBufferStatusCompleted || cb.error) { printf("BASIC FAIL cmdbuf: %s\n", cb.error.description.UTF8String ?: "incomplete"); return 3; }
    uint8_t px[4] = {0};
    readCenter(tex, px);
    int ok = (px[1] > 150 && px[0] < 100 && px[2] < 100); // green-dominant fragment
    printf("BASIC triangle center BGRA=(%u,%u,%u,%u) %s\n", px[0],px[1],px[2],px[3], ok?"PASS":"FAIL(pixel)");
    return ok ? 0 : 4;
}

static int mesh_render(id<MTLDevice> d) {
    if (!NSClassFromString(@"MTLMeshRenderPipelineDescriptor")) {
        printf("MESH SKIP MTLMeshRenderPipelineDescriptor unavailable\n"); return 77;
    }
    NSString *src = @"#include <metal_stdlib>\nusing namespace metal;\n"
        "struct VOut { float4 position [[position]]; };\n"
        "[[mesh]] void mesh_main(mesh<VOut,void,3,1,topology::triangle> m, "
        "uint lid [[thread_index_in_threadgroup]]) {\n"
        "  float2 p[3]={float2(-0.8,-0.8),float2(0.8,-0.8),float2(0.0,0.8)};\n"
        "  if(lid<3){ VOut v; v.position=float4(p[lid],0,1); m.set_vertex(lid,v); m.set_index(lid,lid); }\n"
        "  if(lid==0) m.set_primitive_count(1);\n}\n"
        "fragment float4 mesh_fragment(VOut in [[stage_in]]) { return float4(1,0,0,1); }\n";
    MTLCompileOptions *opts = [[MTLCompileOptions alloc] init];
    opts.languageVersion = MTLLanguageVersion3_0;
    NSError *err = nil;
    id<MTLLibrary> lib = [d newLibraryWithSource:src options:opts error:&err];
    if (!lib) { printf("MESH FAIL compile: %s\n", err.localizedDescription.UTF8String); return 1; }
    id<MTLFunction> mf = [lib newFunctionWithName:@"mesh_main"];
    id<MTLFunction> ff = [lib newFunctionWithName:@"mesh_fragment"];
    if (!mf || !ff) { printf("MESH FAIL missing functions\n"); return 2; }
    printf("MESH compile PASS\n");
    MTLMeshRenderPipelineDescriptor *pd = [MTLMeshRenderPipelineDescriptor new];
    pd.meshFunction = mf;
    pd.fragmentFunction = ff;
    pd.maxTotalThreadsPerMeshThreadgroup = 3;
    pd.colorAttachments[0].pixelFormat = MTLPixelFormatBGRA8Unorm;
    id<MTLRenderPipelineState> ps = [d newRenderPipelineStateWithMeshDescriptor:pd options:MTLPipelineOptionNone reflection:nil error:&err];
    if (!ps) { printf("MESH SKIP pipeline unsupported: %s\n", err.localizedDescription.UTF8String); return 77; }
    id<MTLTexture> tex = makeTarget(d);
    id<MTLCommandQueue> q = [d newCommandQueue];
    id<MTLCommandBuffer> cb = [q commandBuffer];
    if (!tex || !q || !cb) { printf("MESH FAIL allocation/queue\n"); return 3; }
    MTLRenderPassDescriptor *rp = [MTLRenderPassDescriptor renderPassDescriptor];
    rp.colorAttachments[0].texture = tex;
    rp.colorAttachments[0].loadAction = MTLLoadActionClear;
    rp.colorAttachments[0].storeAction = MTLStoreActionStore;
    rp.colorAttachments[0].clearColor = MTLClearColorMake(0,0,0,1);
    id<MTLRenderCommandEncoder> enc = [cb renderCommandEncoderWithDescriptor:rp];
    if (!enc) { printf("MESH FAIL encoder\n"); return 3; }
    SEL draw = @selector(drawMeshThreadgroups:threadsPerObjectThreadgroup:threadsPerMeshThreadgroup:);
    Method base = class_getInstanceMethod(NSClassFromString(@"_MTLCommandEncoder"), draw);
    Method actual = class_getInstanceMethod(object_getClass(enc), draw);
    if (!actual || (base && method_getImplementation(actual) == method_getImplementation(base))) {
        // The paravirt encoder inherits a recursive base fallback on this OS.
        // respondsToSelector: alone incorrectly reports this API as usable.
        [enc endEncoding];
        printf("MESH SKIP encoder=%s inherits unimplemented base draw method\n", object_getClassName(enc));
        return 77;
    }
    [enc setRenderPipelineState:ps];
    [enc drawMeshThreadgroups:MTLSizeMake(1,1,1) threadsPerObjectThreadgroup:MTLSizeMake(1,1,1) threadsPerMeshThreadgroup:MTLSizeMake(3,1,1)];
    [enc endEncoding];
    [cb commit]; [cb waitUntilCompleted];
    if (cb.status != MTLCommandBufferStatusCompleted || cb.error) {
        printf("MESH FAIL command buffer: %s\n", cb.error.description.UTF8String ?: "incomplete"); return 4;
    }
    uint8_t px[4] = {0};
    readCenter(tex, px);
    int ok = px[0] == 0 && px[1] == 0 && px[2] == 255 && px[3] == 255;
    printf("MESH triangle center BGRA=(%u,%u,%u,%u) %s\n", px[0],px[1],px[2],px[3],ok?"PASS":"FAIL");
    return ok ? 0 : 5;
}

static int raytrace_probe(id<MTLDevice> d) {
    if (@available(macOS 12.0, *)) {
        printf("RAYTRACE supportsRaytracing=%d supportsRaytracingFromRender=%d\n",
               d.supportsRaytracing, d.supportsRaytracingFromRender);
        if (!d.supportsRaytracing) { printf("RAYTRACE SKIP not advertised\n"); return 77; }
        SEL sel = NSSelectorFromString(@"newAccelerationStructureWithSize:");
        if (![d respondsToSelector:sel]) { printf("RAYTRACE SKIP device lacks newAccelerationStructureWithSize:\n"); return 8; }
        // Direct API (header present in SDK 27):
        id<MTLAccelerationStructure> as = [d newAccelerationStructureWithSize:256];
        printf("RAYTRACE allocation-only accelStruct(256)=%p %s (not an execution test)\n", as, as?"CREATED":"nil");
        return as ? 0 : 9;
    }
    printf("RAYTRACE SKIP unavailable\n");
    return 8;
}

int main(void) {
    setvbuf(stdout, NULL, _IONBF, 0);
    @autoreleasepool {
        id<MTLDevice> d = MTLCreateSystemDefaultDevice();
        if (!d) { printf("no Metal device\n"); return 99; }
        printf("device=%s Apple7=%d Apple9=%d Metal3=%d Metal4=%d\n",
            d.name.UTF8String,
            [d supportsFamily:MTLGPUFamilyApple7],
            [d supportsFamily:MTLGPUFamilyApple9],
            [d supportsFamily:(MTLGPUFamily)5001],
            [d supportsFamily:(MTLGPUFamily)5002]);
        int rc1 = basic_triangle(d, makeTarget(d));
        int rc2 = mesh_render(d);
        int rc4 = raytrace_probe(d);
        printf("RESULT basic=%d mesh=%d raytrace=%d (77=unsupported/skipped)\n", rc1, rc2, rc4);
        if (rc1) return rc1;
        const char *requireMesh = getenv("AP7_REQUIRE_MESH");
        if (rc2 && (rc2 != 77 || (requireMesh && requireMesh[0] == '1'))) return rc2;
        return rc4 == 77 ? 0 : rc4;
    }
}
