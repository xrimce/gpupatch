# Minecraft on wino, December 25, 2026

**26.3 Fabric and 26.4.1 both rendered their title screens through WineMetalGL 4.9.1.** Both instances retain their tested settings. The LWJGL 2 instance remains unchanged. No Java or Prism Launcher process remained after testing. GPU recoveryCount stayed at zero before and after each run.

Evidence paths below are relative to `/Volumes/devbox/workspace/gpupatch/build/exp-cx/mc-fix/` on wino. Display 1 showed the game. Matching files ending in `2.png` capture display 2. Prism instances are under `~/Library/Application Support/PrismLauncher/instances/`. Each game's current log is `minecraft/logs/latest.log` within its instance.

## 26.3 Fabric

The archived baseline reported `Using graphics device: Apple Software Renderer (Apple Inc.)`. The initial glue attempt failed with `java.lang.UnsatisfiedLinkError: Failed to dynamically load library: /Users/runner/.local/share/winemetalgl/minecraft/libSDL3.dylib` in `fabric.before.log`. Both window libraries re-export missing sibling libraries through `@loader_path`.

I retained the instance's JVM arguments and repaired the dependencies below. At 20:42:23 UTC, `fabric.log` reported the two lines below. At 11 seconds, `fabric1.png` showed the 26.3 (Modded) title, panorama and menu. Java PID 6164 mapped the SDL3 glue, real SDL3, host and core. No GLFW mapping was needed. Java and Prism PID 6158 exited after capture.

## 26.4.1

The original config had empty JVM arguments and `preferredGraphicsBackend:"default"`. Both Vulkan tests logged `Using graphics backend Vulkan, using drivers: 1.2.350 MoltenVK 1.4.2` and `Using graphics device: Apple Paravirtual device (APPLE)`.

| Test | Java PID | Log and screenshots | Result |
|---|---|---|---|
| Default, no glue | 6265 | base.log, base1.png, late1.png | Black at 33 and 52 seconds despite atlas creation. A process sample showed SDL and MoltenVK activity. |
| Default, full glue | 6422 | glue.log, glue1.png | Black at 35 seconds. The log advanced to Loaded 1919 advancements. |
| OpenGL, full glue | 6559 | opengl.log, opengl1.png | Title, menu and panorama visible at 19 seconds. |

The black window reproduced without any JVM overrides. No specific glue argument was necessary to trigger it. The underlying Vulkan fault remains undiagnosed. The client jar's PreferredGraphicsApi class includes `opengl`. I changed only `preferredGraphicsBackend:"default"` to `preferredGraphicsBackend:"opengl"` in `26.4.1/minecraft/options.txt` between the last two runs. I kept the full Fabric JVM settings. All three test pairs exited. The final renderer lines appeared at 20:44:54 UTC.

## Evidence from both successful runs

    Using graphics backend OpenGL, using drivers: 4.6.0 WineMetalGL 4.9.1 Core Profile
    Using graphics device: Paravirtual device (WineMetalGL) (WineMetalGL)

Neither log contains UnsatisfiedLinkError. Both logs contain separate user profile and Realms authentication failures. Tests covered startup and title rendering only. Gameplay and online services remain unverified.

## Native repair and settings

Under `~/.local/share/winemetalgl/minecraft/` I installed arm64 dylibs signed locally with `codesign -f -s -`, following the checkout's `src/settings-app/Arm64Fixes.swift`.

- `libSDL3-real.dylib` came from `macos/arm64/org/lwjgl/sdl/libSDL3.dylib` in Prism's lwjgl-sdl-natives-macos-arm64-3.4.3.jar. The 3.4.3-mojang entry had identical bytes.
- Prism had no GLFW native jar. I downloaded `https://repo.maven.apache.org/maven2/org/lwjgl/lwjgl-glfw/3.4.3/lwjgl-glfw-3.4.3-natives-macos-arm64.jar` as `glfw.jar` and installed `macos/arm64/org/lwjgl/glfw/libglfw.dylib` as `libglfw-real.dylib`.

Separate Python ctypes.CDLL processes returned LOAD_OK for libSDL3.dylib, libglfw.dylib, libwmglhost.dylib and libwinemetalgl.dylib. The SDL glue's load_core in glue.m uses dladdr to find its own directory and dlopen to load the sibling core. The host supplies GL entry points. Runtime mappings and the renderer confirm that path worked.

Both instance.cfg files retained these lines after Prism exited.

    OverrideJavaArgs=true
    JvmArgs="-Dorg.lwjgl.sdl.libname=/Users/runner/.local/share/winemetalgl/minecraft/libSDL3.dylib -Dorg.lwjgl.glfw.libname=/Users/runner/.local/share/winemetalgl/minecraft/libglfw.dylib -Dorg.lwjgl.opengl.libname=/Users/runner/.local/share/winemetalgl/minecraft/libwmglhost.dylib -javaagent:/Users/runner/.local/share/winemetalgl/minecraft/wmgl-shader-os.jar"

I used launch.py to send Terminal the command `/bin/bash ~/run-mc.sh '26.3 Fabric'` or `/bin/bash ~/run-mc.sh '26.4.1'` via osascript. The launch request had a 15-second timeout. snap.py limited each display capture to six seconds. I monitored each game separately and stopped the test processes by PID after inspection. The games had no automatic runtime cutoff.

Backups are fabric.before (already had glue), vulkan.before and options.before. The earlier original configs are ../instance-26.3fabric.cfg.bak and ../instance-26.4.1.cfg.bak. To revert, close Prism and restore the original JVM fields and the previous 26.4.1 backend preference.

## 1.12.2

The existing log reports `Couldn't set pixel format` at `org.lwjgl.opengl.MacOSXPeerInfo.nChoosePixelFormat`. The instance manifest specifies LWJGL 2.9.4-nightly-20150209. Arm64Fixes.swift lines 242 and 412–415 target LWJGL 3.3 or later with GLFW or SDL3. LWJGL 2's native Mac peer bypasses those hooks. This glue cannot fix that path. No relaunch or config change. Prior captures are ../mc112-base-d1.png and ../mc112-base-d2.png.
