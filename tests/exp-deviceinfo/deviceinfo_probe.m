#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#import <objc/runtime.h>
#import <objc/message.h>
#include <dlfcn.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static void methodInfo(Class cls, SEL sel) {
    Method m = class_getInstanceMethod(cls, sel);
    if (!m) { printf("METHOD %s %s ABSENT\n", class_getName(cls), sel_getName(sel)); return; }
    Class owner = cls;
    for (Class c = cls; c; c = class_getSuperclass(c)) {
        unsigned n = 0; Method *ms = class_copyMethodList(c, &n); BOOL found = NO;
        for (unsigned i = 0; i < n; i++) if (method_getName(ms[i]) == sel) found = YES;
        free(ms); if (found) { owner = c; break; }
    }
    IMP imp = method_getImplementation(m); Dl_info di = {0}; dladdr((void *)imp, &di);
    printf("METHOD %s %s owner=%s type=%s imp=%p image=%s imageOffset=0x%llx\n",
        class_getName(cls), sel_getName(sel), class_getName(owner), method_getTypeEncoding(m),
        (void *)imp, di.dli_fname ?: "?", (unsigned long long)((uintptr_t)imp-(uintptr_t)di.dli_fbase));
}

static void caps(id<MTLDevice> d, const char *phase) {
    printf("CAPS %s\n", phase);
    for (NSInteger f = 1001; f <= 1011; f++) printf("FAMILY %ld %d\n", (long)f, [d supportsFamily:(MTLGPUFamily)f]);
    printf("FAMILY 5001 %d\n", [d supportsFamily:(MTLGPUFamily)5001]);
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
    printf("FEATURESETS"); for (NSUInteger i=0; i<=24; i++) if ([d supportsFeatureSet:(MTLFeatureSet)i]) printf(" %lu", (unsigned long)i); puts("");
#pragma clang diagnostic pop
    const char *names[] = {"supportsRaytracing", "supportsRaytracingFromRender", "supportsQueryTextureLOD", "supportsShaderBarycentricCoordinates", "supportsDynamicLibraries", "supportsRenderDynamicLibraries", "supportsFunctionPointers", "argumentBuffersSupport", "readWriteTextureSupport", "supportsBCTextureCompression"};
    for (unsigned i=0; i<sizeof(names)/sizeof(names[0]); i++) {
        SEL s=sel_registerName(names[i]); Method m=class_getInstanceMethod(object_getClass(d),s);
        if (!m) { printf("GETTER %s ABSENT\n", names[i]); continue; }
        char rt[128]; method_getReturnType(m, rt, sizeof(rt));
        @try {
            unsigned long long v=0;
            if (!strcmp(rt,"B") || !strcmp(rt,"c")) v=((BOOL(*)(id,SEL))objc_msgSend)(d,s);
            else if (!strcmp(rt,"Q")) v=((NSUInteger(*)(id,SEL))objc_msgSend)(d,s);
            else if (!strcmp(rt,"q")) v=((NSInteger(*)(id,SEL))objc_msgSend)(d,s);
            else { printf("GETTER %s UNSUPPORTEDTYPE %s\n",names[i],rt); continue; }
            printf("GETTER %s %llu\n", names[i],v);
        } @catch (NSException *e) { printf("GETTER %s EXCEPTION %s\n",names[i],e.name.UTF8String); }
        methodInfo(object_getClass(d),s);
    }
}

int main(void) { @autoreleasepool {
    setvbuf(stdout,NULL,_IONBF,0);
    id<MTLDevice> d=MTLCreateSystemDefaultDevice(); if(!d) return 99;
    Class cls=object_getClass(d); size_t total=class_getInstanceSize(cls);
    printf("DEVICE %s class=%s instanceSize=%zu pointerSize=%zu endian=little\n",d.name.UTF8String,class_getName(cls),total,sizeof(void*));
    ptrdiff_t infoOff=-1; size_t infoLen=0;
    for (Class c=cls;c;c=class_getSuperclass(c)) {
        unsigned n=0; Ivar *iv=class_copyIvarList(c,&n);
        for(unsigned i=0;i<n;i++) {
            const char *name=ivar_getName(iv[i]); ptrdiff_t off=ivar_getOffset(iv[i]); const char *type=ivar_getTypeEncoding(iv[i]);
            printf("IVAR %s %s offset=%td type=%s\n",class_getName(c),name,off,type ?: "?");
            if(!strcmp(name,"_deviceInfo")) infoOff=off;
        }
        free(iv);
        Method *ms=class_copyMethodList(c,&n);
        for(unsigned i=0;i<n;i++) { const char *s=sel_getName(method_getName(ms[i])); if(strstr(s,"Family")||strstr(s,"family")||strstr(s,"HostGPU")) methodInfo(c,method_getName(ms[i])); }
        free(ms);
    }
    if(infoOff>=0 && (size_t)infoOff<total) {
        size_t end=total;
        for(Class c=cls;c;c=class_getSuperclass(c)) { unsigned n=0; Ivar *iv=class_copyIvarList(c,&n); for(unsigned i=0;i<n;i++) {ptrdiff_t o=ivar_getOffset(iv[i]);if(o>infoOff && (size_t)o<end)end=(size_t)o;}free(iv); }
        infoLen=end-(size_t)infoOff;
        printf("DEVICEINFO objectOffset=%td boundedLength=%zu base=inline-object-storage\n",infoOff,infoLen);
        const unsigned char *p=(const unsigned char *)(__bridge void *)d+infoOff;
        for(size_t o=0;o+4<=infoLen;o+=4) { uint32_t v;memcpy(&v,p+o,4);printf("WORD relative=0x%zx object=0x%zx uint32=%u hex=0x%08x\n",o,(size_t)infoOff+o,v,v); }
    }
    caps(d,"initial");
    const char *methods[]={"hostSupportsFamily:","supportsFamily:","setupSupportedHostGPUFamilies","setupSupportedHostGPUFamiliesLegacy","setupSupportedHostGPUFamiliesWithStruct","initGPUFamilySupport","newAccelerationStructureWithSize:","newIntersectionFunctionTableWithDescriptor:"};
    for(unsigned i=0;i<sizeof(methods)/sizeof(methods[0]);i++)methodInfo(cls,sel_registerName(methods[i]));
    id<MTLTexture> tex=[d newTextureWithDescriptor:[MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatBGRA8Unorm width:1 height:1 mipmapped:NO]];
    id<MTLCommandQueue> q=[d newCommandQueue]; id<MTLCommandBuffer> cb=[q commandBuffer];
    MTLRenderPassDescriptor *rp=[MTLRenderPassDescriptor renderPassDescriptor];rp.colorAttachments[0].texture=tex;
    id<MTLRenderCommandEncoder> enc=[cb renderCommandEncoderWithDescriptor:rp];
    if(enc) {methodInfo(object_getClass(enc),sel_registerName("drawMeshThreadgroups:threadsPerObjectThreadgroup:threadsPerMeshThreadgroup:"));[enc endEncoding];}
    const char *classes[]={"AppleParavirtDevice","AppleParavirtRenderCommandEncoder","PGSerializerRenderCommandEncoder","AppleParavirtComputeCommandEncoder","PGSerializerComputeCommandEncoder"};
    for(unsigned i=0;i<sizeof(classes)/sizeof(classes[0]);i++) {
        Class c=objc_getClass(classes[i]);if(!c)continue;
        unsigned n=0;Method *ms=class_copyMethodList(c,&n);
        for(unsigned j=0;j<n;j++) {
            const char *s=sel_getName(method_getName(ms[j]));
            if(strstr(s,"Mesh") || strstr(s,"Acceleration") || strstr(s,"Intersection") || strstr(s,"Apple") || strstr(s,"GPUFamily"))methodInfo(c,method_getName(ms[j]));
        }
        free(ms);
    }
    // No GPU submission and no mutation in this discovery probe.
    return 0;
} }
