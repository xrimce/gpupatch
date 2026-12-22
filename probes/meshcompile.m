#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#include <stdio.h>
static void trySrc(id<MTLDevice> d, const char *label, NSString *src){
  for(int vi=0; vi<2; vi++){
    MTLCompileOptions *o=[[MTLCompileOptions alloc] init];
    o.languageVersion = vi==0 ? MTLLanguageVersion3_0 : MTLLanguageVersion4_0;
    NSError *e=nil; id<MTLLibrary> lib=[d newLibraryWithSource:src options:o error:&e];
    char lab[128]; snprintf(lab,sizeof(lab),"%s lv=%s", label, vi==0?"3.0":"4.0");
    if(lib){ printf("%s: OK functions=%s\n", lab, [[[lib functionNames] description] UTF8String]); }
    else{
      NSString *desc=[[e localizedDescription] stringByReplacingOccurrencesOfString:@"\n" withString:@" | "];
      if(desc.length>300) desc=[desc substringToIndex:300];
      printf("%s: FAIL %s\n", lab, [desc UTF8String]);
    }
  }
}
int main(void){
 @autoreleasepool{
  id<MTLDevice> d=MTLCreateSystemDefaultDevice();
  NSString *v1=@"#include <metal_stdlib>\nusing namespace metal;\nstruct VOut{ float4 position [[position]]; };\nstruct PrimOut{ float4 color [[attribute(0)]]; };\nkernel void mesh_main(mesh<VOut,PrimOut,3,1,topology::triangle> m [[mesh_out]], uint lid [[threadgroup_position_in_threadgroup]]){ float2 p[3]={float2(-0.8,-0.8),float2(0.8,-0.8),float2(0.0,0.8)}; if(lid<3){ VOut v; v.position=float4(p[lid],0,1); m.set_vertex(lid,v); } if(lid==0){ PrimOut po; po.color=float4(1,0,0,1); m.set_primitive(0,po); m.set_primitive_count(1); m.set_indices(0, uchar3(0,1,2)); } }\nkernel void object_main(threadgroup uint32_t &prim [[primitive_count]], uint lid [[threadgroup_position_in_threadgroup]]){ if(lid==0) prim=1; }\n";
  trySrc(d,"triangle+primout+tgref",v1);
  NSString *v2=@"#include <metal_stdlib>\nusing namespace metal;\nstruct VOut{ float4 position [[position]]; };\nkernel void mesh_main(mesh<VOut,void,1,1,topology::point> m [[mesh_out]], uint lid [[threadgroup_position_in_threadgroup]]){ if(lid==0){ VOut v; v.position=float4(0,0,0,1); m.set_vertex(0,v); m.set_primitive_count(1); } }\nkernel void object_main(threadgroup uint32_t &prim [[primitive_count]], uint lid [[threadgroup_position_in_threadgroup]]){ if(lid==0) prim=1; }\n";
  trySrc(d,"point+void+tgref",v2);
  NSString *v3=@"#include <metal_stdlib>\nusing namespace metal;\nstruct VOut{ float4 position [[position]]; };\nstruct PrimOut{ float4 color [[attribute(0)]]; };\nkernel void mesh_main(mesh<VOut,PrimOut,3,1,topology::triangle> m [[mesh_out]], uint lid [[threadgroup_position_in_threadgroup]]){ float2 p[3]={float2(-0.8,-0.8),float2(0.8,-0.8),float2(0.0,0.8)}; if(lid<3){ VOut v; v.position=float4(p[lid],0,1); m.set_vertex(lid,v); } if(lid==0){ PrimOut po; po.color=float4(1,0,0,1); m.set_primitive(0,po); m.set_primitive_count(1); m.set_indices(0, uchar3(0,1,2)); } }\n";
  trySrc(d,"mesh-only triangle",v3);
 }
 return 0;
}
