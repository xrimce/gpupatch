#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#import <objc/runtime.h>
#import <objc/message.h>
#include <stdio.h>
#include <string.h>

static void print_families(id<MTLDevice> d){
  const char *names[]={"Apple1","Apple2","Apple3","Apple4","Apple5","Apple6","Apple7","Apple8","Apple9","Apple10","Apple11","Metal3","Metal4"};
  long vals[]={1001,1002,1003,1004,1005,1006,1007,1008,1009,1010,1011,5001,5002};
  SEL hostSel=NSSelectorFromString(@"hostSupportsFamily:");
  for(int i=0;i<13;i++){
    BOOL g=[d supportsFamily:(MTLGPUFamily)vals[i]];
    BOOL h=NO;
    if([d respondsToSelector:hostSel]){
      typedef BOOL (*Fn)(id,SEL,NSInteger);
      h=((Fn)(void*)objc_msgSend)(d,hostSel,vals[i]);
    }
    printf("supportsFamily %-8s (%ld): %s host=%s\n", names[i], vals[i], g?"YES":"no", h?"YES":"no");
  }
  // Private helper checks membership of the first argument in the array;
  // it does not ask whether any array element is a supported GPU family.
  SEL arrSel=NSSelectorFromString(@"supportsFamily:withFamilyArray:count:");
  if([d respondsToSelector:arrSel]){
    typedef BOOL (*FnA)(id,SEL,NSInteger,const NSInteger*,NSUInteger);
    FnA fn=(FnA)(void*)objc_msgSend;
    NSInteger a1[]={1009,1005}; NSInteger a2[]={1009,1010}; NSInteger a3[]={1007};
    printf("withArray requested=Apple5 [Apple9,Apple5]=%d [Apple9,Apple10]=%d [Apple7]=%d\n",
      fn(d,arrSel,1005,a1,2), fn(d,arrSel,1005,a2,2), fn(d,arrSel,1005,a3,1));
  }
  SEL fnSel=NSSelectorFromString(@"familyName");
  if([d respondsToSelector:fnSel]){
    typedef id (*FnO)(id,SEL);
    id r=((FnO)(void*)objc_msgSend)(d,fnSel);
    printf("familyName='%s'\n", r?[[r description] UTF8String]:"(nil)");
  }
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
  printf("supportsFeatureSet YES for:");
  for(int fs=0; fs<=24; fs++) if([d supportsFeatureSet:(MTLFeatureSet)fs]) printf(" %d", fs);
  printf("\n");
#pragma clang diagnostic pop
}

static int compute_test(id<MTLDevice> d){
  NSError *err=nil;
  NSString *src=@"#include <metal_stdlib>\nusing namespace metal;\nkernel void add_one(device uint* buf [[buffer(0)]], uint idx [[thread_position_in_grid]]){ if(idx<16) buf[idx]+=1; }\n";
  id<MTLLibrary> lib=[d newLibraryWithSource:src options:nil error:&err];
  if(!lib){ printf("COMPUTE FAIL library: %s\n", err?[[err description] UTF8String]:"(nil)"); return 1; }
  id<MTLFunction> fn=[lib newFunctionWithName:@"add_one"];
  if(!fn){ printf("COMPUTE FAIL no function\n"); return 2; }
  id<MTLComputePipelineState> ps=[d newComputePipelineStateWithFunction:fn error:&err];
  if(!ps){ printf("COMPUTE FAIL pipeline: %s\n", err?[[err description] UTF8String]:"(nil)"); return 3; }
  uint32_t host[16]; for(int i=0;i<16;i++) host[i]=i*10;
  id<MTLBuffer> buf=[d newBufferWithBytes:host length:sizeof(host) options:MTLResourceStorageModeShared];
  id<MTLCommandQueue> q=[d newCommandQueue];
  if(!buf || !q){ printf("COMPUTE FAIL allocation/queue\n"); return 4; }
  id<MTLCommandBuffer> cb=[q commandBuffer];
  id<MTLComputeCommandEncoder> enc=[cb computeCommandEncoder];
  if(!cb || !enc){ printf("COMPUTE FAIL command buffer/encoder\n"); return 4; }
  [enc setComputePipelineState:ps]; [enc setBuffer:buf offset:0 atIndex:0];
  [enc dispatchThreads:MTLSizeMake(16,1,1) threadsPerThreadgroup:MTLSizeMake(16,1,1)];
  [enc endEncoding]; [cb commit]; [cb waitUntilCompleted];
  if(cb.status != MTLCommandBufferStatusCompleted || cb.error){ printf("COMPUTE FAIL cmdbuf: %s\n", cb.error?[[cb.error description] UTF8String]:"incomplete"); return 4; }
  uint32_t *out=(uint32_t*)buf.contents;
  int ok=1; for(int i=0;i<16;i++) if(out[i]!=(uint32_t)(i*10+1)) ok=0;
  printf("COMPUTE %s first=%u last=%u\n", ok?"PASS":"FAIL(values)", out[0], out[15]);
  return ok?0:5;
}

static void langver_test(id<MTLDevice> d){
  // SDK encoding is (major << 16) | minor; compiling is not execution proof.
  struct { const char *n; NSUInteger v; } vs[]={{"2.2",0x20002},{"2.3(Apple7-era)",0x20003},{"2.4",0x20004},{"3.0(Metal3)",0x30000},{"3.1",0x30001},{"3.2",0x30002},{"4.0(Metal4)",0x40000}};
  NSString *src=@"#include <metal_stdlib>\nusing namespace metal;\nkernel void k(device uint* b [[buffer(0)]], uint i [[thread_position_in_grid]]){ b[i]+=1; }\n";
  for(int i=0;i<7;i++){
    MTLCompileOptions *o=[[MTLCompileOptions alloc] init];
    o.languageVersion=(MTLLanguageVersion)vs[i].v;
    NSError *e=nil;
    id<MTLLibrary> lib=[d newLibraryWithSource:src options:o error:&e];
    printf("langver %s: %s%s\n", vs[i].n, lib?"OK":"FAIL", lib?"":(e?[[e localizedDescription] UTF8String]:""));
  }
  // bfloat (MSL 3.0 / Metal3+ feature) compile probe
  NSString *bsrc=@"#include <metal_stdlib>\nusing namespace metal;\nkernel void bk(device bfloat* b [[buffer(0)]], uint i [[thread_position_in_grid]]){ b[i]=bfloat(1.0); }\n";
  NSError *e=nil;
  id<MTLLibrary> blib=[d newLibraryWithSource:bsrc options:nil error:&e];
  printf("bfloat compile: %s%s\n", blib?"OK":"FAIL", blib?"":(e?[[e localizedDescription] UTF8String]:""));
}

int main(void){
 @autoreleasepool{
  id<MTLDevice> d=MTLCreateSystemDefaultDevice();
  if(!d){ printf("no Metal device\n"); return 99; }
  printf("device=%s class=%s\n", d.name.UTF8String, object_getClassName(d));
  print_families(d);
  langver_test(d);
  int rc=compute_test(d);
  printf("exit=%d\n", rc);
  return rc;
 }
}
