// Isolated mesh-path experiment; never substitutes a fake successful draw.
#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#import <objc/runtime.h>
#include <dlfcn.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static BOOL interesting(const char *s) {
    return strstr(s, "Mesh") || strstr(s, "mesh") || strstr(s, "Object") ||
           strstr(s, "drawPrimitives") || strstr(s, "setRenderPipelineState");
}

static void dump(id object, const char *label, BOOL all) {
    printf("OBJECT %s class=%s\n", label, object_getClassName(object));
    for (Class cls = object_getClass(object); cls && cls != [NSObject class];
         cls = class_getSuperclass(cls)) {
        unsigned count = 0;
        Method *methods = class_copyMethodList(cls, &count);
        printf("CLASS %s owns=%u\n", class_getName(cls), count);
        for (unsigned i = 0; i < count; ++i) {
            const char *name = sel_getName(method_getName(methods[i]));
            if (!all && !interesting(name)) continue;
            IMP imp = method_getImplementation(methods[i]);
            Dl_info info = {0};
            dladdr((const void *)imp, &info);
            printf("METHOD owner=%s selector=%s ABI=%s IMP=%p symbol=%s image=%s\n",
                   class_getName(cls), name, method_getTypeEncoding(methods[i]),
                   (void *)imp, info.dli_sname ?: "?", info.dli_fname ?: "?");
        }
        free(methods);
    }
}

static int run(const char *mode) {
    id<MTLDevice> d = MTLCreateSystemDefaultDevice();
    if (!d) return 99;
    printf("DEVICE class=%s name=%s Apple9=%d Metal3=%d mode=%s\n",
           object_getClassName(d), d.name.UTF8String,
           [d supportsFamily:(MTLGPUFamily)1009],
           [d supportsFamily:(MTLGPUFamily)5001], mode);
    NSString *source = @"#include <metal_stdlib>\nusing namespace metal;\n"
        "struct VOut { float4 position [[position]]; };\n"
        "[[mesh]] void mesh_main(mesh<VOut,void,3,1,topology::triangle> m, "
        "uint lid [[thread_index_in_threadgroup]]) {\n"
        "float2 p[3]={float2(-0.8,-0.8),float2(0.8,-0.8),float2(0.0,0.8)};\n"
        "if(lid<3){ VOut v; v.position=float4(p[lid],0,1); "
        "m.set_vertex(lid,v); m.set_index(lid,lid); }\n"
        "if(lid==0) m.set_primitive_count(1); }\n"
        "fragment float4 mesh_fragment(VOut in [[stage_in]]) { return float4(1,0,0,1); }\n";
    MTLCompileOptions *opts = [MTLCompileOptions new];
    opts.languageVersion = MTLLanguageVersion3_0;
    NSError *error = nil;
    id<MTLLibrary> lib = [d newLibraryWithSource:source options:opts error:&error];
    if (!lib) { printf("FAIL library=%s\n", error.description.UTF8String); return 1; }
    MTLMeshRenderPipelineDescriptor *pd = [MTLMeshRenderPipelineDescriptor new];
    pd.meshFunction = [lib newFunctionWithName:@"mesh_main"];
    pd.fragmentFunction = [lib newFunctionWithName:@"mesh_fragment"];
    pd.maxTotalThreadsPerMeshThreadgroup = 3;
    pd.colorAttachments[0].pixelFormat = MTLPixelFormatBGRA8Unorm;
    printf("STEP create mesh pipeline\n");
    id<MTLRenderPipelineState> ps = [d newRenderPipelineStateWithMeshDescriptor:pd
        options:MTLPipelineOptionNone reflection:nil error:&error];
    if (!ps) { printf("FAIL pipeline=%s\n", error.description.UTF8String); return 2; }
    printf("PIPELINE created class=%s\n", object_getClassName(ps));
    MTLTextureDescriptor *td = [MTLTextureDescriptor
        texture2DDescriptorWithPixelFormat:MTLPixelFormatBGRA8Unorm
        width:64 height:64 mipmapped:NO];
    td.usage = MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead;
    td.storageMode = MTLStorageModeShared;
    id<MTLTexture> tex = [d newTextureWithDescriptor:td];
    id<MTLCommandQueue> q = [d newCommandQueue];
    id<MTLCommandBuffer> cb = [q commandBuffer];
    if (!tex || !q || !cb) return 3;
    uint8_t initial[64 * 64 * 4];
    for (unsigned i = 0; i < sizeof(initial); i += 4) {
        initial[i] = 255; initial[i + 1] = 0;
        initial[i + 2] = 255; initial[i + 3] = 255;
    }
    [tex replaceRegion:MTLRegionMake2D(0, 0, 64, 64) mipmapLevel:0
             withBytes:initial bytesPerRow:64 * 4];
    MTLRenderPassDescriptor *rp = [MTLRenderPassDescriptor renderPassDescriptor];
    rp.colorAttachments[0].texture = tex;
    rp.colorAttachments[0].loadAction = MTLLoadActionClear;
    rp.colorAttachments[0].storeAction = MTLStoreActionStore;
    rp.colorAttachments[0].clearColor = MTLClearColorMake(0, 0, 1, 1);
    BOOL inventory = !strcmp(mode, "dump");
    BOOL parallel = !strcmp(mode, "parallel");
    id<MTLParallelRenderCommandEncoder> parent = nil;
    id<MTLRenderCommandEncoder> enc = nil;
    printf("STEP create %s encoder\n", parallel ? "parallel child" : "normal");
    if (parallel) {
        parent = [cb parallelRenderCommandEncoderWithDescriptor:rp];
        enc = [parent renderCommandEncoder];
    } else {
        enc = [cb renderCommandEncoderWithDescriptor:rp];
    }
    if (!enc) { printf("FAIL encoder unavailable\n"); return 4; }
    if (inventory) {
        dump(enc, "normal encoder", NO);
        dump(ps, "mesh pipeline", YES);
        dump(cb, "command buffer", NO);
        [enc endEncoding];
        id<MTLCommandBuffer> other = [q commandBuffer];
        printf("STEP inventory parallel encoder\n");
        parent = [other parallelRenderCommandEncoderWithDescriptor:rp];
        if (parent) {
            dump(parent, "parallel parent", NO);
            id<MTLRenderCommandEncoder> child = [parent renderCommandEncoder];
            if (child) { dump(child, "parallel child", NO); [child endEncoding]; }
            [parent endEncoding];
        }
        printf("INVENTORY complete (no GPU submission)\n");
        return 0;
    }
    printf("ENCODER class=%s parent=%s\n", object_getClassName(enc),
           parent ? object_getClassName(parent) : "none");
    printf("STEP set mesh pipeline\n");
    [enc setRenderPipelineState:ps];
    if (!strcmp(mode, "classic")) {
        printf("STEP classic draw with mesh pipeline\n");
        [enc drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3];
    } else if (!strcmp(mode, "indirect")) {
        SEL sel = @selector(drawMeshThreadgroupsWithIndirectBuffer:indirectBufferOffset:threadsPerObjectThreadgroup:threadsPerMeshThreadgroup:);
        if (![enc respondsToSelector:sel]) { printf("UNAVAILABLE indirect selector\n"); return 77; }
        uint32_t args[] = {1, 1, 1};
        id<MTLBuffer> buf = [d newBufferWithBytes:args length:sizeof(args)
                                       options:MTLResourceStorageModeShared];
        if (!buf) return 5;
        printf("STEP indirect mesh draw\n");
        [enc drawMeshThreadgroupsWithIndirectBuffer:buf indirectBufferOffset:0
            threadsPerObjectThreadgroup:MTLSizeMake(1, 1, 1)
            threadsPerMeshThreadgroup:MTLSizeMake(3, 1, 1)];
    } else {
        printf("STEP direct mesh draw\n");
        [enc drawMeshThreadgroups:MTLSizeMake(1, 1, 1)
            threadsPerObjectThreadgroup:MTLSizeMake(1, 1, 1)
            threadsPerMeshThreadgroup:MTLSizeMake(3, 1, 1)];
    }
    [enc endEncoding];
    if (parent) [parent endEncoding];
    printf("STEP commit\n");
    [cb commit];
    [cb waitUntilCompleted];
    printf("COMMAND status=%lu error=%s\n", (unsigned long)cb.status,
           cb.error.description.UTF8String ?: "none");
    uint8_t center[4] = {0}, corner[4] = {0};
    [tex getBytes:center bytesPerRow:4 fromRegion:MTLRegionMake2D(32,32,1,1) mipmapLevel:0];
    [tex getBytes:corner bytesPerRow:4 fromRegion:MTLRegionMake2D(0,0,1,1) mipmapLevel:0];
    BOOL pixels = center[0] == 0 && center[1] == 0 && center[2] == 255 && center[3] == 255 &&
                  corner[0] == 255 && corner[1] == 0 && corner[2] == 0 && corner[3] == 255;
    printf("PIXELS center BGRA=%u,%u,%u,%u corner BGRA=%u,%u,%u,%u %s\n",
           center[0],center[1],center[2],center[3],corner[0],corner[1],corner[2],corner[3],
           pixels ? "MATCH" : "FAIL");
    return cb.status == MTLCommandBufferStatusCompleted && !cb.error && pixels ? 0 : 6;
}

int main(int argc, const char **argv) {
    setvbuf(stdout, NULL, _IONBF, 0);
    if (argc != 2 || (strcmp(argv[1], "dump") && strcmp(argv[1], "parallel") &&
        strcmp(argv[1], "indirect") && strcmp(argv[1], "classic") && strcmp(argv[1], "direct"))) return 64;
    @autoreleasepool {
        @try { return run(argv[1]); }
        @catch (NSException *exception) {
            printf("EXCEPTION %s: %s\n", exception.name.UTF8String, exception.reason.UTF8String);
            return 70;
        }
    }
}
