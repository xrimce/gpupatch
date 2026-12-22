// apple7fix.m — DYLD-inserted runtime patch for AppleParavirtDevice.
// Goal: expose host GPU families (up to the host-clamped family, Apple9 on
// the M4 Pro (Virtual) host) through -[MTLDevice supportsFamily:] instead
// of the guest-visible Apple5 cap. No code-page writes, no sysdir changes.
// Modeled on paravirtfix.m (same worker/log/atomic patterns).
//
// Env:
//   AP7_LOG=/path/log            log file (default: $TMPDIR/apple7fix.log)
//   AP7_MAX_FAMILY=1009          max MTLGPUFamilyAppleN to expose (default 1009)
//   AP7_METAL3=1                 also claim MTLGPUFamilyMetal3 (5001)
//   AP7_FAMILYNAME=1             also patch -familyName to @"Apple9"
// Build:
//   clang -dynamiclib -fobjc-arc -framework Foundation -framework Metal \
//     -o libapple7fix.dylib apple7fix.m
// Run:
//   DYLD_INSERT_LIBRARIES=$PWD/libapple7fix.dylib AP7_LOG=$PWD/apple7.log ./apple7test

#import <Foundation/Foundation.h>
#include <objc/runtime.h>
#include <objc/message.h>
#include <stdio.h>
#include <stdarg.h>
#include <stdint.h>
#include <stdatomic.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include <pthread.h>
#include <dlfcn.h>

static _Atomic(IMP) orig_supportsFamily = NULL;
static _Atomic(IMP) orig_supportsFamilyArray = NULL;
static _Atomic(IMP) orig_hostSupportsFamily = NULL;
static _Atomic(IMP) orig_familyName = NULL;
static _Atomic int installed = 0;

static long max_family(void) {
    const char *e = getenv("AP7_MAX_FAMILY");
    if (e && *e) {
        char *end = NULL;
        long v = strtol(e, &end, 10);
        if (end && !*end && v >= 1001 && v <= 1011) return v;
    }
    return 1009; // MTLGPUFamilyApple9 == host HostGPUFamilyClamped here
}

static void logline(const char *fmt, ...) {
    const char *path = getenv("AP7_LOG");
    char fallback[512];
    if (!path || !*path) {
        const char *tmp = getenv("TMPDIR");
        if (!tmp || !*tmp) tmp = "/tmp/";
        snprintf(fallback, sizeof(fallback), "%sapple7fix.log", tmp);
        path = fallback;
    }
    FILE *f = fopen(path, "a");
    if (!f) return;
    va_list ap;
    va_start(ap, fmt);
    fprintf(f, "pid=%d ", (int)getpid());
    vfprintf(f, fmt, ap);
    va_end(ap);
    fclose(f);
}

static BOOL host_supports(id self, NSInteger fam) {
    IMP fn = atomic_load_explicit(&orig_hostSupportsFamily, memory_order_acquire);
    SEL sel = sel_registerName("hostSupportsFamily:");
    if (fn) return ((BOOL (*)(id, SEL, NSInteger))fn)(self, sel, fam);
    return NO;
}

// Authoritative predicate — deliberately does NOT delegate to the captured
// _MTLDevice IMP for AppleN/Metal families. Empirically (v1), delegating
// leaked YES for Apple10/11/Metal4: _MTLDevice caches family support during
// device init (initGPUFamilySupport) via virtual dispatch, and by query
// time its cached answer no longer matches hostSupportsFamily:.
static BOOL patched_supports(id self, SEL _cmd, NSInteger fam) {
    (void)_cmd;
    long mf = max_family();
    BOOL r;
    if (fam >= 1001 && fam <= 1011) {
        r = (fam <= mf) ? host_supports(self, fam) : NO;
    } else if (fam == 5001) { // Metal3
        r = (getenv("AP7_METAL3") && getenv("AP7_METAL3")[0] == '1')
            ? host_supports(self, fam) : NO;
    } else if (fam == 5002) { // Metal4
        r = NO;
    } else if (fam == 2001 || fam == 2002 || // Mac1/Mac2 (deprecated aliases)
               fam == 3001 || fam == 3002 || fam == 3003) { // Common1-3
        r = YES; // matches unpatched baseline on this device
    } else {
        r = NO;
    }
    if (getenv("AP7_DEBUG") && getenv("AP7_DEBUG")[0] == '1')
        logline("supportsFamily(%ld)=%d\n", (long)fam, r);
    return r;
}

static BOOL patched_supports_array(id self, SEL _cmd, NSInteger fam,
                                   const NSInteger *arr, NSUInteger count) {
    (void)_cmd;
    // Private API semantics (verified against baseline in apple7test):
    // YES if ANY listed family is supported. Uses the patched predicate.
    if (!arr) return NO;
    for (NSUInteger i = 0; i < count; i++)
        if (patched_supports(self, _cmd, arr[i])) return YES;
    if (fam >= 1001) return patched_supports(self, _cmd, fam);
    return NO;
}

static id patched_familyName(id self, SEL _cmd) {
    (void)self; (void)_cmd;
    long mf = max_family();
    char buf[32];
    snprintf(buf, sizeof(buf), "Apple%ld", mf - 1000);
    return CFBridgingRelease(CFStringCreateWithCString(NULL, buf, kCFStringEncodingUTF8));
}

// Returns YES if cls defines sel itself (not inherited).
static BOOL has_own_method(Class cls, SEL sel) {
    unsigned int n = 0;
    Method *ms = class_copyMethodList(cls, &n);
    BOOL found = NO;
    for (unsigned i = 0; i < n; i++)
        if (method_getName(ms[i]) == sel) { found = YES; break; }
    free(ms);
    return found;
}

static int install_on_class(Class cls) {
    if (!cls || atomic_load_explicit(&installed, memory_order_acquire)) return 0;

    SEL selFam = sel_registerName("supportsFamily:");
    SEL selArr = sel_registerName("supportsFamily:withFamilyArray:count:");
    SEL selHost = sel_registerName("hostSupportsFamily:");
    SEL selName = sel_registerName("familyName");

    Method mHost = class_getInstanceMethod(cls, selHost);
    Method mFam = class_getInstanceMethod(cls, selFam); // inherited from _MTLDevice
    if (!mHost || !mFam) {
        logline("missing hostSupportsFamily/supportsFamily; not installing\n");
        return 0;
    }
    const char *tFam = method_getTypeEncoding(mFam);
    if (!tFam || strcmp(tFam, "B24@0:8q16")) {
        logline("unexpected supportsFamily ABI %s; not installing\n", tFam ? tFam : "(null)");
        return 0;
    }
    atomic_store_explicit(&orig_hostSupportsFamily,
                          method_getImplementation(mHost), memory_order_release);
    atomic_store_explicit(&orig_supportsFamily,
                          method_getImplementation(mFam), memory_order_release);

    if (has_own_method(cls, selFam)) {
        method_setImplementation(mFam, (IMP)patched_supports);
    } else if (!class_addMethod(cls, selFam, (IMP)patched_supports, "B24@0:8q16")) {
        logline("class_addMethod supportsFamily failed\n");
        return 0;
    }

    Method mArr = class_getInstanceMethod(cls, selArr);
    if (mArr) {
        atomic_store_explicit(&orig_supportsFamilyArray,
                              method_getImplementation(mArr), memory_order_release);
        if (has_own_method(cls, selArr)) {
            method_setImplementation(mArr, (IMP)patched_supports_array);
        } else {
            class_addMethod(cls, selArr, (IMP)patched_supports_array,
                            "B40@0:8q16r^q24Q32");
        }
    }

    if (getenv("AP7_FAMILYNAME") && getenv("AP7_FAMILYNAME")[0] == '1') {
        Method mName = class_getInstanceMethod(cls, selName);
        if (mName) {
            atomic_store_explicit(&orig_familyName,
                                  method_getImplementation(mName), memory_order_release);
            method_setImplementation(mName, (IMP)patched_familyName);
        }
    }

    atomic_store_explicit(&installed, 1, memory_order_release);
    logline("installed supportsFamily patch max=%ld metal3=%d familyName=%d\n",
            max_family(),
            getenv("AP7_METAL3") ? 1 : 0,
            getenv("AP7_FAMILYNAME") ? 1 : 0);
    return 1;
}

static void preload_driver(void) {
    // Force the driver bundle's classes to register before main() runs, so
    // the swizzle is in place before the first MTLCreateSystemDefaultDevice.
    dlopen("/System/Library/PrivateFrameworks/IOGPU.framework/Versions/A/IOGPU",
           RTLD_NOW | RTLD_LOCAL);
    void *h = dlopen("/System/Library/Extensions/AppleParavirtGPUMetalIOGPUFamily.bundle/Contents/MacOS/AppleParavirtGPUMetalIOGPUFamily",
                     RTLD_NOW | RTLD_GLOBAL);
    if (!h) logline("driver dlopen failed: %s\n", dlerror());
}

static void *worker(void *arg) {
    (void)arg;
    for (int i = 0; i < 300; i++) {
        Class cls = objc_getClass("AppleParavirtDevice");
        if (cls && install_on_class(cls)) return NULL;
        sleep(1);
    }
    logline("driver class not found after polling\n");
    return NULL;
}

__attribute__((constructor))
static void apple7fix_init(void) {
    const char *program = getprogname();
    // Skip known non-GPU helpers if DYLD_INSERT_LIBRARIES leaks into them.
    if (program && (!strcmp(program, "RobloxPlayerUpdater") ||
                    !strcmp(program, "crashpad_handler"))) return;
    preload_driver();
    Class cls = objc_getClass("AppleParavirtDevice");
    if (cls && install_on_class(cls)) return;
    pthread_t t;
    pthread_attr_t attr;
    if (!pthread_attr_init(&attr)) {
        pthread_attr_setdetachstate(&attr, PTHREAD_CREATE_DETACHED);
        pthread_create(&t, &attr, worker, NULL);
        pthread_attr_destroy(&attr);
    }
}
