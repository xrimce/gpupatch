#import <Metal/Metal.h>
#define IS(x) (!strcmp(argv[1],#x))
static MTLTensorExtents *extent(NSInteger n){return [[MTLTensorExtents alloc]initWithRank:1 values:&n];}
int main(int argc,char **argv){@autoreleasepool{
 setbuf(stdout,NULL);
 id<MTLDevice>d=MTLCreateSystemDefaultDevice(); NSError *err=nil;
 id<MTLCommandQueue>q=[d newCommandQueue]; id<MTLCommandBuffer>c=[q commandBuffer];
 printf("%s pull=%d bary=%d rog=%d float=%d msaa=%d lod=%d\n",d.name.UTF8String,d.supportsPullModelInterpolation,d.supportsShaderBarycentricCoordinates,d.rasterOrderGroupsSupported,d.supports32BitFloatFiltering,d.supports32BitMSAA,d.supportsQueryTextureLOD);
 if(IS(tensor)){
  MTLTensorDescriptor *td=[MTLTensorDescriptor new]; td.dimensions=extent(4); td.dataType=MTLTensorDataTypeFloat32; td.storageMode=MTLStorageModeShared;
  id<MTLTensor>t=[d newTensorWithDescriptor:td error:&err]; NSLog(@"tensor=%d %@",!!t,err); if(!t)return 1;
  float in[]={1,3,5,7},out[4]={0};[t replaceSliceOrigin:extent(0) sliceDimensions:extent(4) withBytes:in strides:extent(1)];
  [t getBytes:out strides:extent(1) fromSliceOrigin:extent(0) sliceDimensions:extent(4)];printf("tensor %g %g %g %g\n",out[0],out[1],out[2],out[3]);return memcmp(in,out,16)!=0;
 }
 if(IS(sparse)){
  MTLHeapDescriptor *hd=[MTLHeapDescriptor new];hd.type=MTLHeapTypeSparse;hd.storageMode=MTLStorageModePrivate;hd.size=16<<20;
  id<MTLHeap>h=[d newHeapWithDescriptor:hd];printf("heap=%d\n",!!h);if(!h)return 1;
  MTLTextureDescriptor *td=[MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA8Unorm width:1024 height:1024 mipmapped:NO];td.storageMode=MTLStorageModePrivate;
  id<MTLTexture>t=[h newTextureWithDescriptor:td];printf("texture=%d sparse=%d\n",!!t,t.isSparse);return !t;
 }
 id<MTLBuffer>b=[d newBufferWithLength:4096 options:0];
 if(IS(resident)||IS(counter)){
  id<MTLResidencySet>rs=nil;id<MTLCounterSampleBuffer>cs=nil;
  if(IS(resident)){
   rs=[d newResidencySetWithDescriptor:[MTLResidencySetDescriptor new] error:&err];NSLog(@"set=%d %@",!!rs,err);if(!rs)return 1;
   [rs addAllocation:b];[rs commit];[c useResidencySet:rs];printf("count=%lu\n",rs.allocationCount);
  }else{
   MTLCounterSampleBufferDescriptor *sd=[MTLCounterSampleBufferDescriptor new];sd.sampleCount=2;sd.storageMode=MTLStorageModeShared;
   for(id<MTLCounterSet>s in d.counterSets){NSLog(@"%@",s.name);if([s.name isEqual:MTLCommonCounterSetTimestamp])sd.counterSet=s;}
   if(!sd.counterSet){puts("no timestamp set");return 1;}
   cs=[d newCounterSampleBufferWithDescriptor:sd error:&err];if(!cs){NSLog(@"%@",err);return 1;}
  }
  MTLBlitPassDescriptor *pass=[MTLBlitPassDescriptor new];if(cs){pass.sampleBufferAttachments[0].sampleBuffer=cs;pass.sampleBufferAttachments[0].startOfEncoderSampleIndex=0;pass.sampleBufferAttachments[0].endOfEncoderSampleIndex=1;}
  id<MTLBlitCommandEncoder>bl=[c blitCommandEncoderWithDescriptor:pass];[bl fillBuffer:b range:NSMakeRange(0,4096) value:42];[bl endEncoding];[c commit];[c waitUntilCompleted];printf("status=%lu byte=%d\n",c.status,*(unsigned char*)b.contents);
  if(cs)NSLog(@"%@",[cs resolveCounterRange:NSMakeRange(0,2)]);return 0;
 }
 NSString *pre=@"#include <metal_stdlib>\nusing namespace metal;\n";
 id<MTLTexture>out=nil;
 if(IS(dynamic)){
  NSString *src=[pre stringByAppendingString:@"kernel void k(texture2d<float> t [[texture(0)]],sampler s [[sampler(0)]],device float *b [[buffer(0)]]){float2 uv=float2(0.5);b[0]=t.calculate_clamped_lod(s,uv);b[1]=t.calculate_unclamped_lod(s,uv);}"];
  id<MTLLibrary>lib=[d newLibraryWithSource:src options:nil error:&err];if(!lib){NSLog(@"%@",err);return 1;}
  id<MTLComputePipelineState>p=[d newComputePipelineStateWithFunction:[lib newFunctionWithName:@"k"] error:&err];if(!p){NSLog(@"%@",err);return 1;}
  id<MTLTexture>t=[d newTextureWithDescriptor:[MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatR32Float width:8 height:8 mipmapped:YES]];
  memset(b.contents,255,4096);
  id<MTLComputeCommandEncoder>e=[c computeCommandEncoder];[e setComputePipelineState:p];[e setTexture:t atIndex:0];
  for(int i=0;i<2;i++){
   MTLSamplerDescriptor *sd=[MTLSamplerDescriptor new];sd.mipFilter=MTLSamplerMipFilterLinear;sd.lodMinClamp=i?2.5:0.75;
   [e setSamplerState:[d newSamplerStateWithDescriptor:sd] atIndex:0];[e setBuffer:b offset:i*256 atIndex:0];[e dispatchThreadgroups:MTLSizeMake(1,1,1) threadsPerThreadgroup:MTLSizeMake(1,1,1)];
  }
  [e endEncoding];[c commit];[c waitUntilCompleted];float *z=b.contents;printf("status=%lu pairs=%g %g / %g %g\n",c.status,z[0],z[1],z[64],z[65]);return 0;
 }else if(IS(filter)||IS(lod)){
  NSString *src=[pre stringByAppendingFormat:@"kernel void k(texture2d<float> t [[texture(0)]],device float *b [[buffer(0)]]){constexpr sampler s(filter::linear,mip_filter::linear,lod_clamp(1.0f,2.0f));float2 uv=float2(0.5);b[0]=%@;b[1]=t.get_width();}",IS(filter)?@"t.sample(s,uv,level(1)).r":@"t.calculate_clamped_lod(s,uv)"];
  id<MTLLibrary>lib=[d newLibraryWithSource:src options:nil error:&err];if(!lib){NSLog(@"%@",err);return 1;}
  id<MTLComputePipelineState>p=[d newComputePipelineStateWithFunction:[lib newFunctionWithName:@"k"] error:&err];if(!p){NSLog(@"%@",err);return 1;}
  MTLTextureDescriptor *td=[MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatR32Float width:4 height:4 mipmapped:YES];td.storageMode=MTLStorageModeShared;
  id<MTLTexture>t=[d newTextureWithDescriptor:td];float values[]={2,4,8,10};[t replaceRegion:MTLRegionMake2D(0,0,2,2) mipmapLevel:1 withBytes:values bytesPerRow:8];
  id<MTLComputeCommandEncoder>e=[c computeCommandEncoder];[e setComputePipelineState:p];[e setTexture:t atIndex:0];[e setBuffer:b offset:0 atIndex:0];[e dispatchThreadgroups:MTLSizeMake(1,1,1) threadsPerThreadgroup:MTLSizeMake(1,1,1)];[e endEncoding];
 }else{
  NSString *src=[pre stringByAppendingString:@"struct V{float4 p [[position]];float a;};vertex V v(uint i [[vertex_id]]){return {float4(i==1?3:-1,i==2?3:-1,0,1),i==1?1.f:0.f};}"];
  if(IS(bary))src=[src stringByAppendingString:@"fragment float f(float3 w [[barycentric_coord]]){return w.y;}"];
  if(IS(pull))src=[src stringByAppendingString:@"struct I{interpolant<float,interpolation::perspective> a;};fragment float f(I i [[stage_in]]){return i.a.interpolate_at_center();}"];
  if(IS(rog))src=[src stringByAppendingString:@"struct C{float x [[color(0),raster_order_group(0)]];};fragment C f(C c){return {c.x+1};}"];
  if(IS(msaa))src=[src stringByAppendingString:@"fragment float f(uint i [[sample_id]]){return float(i);}"];
  id<MTLLibrary>lib=[d newLibraryWithSource:src options:nil error:&err];if(!lib){NSLog(@"%@",err);return 1;}
  MTLRenderPipelineDescriptor *pd=[MTLRenderPipelineDescriptor new];pd.vertexFunction=[lib newFunctionWithName:@"v"];pd.fragmentFunction=[lib newFunctionWithName:@"f"];pd.colorAttachments[0].pixelFormat=MTLPixelFormatR32Float;pd.rasterSampleCount=IS(msaa)?4:1;
  id<MTLRenderPipelineState>p=[d newRenderPipelineStateWithDescriptor:pd error:&err];if(!p){NSLog(@"%@",err);return 1;}
  MTLTextureDescriptor *td=[MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatR32Float width:4 height:4 mipmapped:NO];td.usage=MTLTextureUsageRenderTarget;td.storageMode=MTLStorageModeShared;out=[d newTextureWithDescriptor:td];
  MTLRenderPassDescriptor *pass=[MTLRenderPassDescriptor new];id a=pass.colorAttachments[0];[a setTexture:out];[a setLoadAction:MTLLoadActionClear];[a setStoreAction:MTLStoreActionStore];
  if(IS(msaa)){td.textureType=MTLTextureType2DMultisample;td.sampleCount=4;td.storageMode=MTLStorageModePrivate;[a setTexture:[d newTextureWithDescriptor:td]];[a setResolveTexture:out];[a setStoreAction:MTLStoreActionMultisampleResolve];}
  id<MTLRenderCommandEncoder>e=[c renderCommandEncoderWithDescriptor:pass];[e setRenderPipelineState:p];[e drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3 instanceCount:IS(rog)?7:1];[e endEncoding];
 }
 [c commit];[c waitUntilCompleted];if(c.error)NSLog(@"%@",c.error);float *z=b.contents;if(out)[out getBytes:z bytesPerRow:16 fromRegion:MTLRegionMake2D(0,0,4,4) mipmapLevel:0];printf("status=%lu result=%g %g %g %g\n",c.status,z[0],z[1],z[2],z[3]);return 0;
}}
