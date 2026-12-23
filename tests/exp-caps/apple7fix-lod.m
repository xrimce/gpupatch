// apple7fix.m — DYLD-inserted runtime patch for AppleParavirtDevice.
// Goal: optionally expose newer host GPU families via supportsFamily:.
// Default stays at the guest Apple5 cap: host support alone does not prove
// guest implementation. No code-page writes, no sysdir changes.
// Modeled on paravirtfix.m (same worker/log/atomic patterns).
//
// Env:
//   AP7_LOG=/path/log            log file (default: $TMPDIR/apple7fix.log)
//   AP7_MAX_FAMILY=1009          opt in to newer families (safe default 1005)
//   AP7_METAL3=1                 also claim MTLGPUFamilyMetal3 (5001)
//   AP7_FAMILYNAME=1             report highest host family within the cap
//   AP7_LOD=1                    opt in to tested fragment texture-LOD queries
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
static _Atomic(IMP) orig_hostSupportsFamily = NULL;
static _Atomic(IMP) orig_familyName = NULL;
static _Atomic int installed = 0;
static _Atomic int lod_installed = 0;

static long max_family(void) {
    const char *e = getenv("AP7_MAX_FAMILY");
    if (e && *e) {
        char *end = NULL;
        long v = strtol(e, &end, 10);
        if (end && !*end && v >= 1001 && v <= 1011) return v;
    }
    // Host support does not imply a guest encoder implementation (e.g. mesh).
    return 1005;
}

static void logline(const char *fmt, ...) {
    const char *path = getenv("AP7_LOG");
    char fallback[512];
    if (!path || !*path) {
        const char *tmp = getenv("TMPDIR");
        if (!tmp || !*tmp) tmp = "/tmp/";
        snprintf(fallback, sizeof(fallback), "%s%sapple7fix.log", tmp,
                 tmp[strlen(tmp) - 1] == '/' ? "" : "/");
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
    if (fam >= 1001 && fam < 2000) {
        r = (fam <= mf) ? host_supports(self, fam) : NO;
    } else if (fam == 5001) { // Metal3
        r = (getenv("AP7_METAL3") && getenv("AP7_METAL3")[0] == '1')
            ? host_supports(self, fam) : NO;
    } else if (fam >= 5002 && fam < 6000) { // Metal4 and future Metal families
        r = NO;
    } else {
        IMP fn = atomic_load_explicit(&orig_supportsFamily, memory_order_acquire);
        r = fn ? ((BOOL (*)(id, SEL, NSInteger))fn)(self, _cmd, fam) : NO;
    }
    if (getenv("AP7_DEBUG") && getenv("AP7_DEBUG")[0] == '1')
        logline("supportsFamily(%ld)=%d\n", (long)fam, r);
    return r;
}

static id patched_familyName(id self, SEL _cmd) {
    long mf = max_family();
    for (long fam = mf; fam >= 1001; --fam)
        if (host_supports(self, fam))
            return [NSString stringWithFormat:@"Apple%ld", fam - 1000];
    IMP fn = atomic_load_explicit(&orig_familyName, memory_order_acquire);
    return fn ? ((id (*)(id, SEL))fn)(self, _cmd) : nil;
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

static BOOL patched_queryTextureLOD(id self, SEL _cmd) {
    (void)self;
    (void)_cmd;
    return YES;
}

static int install_lod_on_class(Class cls) {
    if (!cls || atomic_load_explicit(&lod_installed, memory_order_acquire)) return 0;
    const char *option = getenv("AP7_LOD");
    // Startup opt-in only; do not reinterpret arbitrary strings beginning with 1.
    if (!option || strcmp(option, "1")) return 0;
    SEL sel = sel_registerName("supportsQueryTextureLOD");
    Method method = class_getInstanceMethod(cls, sel);
    const char *type = method ? method_getTypeEncoding(method) : NULL;
    char expected[32];
    snprintf(expected, sizeof(expected), "%s16@0:8", @encode(BOOL));
    if (!type || strcmp(type, expected)) {
        logline("AP7_LOD=1 unexpected supportsQueryTextureLOD ABI=%s; not installing LOD\n",
                type ? type : "MISSING");
        return 0;
    }
    if (has_own_method(cls, sel)) {
        method_setImplementation(method, (IMP)patched_queryTextureLOD);
    } else if (!class_addMethod(cls, sel, (IMP)patched_queryTextureLOD, type)) {
        logline("AP7_LOD=1 class_addMethod supportsQueryTextureLOD failed; not installing LOD\n");
        return 0;
    }
    atomic_store_explicit(&lod_installed, 1, memory_order_release);
    logline("installed supportsQueryTextureLOD patch AP7_LOD=1 ABI=%s (fragment subset tested)\n", type);
    return 1;
}

static int install_on_class(Class cls) {
    // LOD is independent: x86 may expose this method without hostSupportsFamily:.
    int lod = install_lod_on_class(cls);
    if (!cls || atomic_load_explicit(&installed, memory_order_acquire)) return lod;

    SEL selFam = sel_registerName("supportsFamily:");
    SEL selHost = sel_registerName("hostSupportsFamily:");
    SEL selName = sel_registerName("familyName");

    Method mHost = class_getInstanceMethod(cls, selHost);
    Method mFam = class_getInstanceMethod(cls, selFam); // inherited from _MTLDevice
    if (!mHost || !mFam) {
        logline("missing hostSupportsFamily/supportsFamily; not installing\n");
        return lod;
    }
    const char *tFam = method_getTypeEncoding(mFam);
    const char *tHost = method_getTypeEncoding(mHost);
    char expected[32];
    snprintf(expected, sizeof(expected), "%s24@0:8q16", @encode(BOOL));
    if (!tFam || strcmp(tFam, expected) || !tHost || strcmp(tHost, expected)) {
        logline("unexpected family ABI guest=%s host=%s; not installing\n",
                tFam ? tFam : "(null)", tHost ? tHost : "(null)");
        return lod;
    }
    atomic_store_explicit(&orig_hostSupportsFamily,
                          method_getImplementation(mHost), memory_order_release);
    atomic_store_explicit(&orig_supportsFamily,
                          method_getImplementation(mFam), memory_order_release);

    if (has_own_method(cls, selFam)) {
        method_setImplementation(mFam, (IMP)patched_supports);
    } else if (!class_addMethod(cls, selFam, (IMP)patched_supports, tFam)) {
        logline("class_addMethod supportsFamily failed\n");
        return lod;
    }

    // supportsFamily:withFamilyArray:count: is a membership helper, not a
    // capability query. Leave its implementation and ABI entirely untouched.

    if (getenv("AP7_FAMILYNAME") && getenv("AP7_FAMILYNAME")[0] == '1') {
        Method mName = class_getInstanceMethod(cls, selName);
        if (mName && !strcmp(method_getTypeEncoding(mName), "@16@0:8")) {
            atomic_store_explicit(&orig_familyName,
                                  method_getImplementation(mName), memory_order_release);
            if (has_own_method(cls, selName)) {
                method_setImplementation(mName, (IMP)patched_familyName);
            } else if (!class_addMethod(cls, selName, (IMP)patched_familyName,
                                        method_getTypeEncoding(mName))) {
                logline("class_addMethod familyName failed; leaving original\n");
            }
        }
    }

    atomic_store_explicit(&installed, 1, memory_order_release);
    logline("installed supportsFamily patch max=%ld metal3=%d familyName=%d\n",
            max_family(),
            getenv("AP7_METAL3") && getenv("AP7_METAL3")[0] == '1',
            getenv("AP7_FAMILYNAME") && getenv("AP7_FAMILYNAME")[0] == '1');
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
        if (cls) {
            install_on_class(cls);
            return NULL; // An incompatible ABI will not improve by polling.
        }
        sleep(1);
    }
    logline("driver class not found after polling\n");
    return NULL;
}

#ifndef AP7_TESTING
__attribute__((constructor))
#endif
static void apple7fix_init(void) {
    const char *program = getprogname();
    // Skip known non-GPU helpers if DYLD_INSERT_LIBRARIES leaks into them.
    if (program && (!strcmp(program, "RobloxPlayerUpdater") ||
                    !strcmp(program, "crashpad_handler"))) return;
    preload_driver();
    Class cls = objc_getClass("AppleParavirtDevice");
    if (cls) {
        install_on_class(cls);
        return;
    }
    pthread_t t;
    pthread_attr_t attr;
    int rc = pthread_attr_init(&attr);
    if (rc) { logline("pthread_attr_init failed: %s\n", strerror(rc)); return; }
    rc = pthread_attr_setdetachstate(&attr, PTHREAD_CREATE_DETACHED);
    if (!rc) rc = pthread_create(&t, &attr, worker, NULL);
    pthread_attr_destroy(&attr);
    if (rc) logline("worker creation failed: %s\n", strerror(rc));
}
