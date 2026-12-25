// ANGLE-only, CGL-free context creation; checked offscreen GLES rendering.
// Link against the isolated official Chromium libEGL/libGLESv2 pair.
#include <EGL/egl.h>
#include <EGL/eglext.h>
#include <EGL/eglext_angle.h>
#include <GLES3/gl3.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static int fail_egl(const char *where) {
    fprintf(stderr, "FAIL %s EGL error=0x%04x\n", where, eglGetError());
    return 1;
}

static GLuint shader(GLenum type, const char *text) {
    GLuint s = glCreateShader(type);
    glShaderSource(s, 1, &text, NULL);
    glCompileShader(s);
    GLint ok = 0;
    glGetShaderiv(s, GL_COMPILE_STATUS, &ok);
    if (!ok) {
        char log[8192] = {0};
        glGetShaderInfoLog(s, sizeof(log), NULL, log);
        fprintf(stderr, "FAIL shader: %s\n", log);
        glDeleteShader(s);
        return 0;
    }
    return s;
}

int main(int argc, char **argv) {
    setvbuf(stdout, NULL, _IONBF, 0);
    int es = argc >= 2 ? atoi(argv[1]) : 3;
    int surfaceless = argc == 3 && !strcmp(argv[2], "surfaceless");
    if (es != 2 && es != 3) return 64;
    printf("EGL client extensions: %s\n", eglQueryString(EGL_NO_DISPLAY, EGL_EXTENSIONS));
    PFNEGLGETPLATFORMDISPLAYEXTPROC platform =
        (PFNEGLGETPLATFORMDISPLAYEXTPROC)eglGetProcAddress("eglGetPlatformDisplayEXT");
    if (!platform) return fail_egl("eglGetPlatformDisplayEXT missing");
    const EGLint displayAttrs[] = {
        EGL_PLATFORM_ANGLE_TYPE_ANGLE, EGL_PLATFORM_ANGLE_TYPE_METAL_ANGLE,
        EGL_NONE
    };
    EGLDisplay display = platform(EGL_PLATFORM_ANGLE_ANGLE, NULL, displayAttrs);
    if (display == EGL_NO_DISPLAY) return fail_egl("Metal eglGetPlatformDisplayEXT");
    EGLint major = 0, minor = 0;
    if (!eglInitialize(display, &major, &minor)) return fail_egl("Metal eglInitialize");
    printf("EGL initialized=%d.%d vendor=%s version=%s APIs=%s\n", major, minor,
           eglQueryString(display, EGL_VENDOR), eglQueryString(display, EGL_VERSION),
           eglQueryString(display, EGL_CLIENT_APIS));
    printf("EGL display extensions: %s\n", eglQueryString(display, EGL_EXTENSIONS));
    EGLBoolean desktop = eglBindAPI(EGL_OPENGL_API);
    EGLint desktopError = eglGetError();
    printf("DESKTOP_GL bindAPI=%u error=0x%04x (not supplied by this GLES backend)\n", desktop, desktopError);
    if (!eglBindAPI(EGL_OPENGL_ES_API)) return fail_egl("eglBindAPI GLES");
    const EGLint configAttrs[] = {
        EGL_SURFACE_TYPE, EGL_PBUFFER_BIT,
        EGL_RENDERABLE_TYPE, es == 3 ? EGL_OPENGL_ES3_BIT_KHR : EGL_OPENGL_ES2_BIT,
        EGL_RED_SIZE, 8, EGL_GREEN_SIZE, 8, EGL_BLUE_SIZE, 8, EGL_ALPHA_SIZE, 8,
        EGL_NONE
    };
    EGLConfig config = NULL;
    EGLint count = 0;
    if (!eglChooseConfig(display, configAttrs, &config, 1, &count) || count != 1)
        return fail_egl("eglChooseConfig RGBA8 pbuffer");
    const EGLint contextAttrs[] = {EGL_CONTEXT_CLIENT_VERSION, es, EGL_NONE};
    EGLContext context = eglCreateContext(display, config, EGL_NO_CONTEXT, contextAttrs);
    if (context == EGL_NO_CONTEXT) return fail_egl("eglCreateContext GLES");
    const EGLint surfaceAttrs[] = {EGL_WIDTH, 16, EGL_HEIGHT, 16, EGL_NONE};
    EGLSurface surface = surfaceless ? EGL_NO_SURFACE : eglCreatePbufferSurface(display, config, surfaceAttrs);
    if (!surfaceless && surface == EGL_NO_SURFACE) return fail_egl("eglCreatePbufferSurface");
    if (!eglMakeCurrent(display, surface, surface, context)) return fail_egl("eglMakeCurrent");
    printf("DRAWABLE=%s\n", surfaceless ? "EGL_KHR_surfaceless_context + texture FBO" : "native-window-free EGL pbuffer");
    const char *renderer = (const char *)glGetString(GL_RENDERER);
    const char *version = (const char *)glGetString(GL_VERSION);
    printf("GL_RENDERER=%s\nGL_VERSION=%s\nGL_VENDOR=%s\nGLSL=%s\n", renderer, version,
           glGetString(GL_VENDOR), glGetString(GL_SHADING_LANGUAGE_VERSION));
    printf("GL_EXTENSIONS=%s\n", glGetString(GL_EXTENSIONS));
    if (!renderer || !strstr(renderer, "Metal") || !version || !strstr(version, "OpenGL ES")) {
        fprintf(stderr, "FAIL not an ANGLE Metal GLES context\n");
        return 2;
    }
    const char *vs3 = "#version 300 es\nvoid main(){vec2 p[3]=vec2[3](vec2(-1.,-1.),vec2(3.,-1.),vec2(-1.,3.));gl_Position=vec4(p[gl_VertexID],0.,1.);}";
    const char *fs3 = "#version 300 es\nprecision highp float;out vec4 color;void main(){color=vec4(1.,0.,0.,1.);}";
    const char *vs2 = "attribute vec2 position;void main(){gl_Position=vec4(position,0.,1.);}";
    const char *fs2 = "precision highp float;void main(){gl_FragColor=vec4(1.,0.,0.,1.);}";
    GLuint vs = shader(GL_VERTEX_SHADER, es == 3 ? vs3 : vs2);
    GLuint fs = shader(GL_FRAGMENT_SHADER, es == 3 ? fs3 : fs2);
    if (!vs || !fs) return 3;
    GLuint program = glCreateProgram();
    glAttachShader(program, vs); glAttachShader(program, fs); glLinkProgram(program);
    GLint linked = 0;
    glGetProgramiv(program, GL_LINK_STATUS, &linked);
    if (!linked) {
        char log[8192] = {0}; glGetProgramInfoLog(program, sizeof(log), NULL, log);
        fprintf(stderr, "FAIL program link: %s\n", log); return 4;
    }
    glUseProgram(program);
    GLuint texture = 0, framebuffer = 0;
    if (surfaceless) {
        glGenTextures(1, &texture); glBindTexture(GL_TEXTURE_2D, texture);
        glTexImage2D(GL_TEXTURE_2D, 0, GL_RGBA, 16, 16, 0, GL_RGBA, GL_UNSIGNED_BYTE, NULL);
        glGenFramebuffers(1, &framebuffer); glBindFramebuffer(GL_FRAMEBUFFER, framebuffer);
        glFramebufferTexture2D(GL_FRAMEBUFFER, GL_COLOR_ATTACHMENT0, GL_TEXTURE_2D, texture, 0);
        if (glCheckFramebufferStatus(GL_FRAMEBUFFER) != GL_FRAMEBUFFER_COMPLETE) {
            fprintf(stderr, "FAIL surfaceless framebuffer incomplete\n"); return 6;
        }
    }
    GLuint vao = 0, buffer = 0;
    if (es == 3) { glGenVertexArrays(1, &vao); glBindVertexArray(vao); }
    else {
        const GLfloat verts[] = {-1,-1,3,-1,-1,3};
        GLint loc = glGetAttribLocation(program, "position");
        glGenBuffers(1, &buffer); glBindBuffer(GL_ARRAY_BUFFER, buffer);
        glBufferData(GL_ARRAY_BUFFER, sizeof(verts), verts, GL_STATIC_DRAW);
        glVertexAttribPointer((GLuint)loc, 2, GL_FLOAT, GL_FALSE, 0, NULL);
        glEnableVertexAttribArray((GLuint)loc);
    }
    glViewport(0, 0, 16, 16); glClearColor(0, 0, 1, 1); glClear(GL_COLOR_BUFFER_BIT);
    unsigned char before[4] = {0};
    glReadPixels(8, 8, 1, 1, GL_RGBA, GL_UNSIGNED_BYTE, before);
    glDrawArrays(GL_TRIANGLES, 0, 3);
    unsigned char pixel[4] = {17,34,51,68};
    glReadPixels(8, 8, 1, 1, GL_RGBA, GL_UNSIGNED_BYTE, pixel);
    GLenum error = glGetError();
    int ok = before[0] == 0 && before[1] == 0 && before[2] == 255 && before[3] == 255 &&
             pixel[0] == 255 && pixel[1] == 0 && pixel[2] == 0 && pixel[3] == 255 && error == GL_NO_ERROR;
    printf("GLES%d DRAW %s before=%u,%u,%u,%u after=%u,%u,%u,%u glError=0x%x\n", es,
           ok ? "PASS" : "FAIL", before[0],before[1],before[2],before[3],
           pixel[0],pixel[1],pixel[2],pixel[3],error);
    if (buffer) glDeleteBuffers(1, &buffer);
    if (vao) glDeleteVertexArrays(1, &vao);
    if (framebuffer) glDeleteFramebuffers(1, &framebuffer);
    if (texture) glDeleteTextures(1, &texture);
    glDeleteProgram(program); glDeleteShader(vs); glDeleteShader(fs);
    eglMakeCurrent(display, EGL_NO_SURFACE, EGL_NO_SURFACE, EGL_NO_CONTEXT);
    if (surface != EGL_NO_SURFACE) eglDestroySurface(display, surface);
    eglDestroyContext(display, context); eglTerminate(display);
    return ok ? 0 : 5;
}
