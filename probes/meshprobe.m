#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#include <stdio.h>
int main(void){
 @autoreleasepool{
  const char *names[]={"MTLMeshPipelineDescriptor","MTL4MeshRenderPipelineDescriptor","MTLTileRenderPipelineDescriptor","MTL4RenderPipelineDescriptor","MTL4RenderCommandEncoder","MTLRenderCommandEncoder"};
  for(int i=0;i<6;i++){
    Class c=NSClassFromString([NSString stringWithUTF8String:names[i]]);
    printf("%s: %s\n", names[i], c?"exists":"MISSING");
    if(c){
      // list mesh-ish instance methods of pipeline descriptor classes
      unsigned int n=0;
      // use runtime via class_copyMethodList would need import; skip
      (void)n;
    }
  }
  id<MTLDevice> d=MTLCreateSystemDefaultDevice();
  printf("device newRenderPipelineStateWithDescriptor: %d\n", [d respondsToSelector:@selector(newRenderPipelineStateWithDescriptor:error:)]);
  printf("device class mesh methods check via NSSelector:\n");
  const char *sels[]={"newMeshPipelineStateWithDescriptor:error:","drawMeshThreads:threadsPerObjectThreadgroup:"};
  for(int i=0;i<2;i++) printf(" %s deviceResponds=%d\n", sels[i], [d respondsToSelector:NSSelectorFromString([NSString stringWithUTF8String:sels[i]])]);
 }
 return 0;
}
