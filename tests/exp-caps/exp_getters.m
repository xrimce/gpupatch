// Experimental query override ONLY; never count a getter change as execution.
#import <Foundation/Foundation.h>
#import <objc/runtime.h>
#import <objc/message.h>
#include <dlfcn.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static IMP originalFamily;
static BOOL yes(id self, SEL cmd) { (void)self; (void)cmd; return YES; }
static BOOL family(id self, SEL cmd, NSInteger value) {
    if ((value>=1001 && value<2000) || (value>=5001 && value<6000)) {
        SEL host=sel_registerName("hostSupportsFamily:");
        if (![self respondsToSelector:host]) return NO;
        if ((value>=1001 && value<=1009) || value==5001)
            return ((BOOL (*)(id,SEL,NSInteger))(void *)objc_msgSend)(self,host,value);
        return NO;
    }
    return originalFamily ? ((BOOL (*)(id,SEL,NSInteger))originalFamily)(self,cmd,value) : NO;
}
static void replace(Class cls, const char *name, IMP implementation) {
    SEL sel=sel_registerName(name);
    Method m=class_getInstanceMethod(cls,sel);
    if (!m) { fprintf(stderr,"EXPERIMENT missing selector=%s; not inventing IMP\n",name); return; }
    const char *encoding=method_getTypeEncoding(m);
    if (!class_addMethod(cls,sel,implementation,encoding)) {
        // class_addMethod failed only if this class owns it; never change a superclass.
        Method own=class_getInstanceMethod(cls,sel);
        method_setImplementation(own,implementation);
    }
    fprintf(stderr,"EXPERIMENT replaced %s ABI=%s\n",name,encoding);
}
__attribute__((constructor)) static void load(void) {
    const char *mode=getenv("EXP_CAPS");
    if (!mode) return;
    dlopen("/System/Library/PrivateFrameworks/IOGPU.framework/Versions/A/IOGPU",RTLD_NOW|RTLD_LOCAL);
    dlopen("/System/Library/Extensions/AppleParavirtGPUMetalIOGPUFamily.bundle/Contents/MacOS/AppleParavirtGPUMetalIOGPUFamily",RTLD_NOW|RTLD_GLOBAL);
    Class cls=objc_getClass("AppleParavirtDevice");
    if (!cls) { fprintf(stderr,"EXPERIMENT device class absent\n"); return; }
    Method m=class_getInstanceMethod(cls,sel_registerName("supportsFamily:"));
    if (m) { originalFamily=method_getImplementation(m); replace(cls,"supportsFamily:",(IMP)family); }
    if (!strcmp(mode,"rt")) replace(cls,"supportsRaytracing",(IMP)yes);
    else if (!strcmp(mode,"lod-query")) replace(cls,"supportsQueryTextureLOD",(IMP)yes);
    else if (!strcmp(mode,"dynlib")) replace(cls,"supportsDynamicLibraries",(IMP)yes);
    else if (!strcmp(mode,"functions")) replace(cls,"supportsFunctionPointers",(IMP)yes);
}
