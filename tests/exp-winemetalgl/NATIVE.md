# Native OpenGL on the paravirtual GPU

From the repository root, run `./wmgl /path/to/App.app` or pass an executable and arguments. Run `native/test.sh` to rebuild and test. Set WMGL_SDK to the absolute path of the unpacked WineMetalGL arm64 core package if it is outside ~/work-winemetalgl. Keep the package in place after building.

The launcher selects a private OpenGL.framework through DYLD_FRAMEWORK_PATH for this process and its children. The framework supplies a subset of CGL, replaces Cocoa context and format factories in-process, and forwards 1,262 GL symbols on this SDK. Normal launches are unchanged. Tested with WineMetalGL 4.9.1 on the paravirtual GPU using CGL sharing, stock GLFW, explicit NSView attachment, a visible shader triangle and resize. Automatic NSOpenGLView attachment and SDL3 subclasses failed in tests. Avoid these clients. GLU, Apple-specific extensions, hardened applications and apps depending on internal Apple context structures may fail or crash. This is experimental.

## Earlier GLFW-only launcher

Run from the repository root in a logged-in macOS desktop session with Python 3 and Xcode command line tools.

    tests/exp-winemetalgl/run-glfw.py /path/to/Client.app
    tests/exp-winemetalgl/run-glfw.py /path/to/executable [arguments ...]
    tests/exp-winemetalgl/test-glfw.sh

The launcher reads the arm64 executable's dependencies with otool and matches the GLFW library filename. It adds a temporary symlink to the WineMetalGL GLFW adapter in the child's library search path. Launch normally to use the original libraries again. It leaves the application, system frameworks and GPU family settings alone.

The default adapter directory is ~/.local/share/winemetalgl/minecraft. Set WMGL_DIR to use another absolute path. The directory needs WineMetalGL's libglfw.dylib, its matching libglfw-real.dylib, libwmglhost.dylib and libwinemetalgl.dylib. The core package alone lacks the window adapter. See [upstream's native adapter build](https://github.com/metalsharp/WineMetalGL/blob/cc5676b8ebc1062f92c34fc1b6b98c91f5d209ec/scripts/build-arm64-glue.sh).

## Compatibility

Use this for dynamically linked GLFW 3 clients that resolve GL through glfwGetProcAddress. The adapter creates a Metal layer and supplies a WineMetalGL context. Applications calling Apple's GL symbols directly, CGL or NSOpenGL need additional integration. Static GLFW and runtime-loaded libraries such as LWJGL are outside this dependency check. Use WineMetalGL Settings for Prism instances. Hardened apps can ignore the search path or reject the library. Set WMGLHOST_TRACE=1 to check context creation. A matching filename alone cannot establish compatibility.

## Measured result

On December 26, 2026, the arm64 probe failed to create a stock GLFW 3.3 core window on this VM. The launcher produced a Paravirtual device (WineMetalGL) renderer reporting 4.6.0 WineMetalGL 4.9.1 Core Profile. The hidden window test cleared to magenta and read back RGBA ff00ffff with GL error 0. It checks the renderer and pixel without gpupatch. Visible presentation and third-party game compatibility remain untested.
