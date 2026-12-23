// Candidate copy of apple7fix.m; shared source is deliberately unchanged.
// AP7_X86_INFO_HOST=1 opts into a read-only, build-specific x86 host snapshot.
// AP7_X86_LOGIC_ONLY exposes the pure helpers to a standalone C test.
#if defined(AP7_X86_LOGIC_ONLY) || defined(__x86_64__)
#include <stdint.h>
#include <stddef.h>
#include <string.h>

static int ap7_x86_mask_supports(uint32_t mask, int64_t family) {
    // On the measured host, Apple5 includes Apple1..4. Require its explicit
    // bit rather than treating a nonzero/unknown mask as backward support.
    if (family >= 1001 && family <= 1005) return (mask & 1u) != 0;
    if (family >= 1006 && family <= 1009)
        return (mask & (1u << (unsigned)(family - 1005))) != 0;
    // Bit 5 is Apple9b, not Apple10. Never infer a Metal family here.
    if (family == 1010) return (mask & (1u << 6)) != 0;
    if (family == 1011) return (mask & (1u << 7)) != 0;
    return 0;
}

static int ap7_x86_values_valid(uint32_t flags, uint32_t clamped,
                                uint32_t mask, unsigned maskDefined,
                                unsigned clampDefined, unsigned flagsDefined) {
    return flags == 7 && clamped >= 1005 && clamped <= 1011 &&
        mask != 0 && !(mask & ~UINT32_C(255)) && maskDefined &&
        clampDefined && flagsDefined && ap7_x86_mask_supports(mask, clamped);
}

static uint64_t ap7_x86_layout_digest(const char *encoding) {
    // Noncryptographic identity check for the complete recorded type encoding.
    uint64_t h = UINT64_C(14695981039346656037);
    for (const unsigned char *p = (const unsigned char *)encoding; *p; ++p)
        h = (h ^ *p) * UINT64_C(1099511628211);
    return h;
}
#endif

#ifndef AP7_X86_LOGIC_ONLY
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
// Build:
//   clang -dynamiclib -fobjc-arc -framework Foundation -framework Metal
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
#if defined(__x86_64__)
#import <Metal/Metal.h>
#include <sys/sysctl.h>
#endif

static _Atomic(IMP) orig_supportsFamily = NULL;
static _Atomic(IMP) orig_hostSupportsFamily = NULL;
static _Atomic(IMP) orig_familyName = NULL;
static _Atomic int installed = 0;
#if defined(__x86_64__)
// Upper/lower words are clamped/mask. Nonzero is published only after every
// current device of the target class agrees; no per-query instance reads.
static _Atomic(uint64_t) x86_info_snapshot = 0;
static _Atomic(Class) x86_info_class = Nil;
#endif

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

#if defined(__x86_64__)
static BOOL x86_info_opted_in(void) {
    const char *e = getenv("AP7_X86_INFO_HOST");
    return e && !strcmp(e, "1");
}

static BOOL x86_info_layout(Class cls, ptrdiff_t *offset) {
    // Absolute object position is discovered, never assumed to be 0x488.
    // The build, full type signature, instance size and bounded ivar extent
    // must all match the measured layout before any instance bytes are read.
    if (!cls || strcmp(class_getName(cls), "AppleParavirtDevice") ||
        class_getInstanceSize(cls) != 1536) return NO;
    unsigned n = 0;
    Ivar *ivars = class_copyIvarList(cls, &n);
    Ivar info = NULL;
    for (unsigned i = 0; i < n; ++i)
        if (!strcmp(ivar_getName(ivars[i]), "_deviceInfo")) info = ivars[i];
    if (!info) { free(ivars); return NO; }
    ptrdiff_t off = ivar_getOffset(info);
    const char *encoding = ivar_getTypeEncoding(info);
    size_t end = class_getInstanceSize(cls);
    for (unsigned i = 0; i < n; ++i) {
        ptrdiff_t next = ivar_getOffset(ivars[i]);
        if (next > off && (size_t)next < end) end = (size_t)next;
    }
    BOOL valid = off >= 0 && ((size_t)off % 4) == 0 &&
        (size_t)off >= class_getInstanceSize(class_getSuperclass(cls)) &&
        (size_t)off <= end && end - (size_t)off == 236 &&
        encoding && strlen(encoding) == 3844 &&
        ap7_x86_layout_digest(encoding) == UINT64_C(0x6f12839333912526);
    free(ivars);
    if (valid) *offset = off;
    return valid;
}

static BOOL x86_cache_info_host(Class cls) {
    char build[32] = {0}; size_t buildSize = sizeof(build);
    if (sysctlbyname("kern.osversion", build, &buildSize, NULL, 0) ||
        !memchr(build, 0, sizeof(build)) || strcmp(build, "26C91")) {
        logline("x86 deviceInfo rejected: unvalidated OS build; not installing\n");
        return NO;
    }
    ptrdiff_t off = 0;
    if (!x86_info_layout(cls, &off)) {
        logline("x86 deviceInfo rejected: class/layout/extent mismatch; not installing\n");
        return NO;
    }
    uint64_t snapshot = 0; unsigned count = 0;
    @try {
        @autoreleasepool {
            // Read an unmodified device before swizzling. Do not hook/rebuild
            // initialization caches or write private fields to obtain labels.
            NSArray<id<MTLDevice>> *devices = MTLCopyAllDevices();
            for (id device in devices) {
                if (object_getClass(device) != cls) continue;
                const unsigned char *p = (const unsigned char *)(__bridge void *)device + off;
                uint32_t flags, clamped, mask;
                memcpy(&flags, p + 0x6c, sizeof(flags));
                memcpy(&clamped, p + 0x90, sizeof(clamped));
                memcpy(&mask, p + 0xac, sizeof(mask));
                if (!ap7_x86_values_valid(flags, clamped, mask, p[0xdf], p[0xd8], p[0xcf])) {
                    logline("x86 deviceInfo rejected: values/Defined markers mismatch; not installing\n");
                    return NO;
                }
                uint64_t next = ((uint64_t)clamped << 32) | mask;
                if (count && snapshot != next) {
                    logline("x86 deviceInfo rejected: conflicting devices; not installing\n");
                    return NO;
                }
                snapshot = next; ++count;
            }
        }
    } @catch (NSException *exception) {
        logline("x86 deviceInfo rejected: device enumeration exception %s; not installing\n",
                exception.name.UTF8String);
        return NO;
    }
    if (!count) {
        logline("x86 deviceInfo rejected: no exact-class device; not installing\n");
        return NO;
    }
    atomic_store_explicit(&x86_info_class, cls, memory_order_relaxed);
    atomic_store_explicit(&x86_info_snapshot, snapshot, memory_order_release);
    logline("x86 deviceInfo validated build=%s offset=%td extent=236 mask=%u clamped=%u devices=%u; Metal3 remains NO\n",
            build, off, (unsigned)(uint32_t)snapshot, (unsigned)(snapshot >> 32), count);
    return YES;
}
#endif

static BOOL host_supports(id self, NSInteger fam) {
    IMP fn = atomic_load_explicit(&orig_hostSupportsFamily, memory_order_acquire);
    SEL sel = sel_registerName("hostSupportsFamily:");
    if (fn) return ((BOOL (*)(id, SEL, NSInteger))fn)(self, sel, fam);
#if defined(__x86_64__)
    uint64_t snapshot = atomic_load_explicit(&x86_info_snapshot, memory_order_acquire);
    if (snapshot && object_getClass(self) == atomic_load_explicit(&x86_info_class, memory_order_relaxed))
        return ap7_x86_mask_supports((uint32_t)snapshot, fam) ? YES : NO;
#endif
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

static int install_on_class(Class cls) {
    if (!cls || atomic_load_explicit(&installed, memory_order_acquire)) return 0;

    SEL selFam = sel_registerName("supportsFamily:");
    SEL selHost = sel_registerName("hostSupportsFamily:");
    SEL selName = sel_registerName("familyName");

    Method mHost = class_getInstanceMethod(cls, selHost);
    Method mFam = class_getInstanceMethod(cls, selFam); // inherited from _MTLDevice
    BOOL infoHost = NO;
#if defined(__x86_64__)
    infoHost = !mHost && x86_info_opted_in();
#endif
    if ((!mHost && !infoHost) || !mFam) {
        logline("missing hostSupportsFamily/supportsFamily; not installing\n");
        return 0;
    }
    const char *tFam = method_getTypeEncoding(mFam);
    const char *tHost = mHost ? method_getTypeEncoding(mHost) : NULL;
    char expected[32];
    snprintf(expected, sizeof(expected), "%s24@0:8q16", @encode(BOOL));
    if (!tFam || strcmp(tFam, expected) || (mHost && (!tHost || strcmp(tHost, expected)))) {
        logline("unexpected family ABI guest=%s host=%s; not installing\n",
                tFam ? tFam : "(null)", tHost ? tHost : "(null)");
        return 0;
    }
#if defined(__x86_64__)
    if (infoHost && !x86_cache_info_host(cls)) return 0;
#endif
    atomic_store_explicit(&orig_hostSupportsFamily,
                          mHost ? method_getImplementation(mHost) : NULL, memory_order_release);
    atomic_store_explicit(&orig_supportsFamily,
                          method_getImplementation(mFam), memory_order_release);

    if (has_own_method(cls, selFam)) {
        method_setImplementation(mFam, (IMP)patched_supports);
    } else if (!class_addMethod(cls, selFam, (IMP)patched_supports, tFam)) {
        logline("class_addMethod supportsFamily failed\n");
        return 0;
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
#endif // !AP7_X86_LOGIC_ONLY
