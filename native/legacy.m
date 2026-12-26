#import <Cocoa/Cocoa.h>
#import <OpenGL/gl.h>
#include <assert.h>

int main(void) {
    @autoreleasepool {
        setbuf(stdout, NULL);
        [NSApplication sharedApplication];
        [NSApp finishLaunching];
        NSOpenGLPixelFormatAttribute attrs[] = {NSOpenGLPFADoubleBuffer, 0};
        NSOpenGLPixelFormat *fmt = [[NSOpenGLPixelFormat alloc] initWithAttributes:attrs];
        NSRect frame = NSMakeRect(0, 0, 128, 128);
        NSWindow *win = [[NSWindow alloc] initWithContentRect:frame
                                                    styleMask:NSWindowStyleMaskBorderless
                                                      backing:NSBackingStoreBuffered
                                                        defer:NO];
        NSView *v = [[NSView alloc] initWithFrame:frame];
        win.contentView = v;
        [win orderFrontRegardless];
        NSOpenGLContext *ctx = [[NSOpenGLContext alloc] initWithFormat:fmt shareContext:nil];
        ctx.view = v;
        [ctx makeCurrentContext];
        printf("legacy renderer=%s version=%s\n", glGetString(GL_RENDERER), glGetString(GL_VERSION));
        assert(ctx && ctx.view == v && strstr((const char *)glGetString(GL_RENDERER), "WineMetalGL"));
        glViewport(0, 0, 128, 128);
        glClearColor(0, 0, 1, 1);
        glClear(GL_COLOR_BUFFER_BIT);
        glBegin(GL_TRIANGLES);
        glColor3f(1, 0, 0);
        glVertex2f(-1, -1);
        glVertex2f(1, -1);
        glVertex2f(0, 1);
        glEnd();
        unsigned pixel = 0;
        glReadPixels(64, 64, 1, 1, GL_RGBA, GL_UNSIGNED_BYTE, &pixel);
        printf("legacy center=%08x\n", pixel);
        assert(pixel == 0xff0000ff && !glGetError());
        [ctx flushBuffer];
        [[NSRunLoop currentRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.15]];
        [NSOpenGLContext clearCurrentContext];
        [win orderOut:nil];
    }
}
