#import <Metal/Metal.h>
#import <MetalPerformanceShaders/MetalPerformanceShaders.h>
#include <cmath>
#include <ctime>
#define IS(x) (!strcmp(argv[1],#x))
#define S(x) MTLSizeMake(x,1,1)
using Buffer=id<MTLBuffer>;
using CB=id<MTLCommandBuffer>;
using PS=id<MTLComputePipelineState>;
static id<MTLDevice>d;
static id<MTLCommandQueue>q;
static NSError *error;
static void check(bool ok){if(!ok){NSLog(@"failed %@",error);exit(1);}}
static Buffer buf(size_t n){Buffer b=[d newBufferWithLength:n options:0];check(b!=nil);memset(b.contents,0xff,n);return b;}
static void finish(CB c,bool commit=true){if(commit)[c commit];[c waitUntilCompleted];if(c.status!=MTLCommandBufferStatusCompleted){NSLog(@"%@",c.error);exit(2);}}
static id<MTLFunction> fn(const char *src){
 NSString *s=[@"#include <metal_stdlib>\nusing namespace metal;\n" stringByAppendingString:@(src)];
 id<MTLLibrary>l=[d newLibraryWithSource:s options:nil error:&error];check(l!=nil);return [l newFunctionWithName:@"k"];
}
static PS pipeFor(const char *src){PS p=[d newComputePipelineStateWithFunction:fn(src) error:&error];check(p!=nil);return p;}
static double now(){return clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW)*1e-9;}
static const char *simple="kernel void k(device uint *o [[buffer(0)]],constant uint &v [[buffer(1)]],uint i [[thread_position_in_grid]]){o[i]=v+i;}";
int main(int argc,char **argv){@autoreleasepool{
 setbuf(stdout,NULL);d=MTLCreateSystemDefaultDevice();q=[d newCommandQueue];check(q!=nil);
 printf("%s max=%lu mem=%lu samplers=%lu tier=%lu\n",d.name.UTF8String,d.maxBufferLength,d.maxThreadgroupMemoryLength,d.maxArgumentBufferSamplerCount,d.argumentBuffersSupport);
 if(IS(blit)){
  size_t n=256ul<<20;Buffer a=buf(n),b=buf(n);for(uint i=0;i<n/4;i++)((uint*)a.contents)[i]=i*37;
  for(int r=0;r<4;r++){
   memset(b.contents,255,n);CB c=[q commandBuffer];auto e=[c blitCommandEncoder];
   for(int j=0;j<8;j++)[e copyFromBuffer:a sourceOffset:0 toBuffer:b destinationOffset:0 size:n];[e endEncoding];
   double start=now();finish(c);double t=now()-start;int cmp=memcmp(a.contents,b.contents,n);
   printf("run=%d ms=%.3f GB/s=%.3f cmp=%d\n",r,t*1000,8*n/t/1e9,cmp);check(!cmp);
  }return 0;
 }
 if(IS(fma)){
  PS p=pipeFor(R"(kernel void k(device float4 *o [[buffer(0)]],constant float4 &m [[buffer(1)]],uint i [[thread_position_in_grid]]){
    float4 x=float4(1,2,3,4)+float(i&255),y=x+4;
    for(uint j=0;j<2048;j++){x=fma(x,m,float4(.25));y=fma(y,m,float4(.125));}o[2*i]=x;o[2*i+1]=y;})");
  uint w=p.maxTotalThreadsPerThreadgroup,n=w*2048;Buffer b=buf(n*32);printf("w=%u n=%u\n",w,n);
  float m[]={.99991f,.99992f,.99993f,.99994f};float ref[256][8];
  for(int i=0;i<256;i++)for(int j=0;j<8;j++){float x=i+j+1;for(int k=0;k<2048;k++)x=fmaf(x,m[j%4],j<4?.25f:.125f);ref[i][j]=x;}
  for(int r=0;r<4;r++){
   memset(b.contents,255,b.length);CB c=[q commandBuffer];auto e=[c computeCommandEncoder];[e setComputePipelineState:p];[e setBuffer:b offset:0 atIndex:0];[e setBytes:m length:16 atIndex:1];[e dispatchThreadgroups:S(2048) threadsPerThreadgroup:S(w)];[e endEncoding];
   double start=now();finish(c);double t=now()-start;float *z=(float*)b.contents;uint bad=0;
   for(uint i=0;i<n;i++)for(uint j=0;j<8;j++)bad+=z[8*i+j]!=ref[i%256][j];
   printf("run=%d ms=%.3f TFLOPS=%.3f first=%.9g last=%.9g bad=%u\n",r,t*1000,n*32768./t/1e12,z[0],z[n*8-1],bad);check(!bad);
  }return 0;
 }
 CB c=[q commandBuffer];Buffer b=buf(65536);uint *z=(uint*)b.contents;
 if(IS(mps)){
  auto md=[MPSMatrixDescriptor matrixDescriptorWithRows:4 columns:4 rowBytes:16 dataType:MPSDataTypeFloat32];
  Buffer a=buf(64),h=buf(64);float *x=(float*)a.contents,*y=(float*)h.contents,*out=(float*)b.contents;
  for(int i=0;i<16;i++){x[i]=i+1;y[i]=i%7+1;}
  auto mm=[[MPSMatrixMultiplication alloc]initWithDevice:d resultRows:4 resultColumns:4 interiorColumns:4];
  [mm encodeToCommandBuffer:c leftMatrix:[[MPSMatrix alloc]initWithBuffer:a descriptor:md] rightMatrix:[[MPSMatrix alloc]initWithBuffer:h descriptor:md] resultMatrix:[[MPSMatrix alloc]initWithBuffer:b descriptor:md]];finish(c);
  for(int i=0;i<16;i++){float sum=0;for(int j=0;j<4;j++)sum+=x[i/4*4+j]*y[j*4+i%4];printf(" %g",out[i]);check(out[i]==sum);}puts("");return 0;
 }
 if(IS(write)||IS(load)){
  NSURL *url=[NSURL fileURLWithPath:@"compute_cache.bin"];auto ad=[MTLBinaryArchiveDescriptor new];if(IS(load))ad.url=url;
  auto archive=[d newBinaryArchiveWithDescriptor:ad error:&error];check(archive!=nil);
  auto pd=[MTLComputePipelineDescriptor new];pd.computeFunction=fn(simple);
  if(IS(write)){check([archive addComputePipelineFunctionsWithDescriptor:pd error:&error]);check([archive serializeToURL:url error:&error]);printf("bytes=%lu\n",[NSData dataWithContentsOfURL:url].length);return 0;}
  pd.binaryArchives=@[archive];PS p=[d newComputePipelineStateWithDescriptor:pd options:MTLPipelineOptionFailOnBinaryArchiveMiss reflection:nil error:&error];check(p!=nil);
  auto e=[c computeCommandEncoder];[e setComputePipelineState:p];[e setBuffer:b offset:0 atIndex:0];uint v=170;[e setBytes:&v length:4 atIndex:1];[e dispatchThreadgroups:S(1) threadsPerThreadgroup:S(32)];[e endEncoding];finish(c);printf("strict %u..%u\n",z[0],z[31]);for(int i=0;i<32;i++)check(z[i]==v+i);return 0;
 }
 if(IS(two)||IS(eight)){
  PS p=pipeFor(simple);Buffer out[8];CB cmd[2]={c,[q commandBuffer]};int n=IS(two)?2:8;
  for(uint i=0;i<n;i++){
   out[i]=buf(4096);CB dest=cmd[IS(two)?i:0];auto e=[dest computeCommandEncoderWithDispatchType:MTLDispatchTypeConcurrent];[e setComputePipelineState:p];[e setBuffer:out[i] offset:0 atIndex:0];uint v=i*2000;[e setBytes:&v length:4 atIndex:1];[e dispatchThreadgroups:S(4) threadsPerThreadgroup:S(256)];[e endEncoding];
  }
  [c commit];if(IS(two))[cmd[1] commit];finish(c,false);if(IS(two))finish(cmd[1],false);
  for(int i=0;i<n;i++){uint *v=(uint*)out[i].contents;printf(" %u..%u",v[0],v[1023]);for(int j=0;j<1024;j++)check(v[j]==i*2000+j);}puts("");return 0;
 }
 if(IS(icb)||IS(draw)){
  bool draw=IS(draw);auto desc=[MTLIndirectCommandBufferDescriptor new];desc.commandTypes=draw?MTLIndirectCommandTypeDraw:MTLIndirectCommandTypeConcurrentDispatch;desc.inheritPipelineState=YES;desc.inheritBuffers=YES;
  auto icb=[d newIndirectCommandBufferWithDescriptor:desc maxCommandCount:1 options:0];check(icb!=nil);
  auto gen=fn(draw?R"(
   #include <metal_command_buffer>
   struct Args{command_buffer cb [[id(0)]];};kernel void k(device Args &a [[buffer(0)]],constant uint &n [[buffer(1)]]){render_command cmd(a.cb,0);cmd.draw_primitives(primitive_type::triangle,0,n,1,0);})":R"(
   #include <metal_command_buffer>
   struct Args{command_buffer cb [[id(0)]];};kernel void k(device Args &a [[buffer(0)]],constant uint &n [[buffer(1)]]){compute_command cmd(a.cb,0);cmd.concurrent_dispatch_threads(uint3(n,1,1),uint3(32,1,1));})");
  auto ae=[gen newArgumentEncoderWithBufferIndex:0];Buffer arg=buf(ae.encodedLength);[ae setArgumentBuffer:arg offset:0];[ae setIndirectCommandBuffer:icb atIndex:0];
  PS maker=[d newComputePipelineStateWithFunction:gen error:&error];check(maker!=nil);Buffer count=buf(16);*(uint*)count.contents=draw?3:73;
  auto w=[c computeCommandEncoder];[w setComputePipelineState:maker];[w setBuffer:arg offset:0 atIndex:0];[w setBuffer:count offset:0 atIndex:1];[w useResource:icb usage:MTLResourceUsageWrite];[w dispatchThreadgroups:S(1) threadsPerThreadgroup:S(1)];[w endEncoding];
  if(!draw){auto pd=[MTLComputePipelineDescriptor new];pd.computeFunction=fn("kernel void k(device uint *o [[buffer(0)]],uint i [[thread_position_in_grid]]){o[i]=i+700;}");pd.supportIndirectCommandBuffers=YES;
   PS p=[d newComputePipelineStateWithDescriptor:pd options:0 reflection:nil error:&error];check(p!=nil);
   auto r=[c computeCommandEncoder];[r setComputePipelineState:p];[r setBuffer:b offset:0 atIndex:0];[r executeCommandsInBuffer:icb withRange:NSMakeRange(0,1)];[r endEncoding];finish(c);printf("icb %u %u guard=%x\n",z[0],z[72],z[73]);for(uint i=0;i<73;i++)check(z[i]==700+i);check(z[73]==UINT_MAX);
  }else{
   auto lib=[d newLibraryWithSource:@"#include <metal_stdlib>\nusing namespace metal;vertex float4 v(uint i [[vertex_id]]){return float4(i==1?3:-1,i==2?3:-1,0,1);}fragment float f(){return 37.f;}" options:nil error:&error];check(lib!=nil);
   auto pd=[MTLRenderPipelineDescriptor new];pd.vertexFunction=[lib newFunctionWithName:@"v"];pd.fragmentFunction=[lib newFunctionWithName:@"f"];pd.supportIndirectCommandBuffers=YES;pd.colorAttachments[0].pixelFormat=MTLPixelFormatR32Float;
   auto p=[d newRenderPipelineStateWithDescriptor:pd error:&error];check(p!=nil);auto td=[MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatR32Float width:4 height:4 mipmapped:NO];td.storageMode=MTLStorageModeShared;td.usage=MTLTextureUsageRenderTarget;auto t=[d newTextureWithDescriptor:td];
   auto pass=[MTLRenderPassDescriptor new];auto a=pass.colorAttachments[0];a.texture=t;a.loadAction=MTLLoadActionClear;a.clearColor=MTLClearColorMake(-1,0,0,0);a.storeAction=MTLStoreActionStore;
   auto r=[c renderCommandEncoderWithDescriptor:pass];[r setRenderPipelineState:p];[r executeCommandsInBuffer:icb withRange:NSMakeRange(0,1)];[r endEncoding];finish(c);[t getBytes:z bytesPerRow:16 fromRegion:MTLRegionMake2D(0,0,4,4) mipmapLevel:0];for(int i=0;i<16;i++){printf(" %g",((float*)z)[i]);check(((float*)z)[i]==37);}puts("");
  }return 0;
 }
 if(IS(alloc1)||IS(alloc4)){
  size_t n=IS(alloc1)?1ul<<30:4ul<<30;Buffer big=[d newBufferWithLength:n options:0];printf("request=%zu got=%lu\n",n,big.length);check(big.length==n);
  uint *v=(uint*)big.contents;v[0]=v[n/4-1]=UINT_MAX;auto bl=[c blitCommandEncoder];[bl fillBuffer:big range:NSMakeRange(0,4) value:17];[bl fillBuffer:big range:NSMakeRange(n-4,4) value:34];[bl endEncoding];finish(c);printf("%08x %08x\n",v[0],v[n/4-1]);check(v[0]==0x11111111&&v[n/4-1]==0x22222222);return 0;
 }
 if(IS(slots)){
  auto f=fn(R"(struct A{array<sampler,128> s [[id(0)]];array<texture2d<float>,128> t [[id(128)]];};kernel void k(device uint *o [[buffer(0)]],constant A &a [[buffer(1)]],uint i [[thread_position_in_grid]]){o[i]=uint(a.t[i].sample(a.s[i],float2(.5),level(0)).r);})");
  auto ae=[f newArgumentEncoderWithBufferIndex:1];Buffer arg=buf(ae.encodedLength);[ae setArgumentBuffer:arg offset:0];
  auto sd=[MTLSamplerDescriptor new];sd.supportArgumentBuffers=YES;sd.mipFilter=MTLSamplerMipFilterNearest;auto s0=[d newSamplerStateWithDescriptor:sd];sd.lodMinClamp=1;auto s1=[d newSamplerStateWithDescriptor:sd];check(s0&&s1);
  auto td=[MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatR32Float width:2 height:2 mipmapped:YES];td.storageMode=MTLStorageModeShared;
  auto enc=[c computeCommandEncoder];for(uint i=0;i<128;i++){
   auto t=[d newTextureWithDescriptor:td];float x=i+1,y=1001+i,arr[]={x,x,x,x};[t replaceRegion:MTLRegionMake2D(0,0,2,2) mipmapLevel:0 withBytes:arr bytesPerRow:8];[t replaceRegion:MTLRegionMake2D(0,0,1,1) mipmapLevel:1 withBytes:&y bytesPerRow:4];[ae setTexture:t atIndex:128+i];[ae setSamplerState:i%2?s1:s0 atIndex:i];[enc useResource:t usage:MTLResourceUsageRead];
  }
  PS p=[d newComputePipelineStateWithFunction:f error:&error];check(p!=nil);[enc setComputePipelineState:p];[enc setBuffer:b offset:0 atIndex:0];[enc setBuffer:arg offset:0 atIndex:1];[enc dispatchThreadgroups:S(1) threadsPerThreadgroup:S(128)];[enc endEncoding];finish(c);printf("slots 0,95,96,127: %u %u %u %u\n",z[0],z[95],z[96],z[127]);for(uint i=0;i<128;i++)check(z[i]==i+1+1000*(i%2));return 0;
 }
 if(IS(parallel)){
  PS p=pipeFor(simple);Buffer out[8];auto enc=[c computeCommandEncoderWithDispatchType:MTLDispatchTypeConcurrent];[enc setComputePipelineState:p];
  for(uint i=0;i<8;i++){out[i]=buf(4096);[enc setBuffer:out[i] offset:0 atIndex:0];uint v=i*2000;[enc setBytes:&v length:4 atIndex:1];[enc dispatchThreadgroups:S(4) threadsPerThreadgroup:S(256)];}[enc endEncoding];finish(c);
  for(int i=0;i<8;i++){uint *v=(uint*)out[i].contents;printf(" %u..%u",v[0],v[1023]);for(int j=0;j<1024;j++)check(v[j]==i*2000+j);}puts("");return 0;
 }
 auto e=[c computeCommandEncoder];[e setBuffer:b offset:0 atIndex:0];
 if(IS(limit)||IS(threadsOver)||IS(memOver)){
  PS p=pipeFor(R"(kernel void k(device uint *o [[buffer(0)]],threadgroup uint *a [[threadgroup(0)]],uint i [[thread_position_in_grid]]){a[7*1024+i]=i+1;threadgroup_barrier(mem_flags::mem_threadgroup);o[i]=a[8191-i];})");
  uint w=p.maxTotalThreadsPerThreadgroup,mem=d.maxThreadgroupMemoryLength;check(w==1024&&mem==32768);printf("max=%u requested=%u bytes=%u\n",w,w+IS(threadsOver),mem+16*IS(memOver));
  [e setComputePipelineState:p];[e setThreadgroupMemoryLength:mem+16*IS(memOver) atIndex:0];[e dispatchThreadgroups:S(1) threadsPerThreadgroup:S(w+IS(threadsOver))];[e endEncoding];if(!IS(limit)){puts("encoded only");return 0;}finish(c);printf("%u..%u\n",z[0],z[1023]);for(uint i=0;i<w;i++)check(z[i]==1024-i);return 0;
 }
 if(IS(texture)){
  PS p=pipeFor(R"(kernel void k(texture2d<uint,access::read_write> t [[texture(0)]],uint i [[thread_position_in_grid]]){t.atomic_fetch_add(uint2(i%4,0),uint4(1));})");
  auto td=[MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatR32Uint width:4 height:1 mipmapped:NO];td.storageMode=MTLStorageModeShared;td.usage=MTLTextureUsageShaderRead|MTLTextureUsageShaderWrite|MTLTextureUsageShaderAtomic;auto t=[d newTextureWithDescriptor:td];check(t!=nil);uint init[]={3,4,5,6};[t replaceRegion:MTLRegionMake2D(0,0,4,1) mipmapLevel:0 withBytes:init bytesPerRow:16];[e setComputePipelineState:p];[e setTexture:t atIndex:0];[e dispatchThreadgroups:S(400) threadsPerThreadgroup:S(256)];[e endEncoding];finish(c);[t getBytes:z bytesPerRow:16 fromRegion:MTLRegionMake2D(0,0,4,1) mipmapLevel:0];for(int i=0;i<4;i++){printf(" %u",z[i]);check(z[i]==25603+i);}puts("");return 0;
 }
 if(IS(atomic)){
  PS p=pipeFor(R"(kernel void k(device atomic_uint *o [[buffer(0)]],uint i [[thread_position_in_grid]],uint t [[thread_position_in_threadgroup]],uint g [[threadgroup_position_in_grid]]){
   threadgroup atomic_uint a;if(!t)atomic_store_explicit(&a,0,memory_order_relaxed);threadgroup_barrier(mem_flags::mem_threadgroup);
   atomic_fetch_add_explicit(o+(i%8),1,memory_order_relaxed);atomic_fetch_add_explicit(&a,1,memory_order_relaxed);threadgroup_barrier(mem_flags::mem_threadgroup);
   if(!t)atomic_store_explicit(o+8+g,atomic_load_explicit(&a,memory_order_relaxed),memory_order_relaxed);})");
  for(int j=0;j<8;j++)z[j]=17;[e setComputePipelineState:p];[e dispatchThreadgroups:S(400) threadsPerThreadgroup:S(256)];[e endEncoding];finish(c);
  for(int j=0;j<8;j++){printf(" %u",z[j]);check(z[j]==12817);}for(int j=8;j<408;j++)check(z[j]==256);printf(" groups=400x%u\n",z[8]);return 0;
 }
 if(IS(simd)||IS(matrix)){
  PS p=pipeFor(IS(simd)?R"(kernel void k(device uint *o [[buffer(0)]],uint i [[thread_position_in_grid]]){
   auto v=simd_ballot(i%3==0);o[i*4]=popcount(ulong(v));uint a=simd_shuffle_down(i,1),b=simd_shuffle_up(i,31);o[i*4+1]=i==31?b:a;o[i*4+2]=quad_shuffle_xor(i,1);o[i*4+3]=quad_sum(i);})":R"(
   #include <metal_simdgroup_matrix>
   kernel void k(device float *o [[buffer(0)]]){simdgroup_float8x8 a,b,c;simdgroup_load(a,o+64,8);simdgroup_load(b,o+128,8);simdgroup_multiply(c,a,b);simdgroup_store(c,o,8);})");
  float *f=(float*)z;for(int j=0;j<64;j++){f[64+j]=j+1;f[128+j]=j%9==0?2:1;}
  printf("width=%lu\n",p.threadExecutionWidth);check(p.threadExecutionWidth==32);[e setComputePipelineState:p];[e dispatchThreadgroups:S(1) threadsPerThreadgroup:S(32)];[e endEncoding];finish(c);
  if(IS(simd))for(uint i=0;i<32;i++){uint *v=z+4*i;printf(" %u:%u,%u,%u,%u",i,v[0],v[1],v[2],v[3]);check(v[0]==11&&v[1]==(i+1)%32&&v[2]==(i^1)&&v[3]==16*(i/4)+6);}
  else for(int i=0;i<64;i++){printf(" %g",f[i]);check(f[i]==36+64*(i/8)+i+1);}puts("");return 0;
 }
 return 3;
}}
