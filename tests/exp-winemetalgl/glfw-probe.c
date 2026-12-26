#include <stdio.h>
#include <string.h>
// Minimal GLFW declarations so the test only needs the installed runtime.
typedef struct GLFWwindow GLFWwindow;
extern int glfwInit(void);
extern void glfwWindowHint(int,int);
extern GLFWwindow *glfwCreateWindow(int,int,const char *,void *,void *);
extern void glfwMakeContextCurrent(GLFWwindow *);
extern void *glfwGetProcAddress(const char *);
extern void glfwDestroyWindow(GLFWwindow *);
extern void glfwTerminate(void);
int main(void) {
    if (!glfwInit()) return 1;
    glfwWindowHint(0x20004,0);
    glfwWindowHint(0x22002,3);
    glfwWindowHint(0x22003,3);
    glfwWindowHint(0x22006,1);
    glfwWindowHint(0x22008,0x32001);
    GLFWwindow *w = glfwCreateWindow(64,64,"GL probe",NULL,NULL);
    if (!w) return 2;
    glfwMakeContextCurrent(w);
    const char *(*get)(unsigned) = glfwGetProcAddress("glGetString");
    if (!get) return 3;
    void (*clearColor)(float,float,float,float) = glfwGetProcAddress("glClearColor");
    void (*clear)(unsigned) = glfwGetProcAddress("glClear");
    void (*readPixels)(int,int,int,int,unsigned,unsigned,void *) = glfwGetProcAddress("glReadPixels");
    unsigned (*error)(void) = glfwGetProcAddress("glGetError");
    if (!clearColor || !clear || !readPixels || !error || !get(0x1f01) || !get(0x1f02)) return 4;
    printf("renderer=%s version=%s\n", get(0x1f01),get(0x1f02));
    unsigned char pixel[4] = {0};
    clearColor(1,0,1,1);
    clear(0x4000); // GL_COLOR_BUFFER_BIT
    readPixels(1,1,1,1,0x1908,0x1401,pixel); // GL_RGBA, GL_UNSIGNED_BYTE
    unsigned err = error();
    printf("RGBA=%02x%02x%02x%02x error=%u\n",pixel[0],pixel[1],pixel[2],pixel[3],err);
    int ok = strstr(get(0x1f01),"WineMetalGL") && !err &&
             pixel[0]==255 && pixel[1]==0 && pixel[2]==255 && pixel[3]==255;
    glfwDestroyWindow(w);
    glfwTerminate();
    return ok ? 0 : 5;
}
