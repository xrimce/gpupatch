// metal3render_test.m — does "Metal 3" actually render on the paravirt device?
//  1) BASIC: classic vertex/fragment triangle -> offscreen texture -> readback
//  2) MESHCOMPILE: mesh+object kernels compile at MTLLanguageVersion3_0
//  3) MESHPIPE: classic MTLMeshPipelineDescriptor runtime class (removed in
//     macOS 27 headers/runtime; mesh moved to MTL4MeshRenderPipelineDescriptor)
//  4) RAYTRACE: acceleration-structure creation (ray tracing is a Metal3-era
//     feature gated on modern GPU families)
// Build: clang -fobjc-arc -framework Foundation -framework Metal -O2 -o metal3render_test metal3render_test.m
// Run:   ./metal3render_test
//        DYLD_INSERT_LIBRARIES=$PWD/libapple7fix.dylib AP7_METAL3=1 ./metal3render_test

#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#include <stdio.h>
#include <string.h>

static id<MTLTexture> makeTarget(id<MTLDevice> d) {
    MTLTextureDescriptor *td = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatBGRA8Unorm width:64 height:64 mipmapped:NO];
    td.usage = MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead;
    td.storageMode = MTLStorageModeShared;
    return [d newTextureWithDescriptor:td];
}

static void readCenter(id<MTLTexture> tex, uint8_t px[4]) {
    [tex getBytes:px bytesPerRow:64*4 fromRegion:MTLRegionMake2D(32,32,1,1) mipmapLevel:0];
}

static int basic_triangle(id<MTLDevice> d, id<MTLTexture> tex) {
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
    MTLRenderPassDescriptor *rp = [MTLRenderPassDescriptor renderPassDescriptor];
    rp.colorAttachments[0].texture = tex;
    rp.colorAttachments[0].loadAction = MTLLoadActionClear;
    rp.colorAttachments[0].storeAction = MTLStoreActionStore;
    rp.colorAttachments[0].clearColor = MTLClearColorMake(0,0,0,1);
    id<MTLRenderCommandEncoder> enc = [cb renderCommandEncoderWithDescriptor:rp];
    [enc setRenderPipelineState:ps];
    [enc drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3];
    [enc endEncoding];
    [cb commit]; [cb waitUntilCompleted];
    if (cb.error) { printf("BASIC FAIL cmdbuf: %s\n", [[cb.error description] UTF8String]); return 3; }
    uint8_t px[4] = {0};
    readCenter(tex, px);
    int ok = (px[1] > 150 && px[0] < 100 && px[2] < 100); // green-dominant fragment
    printf("BASIC triangle center BGRA=(%u,%u,%u,%u) %s\n", px[0],px[1],px[2],px[3], ok?"PASS":"FAIL(pixel)");
    return ok ? 0 : 4;
}

static int mesh_compile(id<MTLDevice> d) {
    NSString *src = @"#include <metal_stdlib>\nusing namespace metal;\nstruct VOut{ float4 position [[position]]; };\nstruct PrimOut{ float4 color [[attribute(0)]]; };\nkernel void mesh_main(mesh<VOut,PrimOut,3,1,topology::triangle> m [[mesh_out]], uint lid [[threadgroup_position_in_threadgroup]]){ float2 p[3]={float2(-0.8,-0.8),float2(0.8,-0.8),float2(0.0,0.8)}; if(lid<3){ VOut v; v.position=float4(p[lid],0,1); m.set_vertex(lid,v); } if(lid==0){ PrimOut po; po.color=float4(1,0,0,1); m.set_primitive(0,po); m.set_primitive_count(1); m.set_indices(0, uchar3(0,1,2)); } }\nkernel void object_main(threadgroup uint32_t &prim [[primitive_count]], uint lid [[threadgroup_position_in_threadgroup]]){ if(lid==0) prim=1; }\n";
    MTLCompileOptions *opts = [[MTLCompileOptions alloc] init];
    opts.languageVersion = MTLLanguageVersion3_0;
    NSError *err = nil;
    id<MTLLibrary> lib = [d newLibraryWithSource:src options:opts error:&err];
    if (!lib) { NSString *dsc=[[err localizedDescription] stringByReplacingOccurrencesOfString:@"\n" withString:@" | "]; if(dsc.length>220) dsc=[dsc substringToIndex:220]; printf("MESHCOMPILE FAIL: %s\n", [dsc UTF8String]); return 1; }
    id<MTLFunction> mf = [lib newFunctionWithName:@"mesh_main"];
    id<MTLFunction> of = [lib newFunctionWithName:@"object_main"];
    printf("MESHCOMPILE meshFn=%p objectFn=%p %s\n", mf, of, (mf&&of)?"PASS":"FAIL(missing fn)");
    return (mf&&of) ? 0 : 2;
}

static int mesh_pipeline_class(void) {
    Class classic = NSClassFromString(@"MTLMeshPipelineDescriptor");
    Class mt4 = NSClassFromString(@"MTL4MeshRenderPipelineDescriptor");
    printf("MESHPIPE classic MTLMeshPipelineDescriptor=%s MTL4MeshRenderPipelineDescriptor=%s\n",
        classic?"exists":"MISSING", mt4?"exists":"MISSING");
    // Classic mesh rendering cannot be exercised on macOS 27: the
    // descriptor class was removed and mesh moved to the MTL4 API
    // (which requires Metal4, not claimed by the patch).
    return classic ? 0 : 7;
}

static int raytrace_probe(id<MTLDevice> d) {
    if (@available(macOS 12.0, *)) {
        __weak id<MTLDevice> wd = d;
        (void)wd;
        SEL sel = NSSelectorFromString(@"newAccelerationStructureWithSize:");
        if (![d respondsToSelector:sel]) { printf("RAYTRACE SKIP device lacks newAccelerationStructureWithSize:\n"); return 8; }
        // Direct API (header present in SDK 27):
        id<MTLAccelerationStructure> as = [d newAccelerationStructureWithSize:256];
        printf("RAYTRACE accelStruct(256)=%p %s\n", as, as?"CREATED":"nil");
        return as ? 0 : 9;
    }
    printf("RAYTRACE SKIP unavailable\n");
    return 8;
}

int main(void) {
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
        int rc2 = mesh_compile(d);
        int rc3 = mesh_pipeline_class();
        int rc4 = raytrace_probe(d);
        printf("RESULT basic=%d meshcompile=%d meshpipe=%d raytrace=%d\n", rc1, rc2, rc3, rc4);
        return 0;
    }
}
