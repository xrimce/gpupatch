# CGL/OpenGL inventory — wino, 2026-12-23

## Verdict

**SOFTWARE-ONLY in both tested sessions.** Native arm64 CGL exposes one renderer,
`Apple Software Renderer`, renderer ID `0x01020400`, accelerated=0. Legacy contexts
report OpenGL 2.1; **core 3.2 and core 4.1 requests both create software OpenGL 4.1
contexts**. Accelerated requests fail with CGL error 10002. Thus "no hardware GL
context exposed" is supported; "no OpenGL at all" or "only GL 2.1" is refuted.

This is context enumeration and API/string inspection, not rendering/readback
validation, performance measurement, or proof about every driver initialization
path. No CrossOver process or x86_64 CGL slice was tested in this experiment.

## Inventory

| Component | Observation | Evidence |
|---|---|---|
| OS | macOS 27.3.1 / 26C91 | `evidence/inventory-0.log` |
| OpenGL.framework | Directory exists; `dlopen` succeeds | `evidence/inventory-1.log`, `evidence/ssh.log` |
| Paravirtual Metal | `AppleParavirtGPUMetalIOGPUFamily.bundle`, `AppleParavirtGPUIOGPUFamily.kext`, `AppleParavirtIOSurface.kext` exist; registry identifies `AppleParavirtDevice` | `evidence/driver-inventory.log`, `evidence/inventory-3.log` |
| Dedicated paravirtual GL bundle | None found by name in the searched Extensions/Frameworks directory listings | `evidence/driver-inventory.log`, `evidence/bundle-listings.log` |
| Generic Apple GL-over-Metal bundle | **`AppleMetalOpenGLRenderer.bundle` exists**, with `GLDBuiltins.bc`, `PixelConverter.metallib`, `default.metallib` | `evidence/bundle-listings.log` |
| Other GL pieces | Framework includes `GLEngine.bundle`, `GLRendererFloat.bundle`, GLVM plugin libraries | `evidence/bundle-listings.log` |
| Graphics profiler | `SPDisplaysDataType` text output empty; XML `_items` empty. No separate GL profiler data type found | `evidence/inventory-2.log`, `evidence/graphics-profiler.xml`, `evidence/profiler-types.log` |
| Mesa/EGL | No matching Homebrew Mesa/EGL/OpenGL/ANGLE formula names; no `/opt/homebrew/lib/libEGL*`, `libGL*`, `libGLES*` | `evidence/inventory-4.log`, `evidence/bundle-listings.log` |

The registry's `IOCompatibilityProperties` / `Entries` contain an
`IOGLBundleName=AppleMetalGLRenderer` and AGX-looking compatibility record. These
are **not** evidence that a live paravirtual GL renderer is registered or usable:
CGL enumeration still returns only the unaccelerated software renderer. The
generic GL-over-Metal bundle's presence is a reason not to claim all necessary
implementation is absent based solely on directory names.

No EGL/surfaceless probe was linked: the inventoried Homebrew EGL/GL libraries
are absent. Apple's `AppleMesaSEPDriver.kext` name does not establish installation
of the Mesa OpenGL/EGL userspace stack.

## Pixel format results

Identical results from SSH and **one GUI Terminal retry**, launched with
`osascript tell application "Terminal" to do script ...`:

| Class | CGL attributes | Choose / create / current | Renderer / version |
|---|---|---|---|
| Default | `{0}` | 0 / 0 / 0 | Software, 2.1 APPLE-24.0.2 |
| Legacy | `{kCGLPFAOpenGLProfile, kCGLOGLPVersion_Legacy, 0}` | 0 / 0 / 0 | Software, 2.1 APPLE-24.0.2 |
| Core 3.2 | `{kCGLPFAOpenGLProfile, kCGLOGLPVersion_3_2_Core, 0}` | 0 / 0 / 0 | Software, **4.1 APPLE-24.0.2** |
| Core 4.1 | `{kCGLPFAOpenGLProfile, kCGLOGLPVersion_GL4_Core, 0}` | 0 / 0 / 0 | Software, **4.1 APPLE-24.0.2** |
| Accelerated only | `{kCGLPFAAccelerated, 0}` | **10002**, no context | Invalid pixel format |
| Offline allowed | `{kCGLPFAAllowOfflineRenderers, 0}` | 0 / 0 / 0 | Software, 2.1 APPLE-24.0.2 |
| Accelerated core 4.1 | `{kCGLPFAAccelerated, kCGLPFAOpenGLProfile, kCGLOGLPVersion_GL4_Core, 0}` | **10002**, no context | Invalid pixel format |

Every created context: vendor `Apple Inc.`, max texture size 16384, GL error 0.
Software legacy: `GL_ARB_texture_storage=0`, `GL_EXT_texture_sRGB=1`.
Software core: `GL_ARB_texture_storage=1`, `GL_EXT_texture_sRGB=0` (absence of an
extension name is not absence of functionality promoted to the core API).

These minimal core attributes succeed. The earlier WineD3D error 10002 therefore
does not establish that *all* core contexts fail: acceleration/additional pixel
format constraints, architecture, or another application-specific difference
still need comparison against Wine's exact request.

## DYLD/runtime-patch feasibility

- Removing an accelerated-only requirement may allow a **software** core context;
  the exact minimal profile attributes above demonstrate that possibility. This
  does not accelerate WineD3D or establish its complete API requirements.
- Faking `GL_RENDERER`, the accelerated flag, renderer count, or version would
  misreport the software implementation; it would not cause GPU execution.
- A real hardware fix must make an actual GL-to-Metal renderer bind to the
  paravirtual device and submit working shaders/commands, or supply a genuine
  compatible translation implementation. The existing generic Apple bundle
  makes an initialization/selection bridge conceivable, **not demonstrated**.
- This inventory cannot determine whether missing device registration/selection
  alone blocks Apple's renderer, or its private driver/compiler assumptions are
  incompatible. No successful hardware context or execution path was found.
- Any follow-up must identify the real renderer/device initialization rejection
  and require hardware-identified context **plus render/readback and GPU evidence**;
  a forged CGL response is not a fix.

## Probe and safety

`cgl_probe.c` compiled with `-Wall -Wextra -Werror -O2 -framework OpenGL`.
`supervise.py` runs it in a clean environment with a hard 30-second deadline and
before/after recovery counters; both final SSH/GUI runs exit 0 without timeout,
`recoveryCount=0` and `lastRecoveryTime=0`. Probe exit 0 means enumeration finished,
not that an accelerated context exists. All CGLError outcomes are printed.

Initial build used an unavailable SDK enum alias; corrected to
`kCGLOGLPVersion_GL4_Core` before enumeration (`evidence/initial-build.log`). An
initial direct `glGetString(GL_RENDERER)` without a current context segfaulted
before any class tests (`evidence/pre-enumeration-ssh.log`, JSON exit -11).
The corrected probe contains this exploratory no-context query in a child:
SIGSEGV 11 is reported without aborting enumeration. Final per-class GL calls
are only made after successful context creation and binding. This was a CPU
fault, not a GPU hang/recovery; evidence is preserved, not overwritten.

Remote writes: `/Volumes/devbox/workspace/gpupatch/build/exp-gl1/` only.
Local source and copied evidence: `tests/exp-gl1/`. Source/evidence SHA-256
matches were checked locally. No shared patch, system driver, package, security
setting or Wine configuration was changed. Terminal was used only for the
explicitly requested GUI-session check.
