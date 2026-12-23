// Isolated execution checks. RT is attempted even when its getter says NO;
// run only under an external timeout and check GPU recoveries before/after.
#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#import <objc/message.h>
#include <stdio.h>
#include <string.h>

static int lod(id<MTLDevice> d) {
    NSError *err=nil;
    NSString *src=@"#include <metal_stdlib>\nusing namespace metal;\nstruct V{float4 p[[position]];float2 uv;};\nvertex V vs(uint i[[vertex_id]]){float2 p[3]={float2(-1,-1),float2(3,-1),float2(-1,3)};V v;v.p=float4(p[i],0,1);v.uv=(p[i]+1)*2;return v;}\nfragment float4 fs(V v[[stage_in]],texture2d<float> t[[texture(0)]]){constexpr sampler s(coord::normalized,address::clamp_to_edge,filter::linear,mip_filter::linear);float l=t.calculate_clamped_lod(s,v.uv);return float4(l/8.0,0,0,1);}\n";
    id<MTLLibrary> lib=[d newLibraryWithSource:src options:nil error:&err];
    if(!lib){printf("LOD FAIL compile %s\n",err.description.UTF8String);return 1;}
    MTLRenderPipelineDescriptor *pd=[MTLRenderPipelineDescriptor new];pd.vertexFunction=[lib newFunctionWithName:@"vs"];pd.fragmentFunction=[lib newFunctionWithName:@"fs"];pd.colorAttachments[0].pixelFormat=MTLPixelFormatBGRA8Unorm;
    id<MTLRenderPipelineState> ps=[d newRenderPipelineStateWithDescriptor:pd error:&err];
    if(!ps){printf("LOD FAIL pipeline %s\n",err.description.UTF8String);return 2;}
    MTLTextureDescriptor *td=[MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatBGRA8Unorm width:64 height:64 mipmapped:NO];td.storageMode=MTLStorageModeShared;td.usage=MTLTextureUsageRenderTarget;
    id<MTLTexture> dst=[d newTextureWithDescriptor:td];
    MTLTextureDescriptor *sd=[MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA8Unorm width:64 height:64 mipmapped:YES];sd.usage=MTLTextureUsageShaderRead;
    id<MTLTexture> source=[d newTextureWithDescriptor:sd];
    id<MTLCommandQueue> q=[d newCommandQueue];id<MTLCommandBuffer> cb=[q commandBuffer];
    if(!dst || !source || !cb){puts("LOD FAIL allocation");return 3;}
    MTLRenderPassDescriptor *rp=[MTLRenderPassDescriptor renderPassDescriptor];rp.colorAttachments[0].texture=dst;rp.colorAttachments[0].loadAction=MTLLoadActionClear;rp.colorAttachments[0].storeAction=MTLStoreActionStore;
    id<MTLRenderCommandEncoder> enc=[cb renderCommandEncoderWithDescriptor:rp];if(!enc)return 4;
    [enc setRenderPipelineState:ps];[enc setFragmentTexture:source atIndex:0];[enc drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3];[enc endEncoding];[cb commit];[cb waitUntilCompleted];
    if(cb.status!=MTLCommandBufferStatusCompleted || cb.error){printf("LOD FAIL command %s\n",cb.error.description.UTF8String);return 5;}
    unsigned char px[4]={0};[dst getBytes:px bytesPerRow:4 fromRegion:MTLRegionMake2D(32,32,1,1) mipmapLevel:0];
    BOOL ok=px[0]==0 && px[1]==0 && px[2]>=63 && px[2]<=65 && px[3]==255;
    printf("LOD %s BGRA=%u,%u,%u,%u expected=0,0,64,255\n",ok?"PASS":"FAIL",px[0],px[1],px[2],px[3]);return ok?0:6;
}

static int rt(id<MTLDevice> d) {
    NSError *err=nil;
    NSString *src=@"#include <metal_stdlib>\n#include <metal_raytracing>\nusing namespace metal;using namespace raytracing;\nkernel void trace(primitive_acceleration_structure a[[buffer(0)]],device uint *out[[buffer(1)]]){ray r;r.origin=float3(0,0,1);r.direction=float3(0,0,-1);r.min_distance=0;r.max_distance=10;intersector<triangle_data> i;auto h=i.intersect(r,a);out[0]=(h.type==intersection_type::triangle)?1:0;}\n";
    MTLCompileOptions *options=[MTLCompileOptions new];options.languageVersion=MTLLanguageVersion3_0;
    id<MTLLibrary> lib=[d newLibraryWithSource:src options:options error:&err];
    if(!lib){printf("RT FAIL compile %s\n",err.description.UTF8String);return 1;}
    id<MTLComputePipelineState> ps=[d newComputePipelineStateWithFunction:[lib newFunctionWithName:@"trace"] error:&err];
    if(!ps){printf("RT FAIL pipeline %s\n",err.description.UTF8String);return 2;}
    float vertices[]={-1,-1,0,1,-1,0,0,1,0};
    id<MTLBuffer> vb=[d newBufferWithBytes:vertices length:sizeof(vertices) options:MTLResourceStorageModeShared];
    MTLAccelerationStructureTriangleGeometryDescriptor *g=[MTLAccelerationStructureTriangleGeometryDescriptor descriptor];g.vertexBuffer=vb;g.vertexStride=3*sizeof(float);g.triangleCount=1;
    MTLPrimitiveAccelerationStructureDescriptor *desc=[MTLPrimitiveAccelerationStructureDescriptor descriptor];desc.geometryDescriptors=@[g];
    MTLAccelerationStructureSizes sizes=[d accelerationStructureSizesWithDescriptor:desc];
    printf("RT sizes structure=%zu scratch=%zu\n",(size_t)sizes.accelerationStructureSize,(size_t)sizes.buildScratchBufferSize);
    if(!sizes.accelerationStructureSize || !sizes.buildScratchBufferSize){puts("RT FAIL unsupported sizes");return 3;}
    id<MTLAccelerationStructure> as=[d newAccelerationStructureWithSize:sizes.accelerationStructureSize];
    id<MTLBuffer> scratch=[d newBufferWithLength:sizes.buildScratchBufferSize options:MTLResourceStorageModePrivate];
    uint32_t sentinel=0xdeadbeef;id<MTLBuffer> out=[d newBufferWithBytes:&sentinel length:sizeof(sentinel) options:MTLResourceStorageModeShared];
    id<MTLCommandQueue> q=[d newCommandQueue];id<MTLCommandBuffer> cb=[q commandBuffer];
    if(!as || !scratch || !out || !cb){puts("RT FAIL allocation");return 4;}
    id<MTLAccelerationStructureCommandEncoder> ae=[cb accelerationStructureCommandEncoder];if(!ae){puts("RT FAIL encoder unavailable");return 5;}
    [ae buildAccelerationStructure:as descriptor:desc scratchBuffer:scratch scratchBufferOffset:0];[ae endEncoding];
    id<MTLComputeCommandEncoder> ce=[cb computeCommandEncoder];if(!ce)return 5;
    [ce setComputePipelineState:ps];[ce setAccelerationStructure:as atBufferIndex:0];[ce setBuffer:out offset:0 atIndex:1];[ce dispatchThreadgroups:MTLSizeMake(1,1,1) threadsPerThreadgroup:MTLSizeMake(1,1,1)];[ce endEncoding];[cb commit];[cb waitUntilCompleted];
    if(cb.status!=MTLCommandBufferStatusCompleted || cb.error){printf("RT FAIL command %s\n",cb.error.description.UTF8String);return 6;}
    uint32_t value=*(uint32_t*)out.contents;printf("RT %s result=%u expected=1\n",value==1?"PASS":"FAIL",value);return value==1?0:7;
}

int main(int argc,const char **argv) { @autoreleasepool {
    setvbuf(stdout,NULL,_IONBF,0);id<MTLDevice> d=MTLCreateSystemDefaultDevice();if(!d)return 99;
    SEL lodSel=sel_registerName("supportsQueryTextureLOD");
    BOOL advertisedLOD=[d respondsToSelector:lodSel]?((BOOL(*)(id,SEL))objc_msgSend)(d,lodSel):NO;
    printf("DEVICE %s RT=%d LOD=%d Apple9=%d Metal3=%d\n",d.name.UTF8String,d.supportsRaytracing,advertisedLOD,[d supportsFamily:MTLGPUFamilyApple9],[d supportsFamily:MTLGPUFamilyMetal3]);
    if(argc!=2)return 64;
    @try {if(!strcmp(argv[1],"lod"))return lod(d);if(!strcmp(argv[1],"rt"))return rt(d);}
    @catch(NSException *e){printf("EXCEPTION %s: %s\n",e.name.UTF8String,e.reason.UTF8String);return 70;}
    return 64;
} }
