// Link only to macOS frameworks. Verify both direct GL imports and CGL handles.
#import <Cocoa/Cocoa.h>
#import <OpenGL/CGLDevice.h>
#import <OpenGL/OpenGL.h>
#import <OpenGL/gl3.h>
#import <QuartzCore/QuartzCore.h>
#include <assert.h>
#include <pthread.h>

static void *worker(void *arg) {
    @autoreleasepool {
        assert(!CGLGetCurrentContext());
        assert(!CGLSetCurrentContext(arg));
        assert(strstr((const char *)glGetString(GL_RENDERER), "WineMetalGL"));
        assert(!CGLSetCurrentContext(NULL));
    }
    return NULL;
}
static void checkCGL(void) {
    CGLPixelFormatAttribute attrs[] = {kCGLPFAAccelerated, kCGLPFAOpenGLProfile,
                                       (CGLPixelFormatAttribute)kCGLOGLPVersion_GL4_Core, 0};
    CGLPixelFormatObj p;
    GLint n;
    assert(!CGLChoosePixelFormat(attrs, &p, &n) && n == 1);
    CGLContextObj a, b;
    assert(!CGLCreateContext(p, NULL, &a));
    assert(!CGLCreateContext(p, a, &b));
    CGLReleasePixelFormat(p);
    assert(CGLGetShareGroup(a) == CGLGetShareGroup(b));
    assert(!CGLSetCurrentContext(a));
    GLuint tex;
    glGenTextures(1, &tex);
    glBindTexture(GL_TEXTURE_2D, tex);
    assert(!CGLSetCurrentContext(b));
    assert(glIsTexture(tex));
    glDeleteTextures(1, &tex);
    pthread_t t;
    assert(!pthread_create(&t, NULL, worker, a));
    assert(!pthread_join(t, NULL));
    assert(CGLGetCurrentContext() == b);
    assert(!CGLSetCurrentContext(NULL));
    CGLReleaseContext(a);
    CGLReleaseContext(b);
    puts("CGL shared texture and thread-local contexts passed");
}
static GLuint shader(GLenum kind, const char *source) {
    GLuint s = glCreateShader(kind);
    glShaderSource(s, 1, &source, NULL);
    glCompileShader(s);
    GLint ok;
    glGetShaderiv(s, GL_COMPILE_STATUS, &ok);
    if (!ok) {
        char log[1024];
        glGetShaderInfoLog(s, sizeof log, NULL, log);
        puts(log);
    }
    assert(ok);
    return s;
}
static void triangle(int w, int h) {
    GLuint vao, prog = glCreateProgram();
    glGenVertexArrays(1, &vao);
    glBindVertexArray(vao);
    GLuint vs =
        shader(GL_VERTEX_SHADER,
               "#version 330 core\nvoid main(){vec2 "
               "p[3]=vec2[3](vec2(-.8,-.8),vec2(.8,-.8),vec2(0,.8));gl_Position=vec4(p[gl_VertexID],0,1);}");
    GLuint fs = shader(GL_FRAGMENT_SHADER, "#version 330 core\nout vec4 c;void main(){c=vec4(1,0,0,1);}");
    glAttachShader(prog, vs);
    glAttachShader(prog, fs);
    glLinkProgram(prog);
    GLint ok;
    glGetProgramiv(prog, GL_LINK_STATUS, &ok);
    assert(ok);
    glUseProgram(prog);
    glViewport(0, 0, w, h);
    glClearColor(0, 0, 1, 1);
    glClear(GL_COLOR_BUFFER_BIT);
    glDrawArrays(GL_TRIANGLES, 0, 3);
    unsigned center = 0, corner = 0;
    glReadPixels(w / 2, h / 2, 1, 1, GL_RGBA, GL_UNSIGNED_BYTE, &center);
    glReadPixels(1, 1, 1, 1, GL_RGBA, GL_UNSIGNED_BYTE, &corner);
    printf("%dx%d center=%08x corner=%08x\n", w, h, center, corner);
    assert(center == 0xff0000ff && corner == 0xffff0000 && !glGetError());
    glUseProgram(0);
    glDeleteProgram(prog);
    glDeleteShader(vs);
    glDeleteShader(fs);
    glDeleteVertexArrays(1, &vao);
}
int main(void) {
    @autoreleasepool {
        setbuf(stdout, NULL);
        checkCGL();
        [NSApplication sharedApplication];
        [NSApp finishLaunching];
        NSOpenGLPixelFormatAttribute attrs[] = {NSOpenGLPFAAccelerated,
                                                NSOpenGLPFADoubleBuffer,
                                                NSOpenGLPFAOpenGLProfile,
                                                NSOpenGLProfileVersion4_1Core,
                                                NSOpenGLPFADepthSize,
                                                24,
                                                0};
        NSOpenGLPixelFormat *fmt = [[NSOpenGLPixelFormat alloc] initWithAttributes:attrs];
        NSOpenGLContext *ctx = [[NSOpenGLContext alloc] initWithFormat:fmt shareContext:nil];
        assert(ctx && ctx.pixelFormat == fmt);
        NSWindow *win = [[NSWindow alloc] initWithContentRect:NSMakeRect(100, 100, 192, 128)
                                                    styleMask:NSWindowStyleMaskBorderless
                                                      backing:NSBackingStoreBuffered
                                                        defer:NO];
        [win orderFrontRegardless];
        ctx.view = win.contentView;
        [ctx makeCurrentContext];
        assert(NSOpenGLContext.currentContext == ctx && ctx.CGLContextObj == CGLGetCurrentContext());
        printf("window=%ld renderer=%s version=%s\n", (long)win.windowNumber, glGetString(GL_RENDERER),
               glGetString(GL_VERSION));
        assert(strstr((const char *)glGetString(GL_RENDERER), "WineMetalGL"));
        for (int i = 0; i < 2; i++) {
            int w = 192 + i * 48, h = 128 + i * 32;
            [win setContentSize:NSMakeSize(w, h)];
            [ctx update];
            GLint size[2];
            assert(!CGLGetParameter(ctx.CGLContextObj, kCGLCPSurfaceBackingSize, size));
            assert(size[0] == w && size[1] == h);
            triangle(w, h);
            [ctx flushBuffer];
            [CATransaction flush];
            [[NSRunLoop currentRunLoop]
                runUntilDate:[NSDate dateWithTimeIntervalSinceNow:getenv("HOLD_FRAME") ? 2 : 0.15]];
        }
        [ctx clearDrawable];
        [NSOpenGLContext clearCurrentContext];
        assert(!CGLGetCurrentContext());
        [win orderOut:nil];
        puts("Cocoa window, shader, swap and resize passed");
    }
}
