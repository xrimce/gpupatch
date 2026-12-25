#import <Metal/Metal.h>
#import <MetalPerformanceShaders/MetalPerformanceShaders.h>
#include <ctime>
#include <cmath>
#include <set>
#define IS(x) (!strcmp(argv[1],#x))
#define S(x) MTLSizeMake(x,1,1)
using B=id<MTLBuffer>;
using C=id<MTLCommandBuffer>;
using E=id<MTLComputeCommandEncoder>;
static id<MTLDevice>d;
static id<MTLCommandQueue>q;
static NSError *err;
static void ck(bool ok){if(!ok){NSLog(@"failed %@",err);exit(1);}}
static B buf(size_t bytes){B b=[d newBufferWithLength:bytes options:0];ck(b!=nil);memset(b.contents,255,bytes);return b;}
static double now(){return clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW)*1e-9;}
static double finish(C c){double start=now();[c commit];[c waitUntilCompleted];double t=now()-start;
 printf("status=%lu wall_ms=%.6f gpu=%.9f..%.9f gpu_ms=%.6f\n",c.status,t*1000,c.GPUStartTime,c.GPUEndTime,(c.GPUEndTime-c.GPUStartTime)*1000);
 if(c.status!=MTLCommandBufferStatusCompleted){NSLog(@"%@",c.error);exit(88);}return t;}
static id<MTLFunction> shader(NSString *body){
 NSString *src=[@"#include <metal_stdlib>\n#include <metal_simdgroup_matrix>\nusing namespace metal;\n" stringByAppendingString:body];
 auto l=[d newLibraryWithSource:src options:nil error:&err];ck(l!=nil);auto f=[l newFunctionWithName:@"k"];ck(f!=nil);return f;
}
static E encoder(C c,id<MTLFunction> f,B b){auto p=[d newComputePipelineStateWithFunction:f error:&err];ck(p!=nil);auto e=[c computeCommandEncoder];[e setComputePipelineState:p];[e setBuffer:b offset:0 atIndex:0];return e;}
static void dispatch(E e,C c,uint groups=1,uint w=32){[e dispatchThreadgroups:S(groups) threadsPerThreadgroup:S(w)];[e endEncoding];finish(c);}
int main(int argc,char **argv){@autoreleasepool{
 setbuf(stdout,NULL);d=MTLCreateSystemDefaultDevice();q=[d newCommandQueue];ck(q!=nil);
 printf("%s case=%s\n",d.name.UTF8String,argv[1]);
 if(IS(mps)||IS(ta)||IS(tb)||IS(batch)||IS(full)||IS(window)||IS(prefix)){
  bool ta=IS(ta),tb=IS(tb),multi=IS(batch)||IS(full)||IS(window)||IS(prefix);int n=multi?64:512,count=multi?4:1,start=(IS(batch)||IS(window))?1:0,active=IS(full)?4:multi?2:1;
  auto md=[MPSMatrixDescriptor matrixDescriptorWithRows:n columns:n matrices:count rowBytes:4*n matrixBytes:4*n*n dataType:MPSDataTypeFloat32];
  int bytes=4*n*n*count;B a=buf(bytes),b=buf(bytes),o=buf(bytes);auto x=(float*)a.contents,y=(float*)b.contents,z=(float*)o.contents;
  for(int i=0;i<n*n*count;i++){x[i]=(i*13+i/n*5)%17-8;y[i]=(i*7+i/n*3)%19-9;}
  auto A=[[MPSMatrix alloc]initWithBuffer:a descriptor:md],Bmat=[[MPSMatrix alloc]initWithBuffer:b descriptor:md],O=[[MPSMatrix alloc]initWithBuffer:o descriptor:md];
  auto mm=[[MPSMatrixMultiplication alloc]initWithDevice:d transposeLeft:ta transposeRight:tb resultRows:n resultColumns:n interiorColumns:n alpha:1 beta:0];mm.batchStart=start;mm.batchSize=active;
  if(IS(window)){
   auto sub=[MPSMatrixDescriptor matrixDescriptorWithRows:n columns:n matrices:2 rowBytes:n*4 matrixBytes:n*n*4 dataType:MPSDataTypeFloat32];
   A=[[MPSMatrix alloc]initWithBuffer:a offset:n*n*4 descriptor:sub];Bmat=[[MPSMatrix alloc]initWithBuffer:b offset:n*n*4 descriptor:sub];O=[[MPSMatrix alloc]initWithBuffer:o offset:n*n*4 descriptor:sub];mm.batchStart=0;
  }
  printf("start=%lu size=%lu matrices=%lu\n",mm.batchStart,mm.batchSize,A.matrices);
  for(int run=0;run<3;run++){
   memset(z,255,bytes);C c=[q commandBuffer];[mm encodeToCommandBuffer:c leftMatrix:A rightMatrix:Bmat resultMatrix:O];double t=finish(c);
   int bad=0,checked=0,guards=0;
   if(multi)for(int m=0;m<4;m++){
    int same=0,untouched=0;for(int i=0;i<n;i++)for(int j=0;j<n;j++){
     int off=m*n*n,idx=off+i*n+j;float ref=0;for(int k=0;k<n;k++)ref+=x[off+i*n+k]*y[off+k*n+j];same+=z[idx]==ref;untouched+=((uint*)z)[idx]==UINT_MAX;
    }printf("matrix=%d first=%g exact=%d sentinel=%d\n",m,z[m*n*n],same,untouched);
   }
   for(int m=0;m<count;m++)for(int i=0;i<n;i++)for(int j=0;j<n;j++){
    int off=m*n*n,idx=off+i*n+j;if(m<start||m>=start+active){guards++;bad+=((uint*)z)[idx]!=UINT_MAX;continue;}
    if(n>64&&i!=0&&i!=95&&i!=256&&i!=511)continue;
    float ref=0;for(int k=0;k<n;k++)ref+=x[off+(ta?k*n+i:i*n+k)]*y[off+(tb?j*n+k:k*n+j)];bad+=z[idx]!=ref;checked++;
   }
   printf("TFLOPS=%.5f first=%g last=%g checked=%d guards=%d bad=%d\n",2.*active*n*n*n/t/1e12,z[start*n*n],z[(start+active)*n*n-1],checked,guards,bad);ck(bad==0);
  }return 0;
 }
 if(IS(desc)){auto md=[MPSMatrixDescriptor matrixDescriptorWithRows:32768 columns:32768 rowBytes:131072 dataType:MPSDataTypeFloat32];printf("descriptor=%lux%lu bytes=%lu\n",md.rows,md.columns,md.matrixBytes);return 0;}
 C c=[q commandBuffer];B o=buf(65536);uint *u=(uint*)o.contents;float *z=(float*)o.contents;
 if(IS(resident)){
  auto rd=[MTLResidencySetDescriptor new];rd.initialCapacity=4;rd.label=@"matrix";auto rs=[d newResidencySetWithDescriptor:rd error:&err];NSLog(@"set=%d error=%@",!!rs,err);if(!rs)return 1;
  [rs addAllocation:o];[rs commit];[c useResidencySet:rs];auto bl=[c blitCommandEncoder];[bl fillBuffer:o range:NSMakeRange(0,65536) value:17];[bl endEncoding];finish(c);printf("count=%lu first=%x\n",rs.allocationCount,u[0]);for(int i=0;i<16384;i++)ck(u[i]==0x11111111);return 0;
 }
 if(IS(nested2)||IS(nested3)){
  auto f=shader(IS(nested2)?@"struct Leaf{device uint *data [[id(0)]];};struct Root{device Leaf *child [[id(0)]];};kernel void k(device uint *o [[buffer(0)]],constant Root &r [[buffer(1)]],uint i [[thread_position_in_grid]]){o[i]=r.child->data[i]+7;}":@"struct Leaf{device uint *data [[id(0)]];};struct Mid{device Leaf *child [[id(0)]];};struct Root{device Mid *mid [[id(0)]];};kernel void k(device uint *o [[buffer(0)]],constant Root &r [[buffer(1)]],uint i [[thread_position_in_grid]]){o[i]=r.mid->child->data[i]+7;}");
  E e=encoder(c,f,o);auto ae=[f newArgumentEncoderWithBufferIndex:1];B root=buf(ae.encodedLength);[e setBuffer:root offset:0 atIndex:1];
  for(int j=0;j<(IS(nested2)?1:2);j++){auto next=[ae newArgumentEncoderForBufferAtIndex:0];ck(next!=nil);B child=buf(next.encodedLength);[ae setArgumentBuffer:root offset:0];[ae setBuffer:child offset:0 atIndex:0];[e useResource:child usage:MTLResourceUsageRead];ae=next;root=child;}
  B data=buf(1024);for(int i=0;i<256;i++)((uint*)data.contents)[i]=3*i+10;[ae setArgumentBuffer:root offset:0];[ae setBuffer:data offset:0 atIndex:0];[e useResource:data usage:MTLResourceUsageRead];dispatch(e,c,8);printf("first=%u last=%u\n",u[0],u[255]);for(int i=0;i<256;i++)ck(u[i]==17+3*i);return 0;
 }
 if(IS(slots)){
  auto f=shader(@"struct Args{array<device uint*,256> b [[id(0)]];array<texture2d<uint,access::read>,256> t [[id(256)]];};kernel void k(device uint2 *o [[buffer(0)]],constant Args &a [[buffer(1)]],uint i [[thread_position_in_grid]]){o[i]=uint2(a.b[i][0],a.t[i].read(uint2(2,1)).x);}");
  E e=encoder(c,f,o);auto ae=[f newArgumentEncoderWithBufferIndex:1];B root=buf(ae.encodedLength);[ae setArgumentBuffer:root offset:0];[e setBuffer:root offset:0 atIndex:1];
  auto td=[MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatR32Uint width:4 height:4 mipmapped:NO];td.storageMode=MTLStorageModeShared;
  for(uint i=0;i<256;i++){B b=buf(16);*(uint*)b.contents=17*i+3;auto t=[d newTextureWithDescriptor:td];ck(t!=nil);uint pixels[16];for(int j=0;j<16;j++)pixels[j]=1000+16*i+j;[t replaceRegion:MTLRegionMake2D(0,0,4,4) mipmapLevel:0 withBytes:pixels bytesPerRow:16];[ae setBuffer:b offset:0 atIndex:i];[ae setTexture:t atIndex:256+i];[e useResource:b usage:MTLResourceUsageRead];[e useResource:t usage:MTLResourceUsageRead];}
  dispatch(e,c,8);for(int i:{0,95,96,127,255})printf("%d:%u,%u ",i,u[2*i],u[2*i+1]);puts("");for(int i=0;i<256;i++)ck(u[2*i]==17*i+3&&u[2*i+1]==1006+16*i);return 0;
 }
 if(IS(s96)||IS(s128)){
  uint n=IS(s96)?96:128;printf("max=%lu requested=%u\n",d.maxArgumentBufferSamplerCount,n);
  auto f=shader([NSString stringWithFormat:@"struct Args{array<sampler,%u> s [[id(0)]];};kernel void k(device float *o [[buffer(0)]],constant Args &a [[buffer(1)]],texture2d<float> t [[texture(0)]],uint i [[thread_position_in_grid]]){o[i]=t.sample(a.s[i],float2(.5),level(0)).r;}",n]);
  auto ae=[f newArgumentEncoderWithBufferIndex:1];B root=buf(ae.encodedLength);[ae setArgumentBuffer:root offset:0];std::set<uint64_t> ids;
  auto sd=[MTLSamplerDescriptor new];sd.supportArgumentBuffers=YES;sd.mipFilter=MTLSamplerMipFilterLinear;
  for(uint i=0;i<n;i++){sd.lodMinClamp=i/32.f;auto s=[d newSamplerStateWithDescriptor:sd];if(!s){printf("nil at %u distinct=%zu\n",i,ids.size());return 1;}ids.insert(s.gpuResourceID._impl);[ae setSamplerState:s atIndex:i];}
  printf("distinct=%zu\n",ids.size());auto td=[MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatR32Float width:16 height:16 mipmapped:YES];td.storageMode=MTLStorageModeShared;auto t=[d newTextureWithDescriptor:td];
  for(int i=0;i<5;i++){int w=16>>i;float pixels[256];for(auto &p:pixels)p=32*i;[t replaceRegion:MTLRegionMake2D(0,0,w,w) mipmapLevel:i withBytes:pixels bytesPerRow:w*4];}
  E e=encoder(c,f,o);[e setTexture:t atIndex:0];[e setBuffer:root offset:0 atIndex:1];dispatch(e,c,n/32);int bad=0;for(int i=0;i<n;i++){if(z[i]!=i)bad++;if(i%32==0||i%32==31)printf("%d:%g ",i,z[i]);}printf("bad=%d\n",bad);ck(!bad);return 0;
 }
 if(IS(tile)||IS(packed)||IS(transpose)||IS(coop)||IS(direct)||IS(tiny)){
  NSString *body=@R"(kernel void k(device float *o [[buffer(0)]],device float *a [[buffer(1)]],device float *b [[buffer(2)]],uint g [[threadgroup_position_in_grid]]){
    uint r=(g/8)*8,c=(g%8)*8;simdgroup_float8x8 x,y,s=make_filled_simdgroup_matrix<float,8,8>(0.f);
    for(uint k=0;k<64;k+=8){simdgroup_load(x,a+r*72+k,72);simdgroup_load(y,b+c*72+k,72,ulong2(0),true);simdgroup_multiply_accumulate(s,x,y,s);}
    simdgroup_store(s,o+c*72+r,72,ulong2(0),true);})";
  if(IS(packed))body=[body stringByReplacingOccurrencesOfString:@"simdgroup_load(x" withString:@"simdgroup_load_packed(x"];
  if(IS(transpose))body=[body stringByReplacingOccurrencesOfString:@"simdgroup_store(s" withString:@"simdgroup_transpose(s,s);simdgroup_store(s"];
  if(IS(coop)||IS(tiny))body=@R"(#include <metal_tensor>
   #include <MetalPerformancePrimitives/MetalPerformancePrimitives.h>
   using namespace mpp::tensor_ops;
   kernel void k(device float *o [[buffer(0)]],device float *a [[buffer(1)]],device float *b [[buffer(2)]]){
    auto A=tensor(a,extents<int,64,64>(),array<int,2>{1,72});auto B=tensor(b,extents<int,64,64>(),array<int,2>{1,72});auto O=tensor(o,extents<int,64,64>(),array<int,2>{1,72});
    constexpr matmul2d_descriptor desc(64,64,64,false,true,false);matmul2d<desc,execution_simdgroup> op;
    auto result=op.get_destination_cooperative_tensor<decltype(A),decltype(B),float>();op.run(A,B,result);result.store(O);})";
  if(IS(direct))body=@R"(#include <metal_tensor>
   #include <MetalPerformancePrimitives/MetalPerformancePrimitives.h>
   using namespace mpp::tensor_ops;
   kernel void k(device float *o [[buffer(0)]],device float *a [[buffer(1)]],device float *b [[buffer(2)]]){
    auto A=tensor(a,extents<int,64,64>(),array<int,2>{1,72});auto B=tensor(b,extents<int,64,64>(),array<int,2>{1,72});auto O=tensor(o,extents<int,64,64>(),array<int,2>{1,72});
    constexpr matmul2d_descriptor desc(64,64,64,false,true,false);matmul2d<desc,execution_simdgroup> op;op.run(A,B,O);})";
  if(IS(tiny))body=[body stringByReplacingOccurrencesOfString:@"64" withString:@"8"];
  B a=buf(64*72*4),b=buf(64*72*4);float *x=(float*)a.contents,*y=(float*)b.contents;
  for(int i=0;i<64;i++)for(int j=0;j<64;j++){x[i*72+j]=(i*3+j*7+i*j)%13-6;y[i*72+j]=(i*5+j*2+i*j)%11-5;}
  E e=encoder(c,shader(body),o);[e setBuffer:a offset:0 atIndex:1];[e setBuffer:b offset:0 atIndex:2];dispatch(e,c,(IS(coop)||IS(direct)||IS(tiny))?1:64);
  if(IS(tiny)){int bad=0;for(int i=0;i<8;i++)for(int j=0;j<8;j++){float ref=0;for(int k=0;k<8;k++)ref+=x[72*i+k]*y[72*j+k];bad+=z[72*i+j]!=ref;}printf("first=%g last=%g bad=%d\n",z[0],z[511],bad);ck(!bad);return 0;}
  int bad=0;long sum=0;for(int i=0;i<64;i++)for(int j=0;j<64;j++){float ref=0;for(int k=0;k<64;k++)ref+=x[72*i+k]*y[72*j+k];sum+=ref;bad+=z[(IS(coop)||IS(direct)||IS(transpose))?i*72+j:j*72+i]!=ref;}
  for(int i=0;i<64;i++)for(int j=64;j<72;j++)ck(u[i*72+j]==UINT_MAX);printf("first=%g last=%g sum=%ld bad=%d guards=512\n",z[0],z[63*72+63],sum,bad);ck(!bad);return 0;
 }
 NSString *type=IS(fp16)?@"half":IS(bf16)?@"bfloat":IS(i8)?@"char":@"short";
 auto f=shader([NSString stringWithFormat:@R"(using T=%@;kernel void k(device float *o [[buffer(0)]],device float *a [[buffer(1)]],uint i [[thread_index_in_threadgroup]]){
  threadgroup T m[192];for(uint j=i;j<192;j+=32)m[j]=T(a[j]);threadgroup_barrier(mem_flags::mem_threadgroup);
  simdgroup_matrix<T,8,8> x,y,s;simdgroup_load(x,m,8);simdgroup_load(y,m+64,8);simdgroup_load(s,m+128,8);simdgroup_multiply_accumulate(s,x,y,s);simdgroup_store(s,m,8);threadgroup_barrier(mem_flags::mem_threadgroup);for(uint j=i;j<64;j+=32)o[j]=float(m[j]);})",type]);
 B a=buf(768);float *x=(float*)a.contents;for(int i=0;i<192;i++)x[i]=(i*7+i/8)%9-4;
 E e=encoder(c,f,o);[e setBuffer:a offset:0 atIndex:1];dispatch(e,c);int bad=0;for(int i=0;i<64;i++){float ref=x[128+i];for(int k=0;k<8;k++)ref+=x[i/8*8+k]*x[64+k*8+i%8];bad+=z[i]!=ref;}printf("first=%g last=%g bad=%d\n",z[0],z[63],bad);ck(!bad);return 0;
}}
