// Read-only CGL enumeration. No capability overrides or driver changes.
#define GL_SILENCE_DEPRECATION
#include <OpenGL/OpenGL.h>
#include <OpenGL/gl.h>
#include <dlfcn.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include <sys/wait.h>
#include <unistd.h>

typedef const GLubyte *(*GetStringi)(GLenum, GLuint);
#ifndef GL_NUM_EXTENSIONS
#define GL_NUM_EXTENSIONS 0x821D
#endif
static void result(const char *operation, CGLError error) {
    printf("CGL operation=%s error=%d description=%s\n", operation, error,
           CGLErrorString(error) ? CGLErrorString(error) : "unknown");
}
static int extension(const char *all, const char *name) {
    size_t length = strlen(name);
    if (!all) return 0;
    for (const char *p = all; (p = strstr(p, name)); p += length)
        if ((p == all || p[-1] == ' ') && (!p[length] || p[length] == ' ')) return 1;
    return 0;
}
static void test(const char *name, const CGLPixelFormatAttribute *attributes) {
    printf("CASE %s\n", name);
    printf("ATTRIBUTES");
    for (unsigned i = 0; attributes[i]; ++i) printf(" %u", (unsigned)attributes[i]);
    printf(" 0\n");
    CGLPixelFormatObj format = NULL;
    GLint count = 0;
    CGLError error = CGLChoosePixelFormat(attributes, &format, &count);
    result("choose-pixel-format", error);
    printf("PIXEL_FORMAT count=%d object=%p\n", count, (void *)format);
    if (error || !format) {
        if (format) CGLDestroyPixelFormat(format);
        return;
    }
    const CGLPixelFormatAttribute keys[] = {kCGLPFAAccelerated, kCGLPFARendererID,
                                          kCGLPFAVirtualScreenCount, kCGLPFAOpenGLProfile};
    const char *keynames[] = {"accelerated", "renderer-id", "virtual-screens", "profile"};
    for (unsigned i = 0; i < sizeof(keys)/sizeof(*keys); ++i) {
        GLint value = -1;
        error = CGLDescribePixelFormat(format, 0, keys[i], &value);
        printf("PIXEL_ATTRIBUTE %s=%d hex=0x%x error=%d\n", keynames[i], value, value, error);
    }
    CGLContextObj context = NULL;
    error = CGLCreateContext(format, NULL, &context);
    result("create-context", error);
    if (!error && context) {
        error = CGLSetCurrentContext(context);
        result("set-current", error);
        if (!error) {
            const GLubyte *renderer = glGetString(GL_RENDERER);
            const GLubyte *vendor = glGetString(GL_VENDOR);
            const GLubyte *version = glGetString(GL_VERSION);
            GLint maximum = 0;
            glGetIntegerv(GL_MAX_TEXTURE_SIZE, &maximum);
            printf("GL_RENDERER=%s\nGL_VENDOR=%s\nGL_VERSION=%s\nGL_MAX_TEXTURE_SIZE=%d\n",
                   renderer ? (const char *)renderer : "NULL", vendor ? (const char *)vendor : "NULL",
                   version ? (const char *)version : "NULL", maximum);
            int storage = 0, srgb = 0;
            const char *extensions = NULL;
            if (version && version[0] >= '3') {
                GetStringi getStringi = (GetStringi)dlsym(RTLD_DEFAULT, "glGetStringi");
                GLint n = 0;
                glGetIntegerv(GL_NUM_EXTENSIONS, &n);
                if (getStringi) for (GLint i = 0; i < n; ++i) {
                    const char *entry = (const char *)getStringi(GL_EXTENSIONS, (GLuint)i);
                    storage |= entry && !strcmp(entry, "GL_ARB_texture_storage");
                    srgb |= entry && !strcmp(entry, "GL_EXT_texture_sRGB");
                }
            } else {
                extensions = (const char *)glGetString(GL_EXTENSIONS);
                storage = extension(extensions, "GL_ARB_texture_storage");
                srgb = extension(extensions, "GL_EXT_texture_sRGB");
            }
            printf("EXTENSION GL_ARB_texture_storage=%d GL_EXT_texture_sRGB=%d\n", storage, srgb);
            printf("GL_ERROR=0x%x\n", glGetError());
        }
        result("clear-current", CGLSetCurrentContext(NULL));
    }
    if (context) result("destroy-context", CGLDestroyContext(context));
    result("destroy-format", CGLDestroyPixelFormat(format));
}
int main(void) {
    setvbuf(stdout, NULL, _IONBF, 0);
    void *framework = dlopen("/System/Library/Frameworks/OpenGL.framework/OpenGL", RTLD_NOW|RTLD_LOCAL);
    printf("FRAMEWORK load=%s detail=%s\n", framework ? "OK" : "FAIL", framework ? "none" : dlerror());
    result("no-context", CGLSetCurrentContext(NULL));
    // This OS's dispatch stub can fault without a context; contain that query.
    pid_t child = fork();
    if (!child) {
        const GLubyte *without = glGetString(GL_RENDERER);
        printf("NO_CONTEXT GL_RENDERER=%s\n", without ? (const char *)without : "NULL");
        _exit(0);
    }
    if (child > 0) {
        int status = 0;
        if (waitpid(child, &status, 0) < 0) printf("NO_CONTEXT waitpid failed\n");
        else if (WIFSIGNALED(status)) printf("NO_CONTEXT child-signal=%d (contained)\n", WTERMSIG(status));
        else printf("NO_CONTEXT child-exit=%d\n", WEXITSTATUS(status));
    } else printf("NO_CONTEXT fork unavailable; query omitted\n");
    CGLRendererInfoObj info = NULL;
    GLint count = 0;
    CGLError error = CGLQueryRendererInfo(UINT32_MAX, &info, &count);
    result("query-renderers", error);
    printf("RENDERERS count=%d\n", count);
    if (!error && info) {
        for (GLint i = 0; i < count; ++i) {
            const CGLRendererProperty properties[] = {kCGLRPRendererID, kCGLRPAccelerated,
                kCGLRPOnline, kCGLRPDisplayMask, kCGLRPVideoMemoryMegabytes};
            for (unsigned p = 0; p < sizeof(properties)/sizeof(*properties); ++p) {
                GLint value = -1;
                error = CGLDescribeRenderer(info, i, properties[p], &value);
                printf("RENDERER index=%d property=%u value=%d hex=0x%x error=%d\n", i,
                       (unsigned)properties[p], value, value, error);
            }
        }
        result("destroy-renderers", CGLDestroyRendererInfo(info));
    }
    const CGLPixelFormatAttribute defaults[] = {0};
    const CGLPixelFormatAttribute legacy[] = {kCGLPFAOpenGLProfile, (CGLPixelFormatAttribute)kCGLOGLPVersion_Legacy, 0};
    const CGLPixelFormatAttribute core32[] = {kCGLPFAOpenGLProfile, (CGLPixelFormatAttribute)kCGLOGLPVersion_3_2_Core, 0};
    const CGLPixelFormatAttribute core41[] = {kCGLPFAOpenGLProfile, (CGLPixelFormatAttribute)kCGLOGLPVersion_GL4_Core, 0};
    const CGLPixelFormatAttribute accelerated[] = {kCGLPFAAccelerated, 0};
    const CGLPixelFormatAttribute offline[] = {kCGLPFAAllowOfflineRenderers, 0};
    const CGLPixelFormatAttribute accelerated41[] = {kCGLPFAAccelerated, kCGLPFAOpenGLProfile, (CGLPixelFormatAttribute)kCGLOGLPVersion_GL4_Core, 0};
    test("default", defaults);
    test("legacy", legacy);
    test("core-3.2", core32);
    test("core-4.1", core41);
    test("accelerated-only", accelerated);
    test("offline-allowed", offline);
    test("accelerated-core-4.1", accelerated41);
    printf("DONE enumeration-only; context availability is reported per CASE\n");
    return 0;
}
