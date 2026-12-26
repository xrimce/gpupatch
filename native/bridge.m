// Private process-local OpenGL framework for arm64 WineMetalGL.
#import <Cocoa/Cocoa.h>
#import <Metal/Metal.h>
#import <OpenGL/CGLDevice.h>
#import <OpenGL/OpenGL.h>
#import <QuartzCore/CAMetalLayer.h>
#import <objc/runtime.h>
#include <pthread.h>
#include <winemetalgl/driver.h>

static const char *const names[] = {
#include "entries.inc"
};
#define COUNT(a) (sizeof(a) / sizeof((a)[0]))
__attribute__((visibility("hidden"))) void *entries[COUNT(names)];
static pthread_key_t current;
static void releaseCurrent(void *ptr) {
    wmgl_make_current(NULL, NULL, NULL);
    CFRelease(ptr);
}
static void installCocoa(void);
__attribute__((constructor)) static void start(void) {
    if (wmgl_initialize(WMGL_DRIVER_ABI_VERSION) || pthread_key_create(&current, releaseCurrent)) {
        fprintf(stderr, "WineMetalGL bridge initialization failed\n");
        abort();
    }
    for (size_t i = 0; i < COUNT(names); i++) {
        entries[i] = wmgl_get_proc_address(names[i]);
        if (!entries[i]) {
            fprintf(stderr, "WineMetalGL missing %s, rebuild the bridge\n", names[i]);
            abort();
        }
    }
    @autoreleasepool {
        installCocoa();
    }
    if (getenv("WMGLHOST_TRACE"))
        fprintf(stderr, "WineMetalGL CGL bridge loaded in %s\n", getprogname());
}

// CGL handles and Cocoa instances share ownership of the same objects.
#define PF(p) ((__bridge WMFormat *)(p))
#define CT(c) ((__bridge WMContext *)(c))
static const int rendererID = 0x00fe0000; // synthetic, only meaningful within this framework
@interface WMFormat : NSObject {
  @public
    struct wmgl_pixel_format bits;
    int index, profile, mask;
}
@end
@implementation WMFormat
- (CGLPixelFormatObj)CGLPixelFormatObj {
    return (__bridge CGLPixelFormatObj)self;
}
- (GLint)numberOfVirtualScreens {
    return 1;
}
- (void)getValues:(GLint *)v forAttribute:(NSOpenGLPixelFormatAttribute)a forVirtualScreen:(GLint)n {
    if (CGLDescribePixelFormat(self.CGLPixelFormatObj, n, (CGLPixelFormatAttribute)a, v))
        *v = 0;
}
@end

CGLError CGLChoosePixelFormat(const CGLPixelFormatAttribute *a, CGLPixelFormatObj *out, GLint *count) {
    *out = NULL;
    *count = 0;
    WMFormat *p = [WMFormat new];
    p->profile = kCGLOGLPVersion_Legacy;
    p->mask = CGDisplayIDToOpenGLDisplayMask(CGMainDisplayID());
    struct wmgl_pixel_format req = {0};
    while (a && *a) {
        switch (*a++) {
        case kCGLPFAOpenGLProfile:
            p->profile = *a++;
            break;
        case kCGLPFADisplayMask:
            p->mask = *a++;
            break;
        case kCGLPFARendererID:
            if (*a++ != rendererID)
                return kCGLBadMatch;
            break;
        case kCGLPFAColorSize:
            req.color_bits = *a++;
            break;
        case kCGLPFAAlphaSize:
            req.alpha_bits = *a++;
            break;
        case kCGLPFADepthSize:
            req.depth_bits = *a++;
            break;
        case kCGLPFAStencilSize:
            req.stencil_bits = *a++;
            break;
        case kCGLPFASampleBuffers:
            req.sample_buffers = *a++;
            break;
        case kCGLPFASamples:
            req.samples = *a++;
            break;
        case kCGLPFAAccumSize:
            req.accum_bits = *a++;
            break;
        case kCGLPFAAuxBuffers:
            req.aux_buffers = *a++;
            break;
        case kCGLPFADoubleBuffer:
            req.double_buffer = 1;
            break;
        case kCGLPFAColorFloat:
            req.float_components = 1;
            break;
        case kCGLPFAAllRenderers:
        case kCGLPFANoRecovery:
        case kCGLPFAAccelerated:
        case kCGLPFAClosestPolicy:
        case kCGLPFAMinimumPolicy:
        case kCGLPFAMaximumPolicy:
        case kCGLPFAAllowOfflineRenderers:
        case kCGLPFASupportsAutomaticGraphicsSwitching:
        case kCGLPFAWindow:
        case kCGLPFAOffScreen:
        case kCGLPFAMultisample:
        case kCGLPFACompliant:
            break;
        default:
            return kCGLBadAttribute;
        }
    }
    if (p->profile != kCGLOGLPVersion_Legacy && p->profile != kCGLOGLPVersion_GL3_Core &&
        p->profile != kCGLOGLPVersion_GL4_Core)
        return kCGLBadAttribute;
    unsigned windows, n = wmgl_get_pixel_formats(NULL, 0, &windows);
    struct wmgl_pixel_format *list = calloc(n, sizeof(*list));
    if (!list)
        return kCGLBadAlloc;
    wmgl_get_pixel_formats(list, n, &windows);
    for (unsigned i = 0; i < windows; i++) {
        struct wmgl_pixel_format f = list[i];
        if (f.double_buffer != req.double_buffer || f.float_components != req.float_components ||
            f.color_bits < req.color_bits || f.alpha_bits < req.alpha_bits || f.depth_bits < req.depth_bits ||
            f.stencil_bits < req.stencil_bits || f.sample_buffers < req.sample_buffers ||
            f.samples < req.samples || f.accum_bits < req.accum_bits || f.aux_buffers < req.aux_buffers)
            continue;
        p->bits = f;
        p->index = i + 1;
        break;
    }
    free(list);
    if (!p->index)
        return kCGLBadPixelFormat;
    *out = (__bridge_retained CGLPixelFormatObj)p;
    *count = 1;
    return kCGLNoError;
}
CGLError CGLDescribePixelFormat(CGLPixelFormatObj pix, GLint screen, CGLPixelFormatAttribute a, GLint *v) {
    if (!pix || screen)
        return kCGLBadPixelFormat;
    WMFormat *p = PF(pix);
    switch (a) {
    case kCGLPFAOpenGLProfile:
        *v = p->profile;
        break;
    case kCGLPFARendererID:
        *v = rendererID;
        break;
    case kCGLPFADisplayMask:
        *v = p->mask;
        break;
    case kCGLPFAAccelerated:
    case kCGLPFAWindow:
    case kCGLPFAOffScreen:
    case kCGLPFACompliant:
    case kCGLPFAVirtualScreenCount:
        *v = 1;
        break;
    case kCGLPFADoubleBuffer:
        *v = p->bits.double_buffer;
        break;
    case kCGLPFAColorSize:
        *v = p->bits.color_bits;
        break;
    case kCGLPFAAlphaSize:
        *v = p->bits.alpha_bits;
        break;
    case kCGLPFADepthSize:
        *v = p->bits.depth_bits;
        break;
    case kCGLPFAStencilSize:
        *v = p->bits.stencil_bits;
        break;
    case kCGLPFASampleBuffers:
        *v = p->bits.sample_buffers;
        break;
    case kCGLPFASamples:
        *v = p->bits.samples;
        break;
    case kCGLPFAAccumSize:
        *v = p->bits.accum_bits;
        break;
    case kCGLPFAAuxBuffers:
        *v = p->bits.aux_buffers;
        break;
    case kCGLPFAColorFloat:
        *v = p->bits.float_components;
        break;
    case kCGLPFAStereo:
    case kCGLPFATripleBuffer:
        *v = 0;
        break;
    default:
        return kCGLBadAttribute;
    }
    return kCGLNoError;
}
#define LIFETIME(kind, type)                                                                                 \
    type CGLRetain##kind(type obj) {                                                                         \
        if (obj)                                                                                             \
            CFRetain(obj);                                                                                   \
        return obj;                                                                                          \
    }                                                                                                        \
    void CGLRelease##kind(type obj) {                                                                        \
        if (obj)                                                                                             \
            CFRelease(obj);                                                                                  \
    }                                                                                                        \
    GLuint CGLGet##kind##RetainCount(type obj) { return obj ? (GLuint)CFGetRetainCount(obj) : 0; }           \
    CGLError CGLDestroy##kind(type obj) {                                                                    \
        CGLRelease##kind(obj);                                                                               \
        return kCGLNoError;                                                                                  \
    }
LIFETIME(PixelFormat, CGLPixelFormatObj)
LIFETIME(Context, CGLContextObj)

@interface WMContext : NSObject {
  @public
    wmgl_context *core;
    wmgl_surface *surface;
    WMFormat *format;
    NSRecursiveLock *mutex;
    CAMetalLayer *layer;
    __weak NSView *view;
    int width, height, interval;
    NSObject *group;
}
- (BOOL)attach:(NSView *)target;
- (void)update;
@end
CGLContextObj CGLGetCurrentContext(void) { return pthread_getspecific(current); }
CGLError CGLSetCurrentContext(CGLContextObj obj) {
    WMContext *c = CT(obj);
    CGLContextObj old = CGLGetCurrentContext();
    if (obj == old)
        return kCGLNoError;
    if (pthread_setspecific(current, obj))
        return kCGLBadAlloc;
    if (!wmgl_make_current(c ? c->core : NULL, c ? c->surface : NULL, c ? c->surface : NULL)) {
        pthread_setspecific(current, old);
        return kCGLBadContext;
    }
    CGLRetainContext(obj);
    CGLReleaseContext(old);
    return kCGLNoError;
}
CGLError CGLCreateContext(CGLPixelFormatObj pix, CGLContextObj share, CGLContextObj *out) {
    *out = NULL;
    if (!pix)
        return kCGLBadPixelFormat;
    WMContext *c = [WMContext new];
    c->format = PF(pix);
    c->mutex = [NSRecursiveLock new];
    c->group = share ? CT(share)->group : [NSObject new];
    int profile = c->format->profile, error = 0;
    int attrs[] = {0x2091, profile >> 12, 0x2092, (profile >> 8) & 15, 0x9126, 1, 0};
    c->core = wmgl_context_create(c->format->index, share ? CT(share)->core : NULL,
                                  profile == kCGLOGLPVersion_Legacy ? NULL : attrs, &error);
    if (!c->core)
        return error == WMGL_ERROR_BAD_SHARE ? kCGLBadMatch : kCGLBadContext;
    if (![c attach:nil])
        return kCGLBadDrawable;
    *out = (__bridge_retained CGLContextObj)c;
    return kCGLNoError;
}
CGLShareGroupObj CGLGetShareGroup(CGLContextObj c) {
    return c ? (__bridge CGLShareGroupObj)CT(c)->group : NULL;
}
CGLPixelFormatObj CGLGetPixelFormat(CGLContextObj c) { return c ? [CT(c)->format CGLPixelFormatObj] : NULL; }
CGLError CGLLockContext(CGLContextObj c) {
    if (!c)
        return kCGLBadContext;
    [CT(c)->mutex lock];
    return kCGLNoError;
}
CGLError CGLUnlockContext(CGLContextObj c) {
    if (!c)
        return kCGLBadContext;
    [CT(c)->mutex unlock];
    return kCGLNoError;
}
CGLError CGLSetVirtualScreen(CGLContextObj c, GLint s) {
    return !c ? kCGLBadContext : s ? kCGLBadDisplay : kCGLNoError;
}
CGLError CGLGetVirtualScreen(CGLContextObj c, GLint *s) {
    *s = 0;
    return c ? kCGLNoError : kCGLBadContext;
}
CGLError CGLSetParameter(CGLContextObj obj, CGLContextParameter param, const GLint *v) {
    WMContext *c = CT(obj);
    if (!c)
        return kCGLBadContext;
    if (param != kCGLCPSwapInterval)
        return kCGLBadEnumeration;
    c->interval = *v;
    wmgl_surface_flush(c->surface, WMGL_FLUSH_INTERVAL, c->width, c->height, *v);
    return kCGLNoError;
}
CGLError CGLGetParameter(CGLContextObj obj, CGLContextParameter param, GLint *v) {
    WMContext *c = CT(obj);
    if (!c)
        return kCGLBadContext;
    switch (param) {
    case kCGLCPSwapInterval:
        *v = c->interval;
        break;
    case kCGLCPHasDrawable:
        *v = (c->layer != nil);
        break;
    case kCGLCPSurfaceBackingSize:
        v[0] = c->width;
        v[1] = c->height;
        break;
    case kCGLCPCurrentRendererID:
        *v = rendererID;
        break;
    case kCGLCPGPUVertexProcessing:
    case kCGLCPGPUFragmentProcessing:
        *v = 1;
        break;
    default:
        return kCGLBadEnumeration;
    }
    return kCGLNoError;
}
CGLError CGLClearDrawable(CGLContextObj c) { return c && [CT(c) attach:nil] ? kCGLNoError : kCGLBadDrawable; }
CGLError CGLFlushDrawable(CGLContextObj c) {
    if (!c)
        return kCGLBadContext;
    if (CT(c)->layer)
        wmgl_surface_swap(CT(c)->surface);
    else
        wmgl_surface_flush(CT(c)->surface, WMGL_FLUSH_FINISHED, CT(c)->width, CT(c)->height, 0);
    return kCGLNoError;
}
CGLError CGLUpdateContext(CGLContextObj c) {
    if (!c)
        return kCGLBadContext;
    [CT(c) update];
    return kCGLNoError;
}

@implementation WMContext
- (CGLContextObj)CGLContextObj {
    return (__bridge CGLContextObj)self;
}
- (WMFormat *)pixelFormat {
    return format;
}
- (NSView *)view {
    return view;
}
- (void)setView:(NSView *)v {
    if (![self attach:v])
        NSLog(@"WineMetalGL failed to attach view");
}
- (void)clearDrawable {
    CGLClearDrawable(self.CGLContextObj);
}
- (void)makeCurrentContext {
    CGLSetCurrentContext(self.CGLContextObj);
}
- (void)flushBuffer {
    CGLFlushDrawable(self.CGLContextObj);
}
- (void)lock {
    [mutex lock];
}
- (void)unlock {
    [mutex unlock];
}
- (GLint)currentVirtualScreen {
    return 0;
}
- (void)setCurrentVirtualScreen:(GLint)s {
    CGLSetVirtualScreen(self.CGLContextObj, s);
}
- (void)setValues:(const GLint *)v forParameter:(NSOpenGLContextParameter)p {
    CGLSetParameter(self.CGLContextObj, (CGLContextParameter)p, v);
}
- (void)getValues:(GLint *)v forParameter:(NSOpenGLContextParameter)p {
    if (CGLGetParameter(self.CGLContextObj, (CGLContextParameter)p, v))
        *v = 0;
}
- (BOOL)attach:(NSView *)target {
    if (target && view == target) {
        [self update];
        return YES;
    }
    CAMetalLayer *next = nil;
    wmgl_surface *s;
    int w = 1, h = 1;
    if (target) {
        target.wantsLayer = YES;
        next = [CAMetalLayer layer];
        next.device = MTLCreateSystemDefaultDevice();
        next.frame = target.layer.bounds;
        next.autoresizingMask = kCALayerWidthSizable | kCALayerHeightSizable;
        next.contentsScale =
            target.wantsBestResolutionOpenGLSurface ? MAX(target.window.backingScaleFactor, 1) : 1;
        w = MAX(1, lround(target.bounds.size.width * next.contentsScale));
        h = MAX(1, lround(target.bounds.size.height * next.contentsScale));
        [target.layer addSublayer:next];
        s = wmgl_surface_create_window((__bridge void *)next, format->index, w, h);
    } else
        s = wmgl_surface_create_pbuffer(format->index, w, h);
    if (!s || (CGLGetCurrentContext() == self.CGLContextObj && !wmgl_make_current(core, s, s))) {
        if (s)
            wmgl_surface_destroy(s);
        [next removeFromSuperlayer];
        return NO;
    }
    if (surface)
        wmgl_surface_destroy(surface);
    [layer removeFromSuperlayer];
    layer = next;
    surface = s;
    view = target;
    width = w;
    height = h;
    wmgl_surface_flush(surface, WMGL_FLUSH_INTERVAL, width, height, interval);
    return YES;
}
- (void)update {
    NSView *target = view;
    if (!target)
        return;
    layer.frame = target.layer.bounds;
    layer.contentsScale =
        target.wantsBestResolutionOpenGLSurface ? MAX(target.window.backingScaleFactor, 1) : 1;
    int w = MAX(1, lround(target.bounds.size.width * layer.contentsScale));
    int h = MAX(1, lround(target.bounds.size.height * layer.contentsScale));
    if (w == width && h == height)
        return;
    width = w;
    height = h;
    wmgl_surface_flush(surface, WMGL_FLUSH_UPDATED, w, h, interval);
}
- (void)dealloc {
    if (core)
        wmgl_context_destroy(core);
    if (surface)
        wmgl_surface_destroy(surface);
    [layer removeFromSuperlayer];
}
@end

// Only replace public factories and current-context accessors. The returned
// objects implement the corresponding Cocoa selectors over the CGL handles.
@interface WMFactories : NSObject
@end
@implementation WMFactories
- (id)initWithAttributes:(const NSOpenGLPixelFormatAttribute *)attrs {
    CGLPixelFormatObj p;
    GLint n;
    if (CGLChoosePixelFormat((const CGLPixelFormatAttribute *)attrs, &p, &n))
        return nil;
    return (__bridge_transfer id)p;
}
- (id)initWithCGLPixelFormatObj:(CGLPixelFormatObj)p {
    return (__bridge id)p;
}
- (id)initWithFormat:(WMFormat *)f shareContext:(WMContext *)other {
    CGLContextObj c;
    if (!f || CGLCreateContext(f.CGLPixelFormatObj, other.CGLContextObj, &c))
        return nil;
    return (__bridge_transfer id)c;
}
- (id)initWithCGLContextObj:(CGLContextObj)c {
    return (__bridge id)c;
}
+ (id)currentContext {
    return CT(CGLGetCurrentContext());
}
+ (void)clearCurrentContext {
    CGLSetCurrentContext(NULL);
}
@end
static void replace(Class dst, Class src, SEL sel) {
    Method m = class_getInstanceMethod(src, sel);
    class_replaceMethod(dst, sel, method_getImplementation(m), method_getTypeEncoding(m));
}
static void installCocoa(void) {
    Class f = NSOpenGLPixelFormat.class, c = NSOpenGLContext.class, s = WMFactories.class;
    replace(f, s, @selector(initWithAttributes:));
    replace(f, s, @selector(initWithCGLPixelFormatObj:));
    replace(c, s, @selector(initWithFormat:shareContext:));
    replace(c, s, @selector(initWithCGLContextObj:));
    replace(object_getClass(c), object_getClass(s), @selector(currentContext));
    replace(object_getClass(c), object_getClass(s), @selector(clearCurrentContext));
}
