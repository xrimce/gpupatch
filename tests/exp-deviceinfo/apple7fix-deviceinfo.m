// Isolated experiment only. Includes, but never changes, the shared patch.
// AP7_INFO_MODE=buffers materializes the already-observed argument-buffer limits.
// AP7_INFO_MODE=cap5 narrows host fields as a negative control.
// AP7_X86_INFO_HOST=1 enables Apple-family-only field predicate on Rosetta.
// No Metal3 conclusion is drawn from Apple-family bits.
#define AP7_TESTING 1
#include "../../apple7fix.m"

static IMP info_original_init;
static unsigned char *info_storage(id obj) {
    Ivar iv=class_getInstanceVariable(object_getClass(obj),"_deviceInfo");
    if(!iv)return NULL;
    ptrdiff_t off=ivar_getOffset(iv);
    const char *enc=ivar_getTypeEncoding(iv);
    if(off<0 || (size_t)off+236>class_getInstanceSize(object_getClass(obj)) ||
       !enc || !strstr(enc,"HostGPUFamilyClamped") || !strstr(enc,"HostGPUFamilies"))return NULL;
    return (unsigned char *)(__bridge void *)obj+off;
}
static uint32_t info_u32(const unsigned char *p,size_t off) {uint32_t v;memcpy(&v,p+off,4);return v;}
static void info_put(unsigned char *p,size_t off,uint32_t v) {memcpy(p+off,&v,4);}

static BOOL info_apple_host(id obj,SEL cmd,NSInteger fam) {
    (void)cmd;
    unsigned char *p=info_storage(obj); if(!p || !p[0xb4+43])return NO;
    uint32_t bits=info_u32(p,0xac);
    if(fam>=1001 && fam<=1005)return (bits&1)!=0;
    if(fam>=1006 && fam<=1009)return (bits&(1u<<(fam-1005)))!=0;
    if(fam==1010)return (bits&(1u<<6))!=0;
    if(fam==1011)return (bits&(1u<<7))!=0;
    return NO; // HostGPUFamilies does not encode a Metal-family predicate.
}

static void info_init(id obj,SEL cmd) {
    unsigned char *p=info_storage(obj);
    const char *mode=getenv("AP7_INFO_MODE");
    if(p) {
        uint32_t cap=info_u32(p,0x90),bits=info_u32(p,0xac);
        logline("INFO pre-init cap=%u bits=%u flags2023=%u mode=%s\n",cap,bits,info_u32(p,0x6c),mode ?: "none");
        // Reject a different layout/device rather than writing guessed locations.
        if(cap==1009 && bits==63 && info_u32(p,0x6c)==7) {
            if(mode && !strcmp(mode,"buffers")) {
                info_put(p,0x94,1);info_put(p,0x98,96);
                p[0xb4+37]=1;p[0xb4+38]=1;
                logline("INFO wrote ArgumentBuffersTier=1 MaxSamplerCount=96 and defined bytes\n");
            } else if(mode && !strcmp(mode,"cap5")) {
                info_put(p,0x90,1005);info_put(p,0xac,1);
                logline("INFO narrowed HostGPUFamilyClamped=1005 HostGPUFamilies=1\n");
            }
        } else logline("INFO guard rejected mutation\n");
    } else logline("INFO storage unavailable\n");
    ((void(*)(id,SEL))info_original_init)(obj,cmd);
}

__attribute__((constructor)) static void info_experiment_init(void) {
    preload_driver();
    Class cls=objc_getClass("AppleParavirtDevice"); if(!cls)return;
    SEL init=sel_registerName("initGPUFamilySupport");
    Method mi=class_getInstanceMethod(cls,init);
    if(mi && !strcmp(method_getTypeEncoding(mi),"v16@0:8")) {
        info_original_init=method_getImplementation(mi);
        if(!class_addMethod(cls,init,(IMP)info_init,method_getTypeEncoding(mi)))
            logline("INFO init hook not added; leaving class unchanged\n");
    }
#if defined(__x86_64__)
    const char *enable=getenv("AP7_X86_INFO_HOST");
    if(enable && enable[0]=='1' && !class_getInstanceMethod(cls,sel_registerName("hostSupportsFamily:"))) {
        Method mf=class_getInstanceMethod(cls,sel_registerName("supportsFamily:"));
        if(mf && class_addMethod(cls,sel_registerName("hostSupportsFamily:"),(IMP)info_apple_host,method_getTypeEncoding(mf)))
            logline("INFO experimental x86 Apple-only field predicate added; Metal3 remains NO\n");
    }
#endif
    apple7fix_init();
}
