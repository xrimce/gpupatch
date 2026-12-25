# Mesa/Zink route investigation — 2026-12-23

## Verdict: BLOCKED as a drop-in WineD3D GL driver

Connected successfully through noninteractive work-profile SSH. The target is
macOS **27.3.1 / 26C91**, CrossOver **26.3 / 26.3.0.39832**. This is a bounded
inventory and query-only Vulkan probe, not proof that OpenGL cannot ever be
implemented. No Mesa installation, game launch, bottle modification, system
driver edit, GUI launch, GL context creation or GPU command submission occurred.

Remote artifacts: `/Volumes/devbox/workspace/gpupatch/build/exp-gl3/`.
Local source/evidence: `tests/exp-gl3/` and `tests/exp-gl3/evidence/`.

## 1. Installed software / formula inventory

| Item | Observed result |
|---|---|
| Homebrew Mesa | **Not installed**; current formula is 26.3.3. |
| Does formula include Zink? | **Yes**: macOS `-Dgallium-drivers=llvmpipe,zink`, `-Dmoltenvk-dir=...`. |
| Native macOS bottles | ARM64 golden_gate/tahoe/sequoia only in this formula; no x86_64 macOS bottle. Linux x86_64 bottle is not usable on macOS. |
| Formula dependencies | LLVM, libclc, SPIR-V translator/tools, X11/XCB libraries, MoltenVK and others. LLVM/X11 partly installed, but Mesa/MoltenVK are absent. |
| Homebrew MoltenVK | Formula 1.4.2, **not installed**. |
| Mesa GL/Zink libraries | No matching Mesa libGL/Zink/DRI files found in the inspected `/opt/homebrew/lib`, `/opt/homebrew/share/vulkan`, CrossOver bundle or relevant bottle Windows directories. `libglib` matches are unrelated. |
| XQuartz | Neither `/opt/X11` nor `/Applications/Utilities/XQuartz.app` exists. |
| Installed formula users of Mesa | `brew uses --installed mesa`: empty result. |
| CrossOver MoltenVK | Present at `.../CrossOver/lib64/libMoltenVK.dylib`, **x86_64-only Mach-O**. |
| Wine GL modules | `.../lib/wine/x86_64-unix/opengl32.so` and `winemac.so`, both x86_64. PE opengl32/wined3d DLLs exist for i386 and x86_64 Windows. |
| RE6 configuration | `CX_GRAPHICS_BACKEND="dxvk"`, `CX_LIBVULKAN="libMoltenVK.dylib"`. |

Evidence: `evidence/mesa-info.log`, `mesa-formula.log`, `mesa-files.log`,
`mesa-uses.log`, `moltenvk-info.log`, `graphics-files.log`,
`moltenvk-architecture.log`, `bottle-graphics-config.log`.

**Installation decision:** not undertaken. Even a fast ARM bottle would not load
into the x86_64 Wine process or use its x86_64 MoltenVK dylib. An x86_64 Mesa build
and suitable dependencies/frontend integration are not demonstrated to be a
less-than-ten-minute local-prefix task. Installing the ordinary ARM formula
would not resolve the Wine integration blocker.

Incidental tool side effect: the allowed formula-inspection command `brew cat
mesa` reported automatically turning Homebrew developer mode on. Its exact
warning is retained at the end of `evidence/mesa-formula.log`. No explicit brew
configuration change or attempt to undo unknown prior configuration was made.
Apart from that tool-reported automatic behavior, experiment artifacts were
confined to the assigned directories. Do not describe this as a guaranteed
zero-configuration-write Homebrew inspection.

## 2. Why a libGL environment override is insufficient

`otool -L winemac.so` shows a direct dependency on:

```
/System/Library/Frameworks/OpenGL.framework/Versions/A/OpenGL
```

The same module contains the absolute OpenGL framework path and CGL context,
pixel-format, renderer-query, pbuffer and NSOpenGL integration strings.
`opengl32.so` is Wine's Unix-side GL thunk, not an installed Mesa frontend.
See `evidence/winemac-linkage.log`, `opengl-linkage.log`, `bundle-strings-4.log`.

Mesa GLX/EGL entry points are **not** interchangeable with CGL/NSOpenGL objects,
pixel formats, view attachment, current-context management and presentation.
Setting `LIBGL_DRIVERS_PATH`, copying a Mach-O `libGL.dylib` into drive_c, or
setting `WINEDLLOVERRIDES=opengl32=n,b` does not convert one ABI into the other.
`WINEDLLOVERRIDES` selects Windows PE DLLs, not a macOS Unix library path.
The inspected installed paths yielded no ready CGL-to-Zink bridge or matching
CX_GL override. This bounded negative search is not a proof about undocumented
configuration everywhere.

No GL3.3 context probe was attempted because there is no Mesa GL provider to
link/load. Consequently there is no GL_RENDERER/GL_VERSION/extensions result.
This was a missing-library/frontend blocker, not an SSH WindowServer failure;
a GUI Terminal retry would not make the absent library appear.

## 3. Query-only MoltenVK probe and Zink feature risk

`vk_features.c` was tar-transferred, compiled with `-Wall -Wextra -Werror
-arch x86_64`, then run once under a Python 30-second timeout. It dlopens the
bundled MoltenVK directly, creates a Vulkan instance, enumerates a physical
device/features/extensions, destroys the instance, and creates **no logical
device, queue, surface or submitted command buffer**. Exit **0**. I/O Registry
before/after: recoveryCount=0, lastRecoveryTime=0.

Observed VkPhysicalDeviceFeatures:

```
geometryShader=1 tessellationShader=1 dualSrcBlend=1 logicOp=0
depthClamp=1 fillModeNonSolid=1 alphaToOne=1
```

These are advertised values only; notably the reported geometry/tessellation
values must not be replaced with assumptions about other MoltenVK versions.
VK_EXT_transform_feedback and vertex-attribute-divisor extensions are present.
The queried extension list lacks VK_KHR_maintenance5, VK_EXT_custom_border_color,
VK_EXT_provoking_vertex, VK_EXT_line_rasterization,
VK_EXT_border_color_swizzle and VK_EXT_conditional_rendering.

Mesa's current Zink requirements list logicOp and several of those absent
extensions for correct base GL behavior, plus conditional rendering for GL3.0.
Thus even an architecture-correct build has a **feature-coverage obstacle**;
Vulkan working for DXVK is not proof Zink can supply a correct GL3.3 context.
Some requirements may be emulated, lowered or handled differently by a particular
Mesa version; only actual profile checks and rendered readbacks could settle
that. Do not force MESA_GL_VERSION_OVERRIDE=3.3 as if it implements missing work.

Evidence: `evidence/moltenvk-query.log`, `zink-requirements-subset.log`,
`query-build.log`, `query-before-ioreg.log`, `query-after-ioreg.log`.

Upstream references (not a claim about the exact CrossOver fork):

- <https://docs.mesa3d.org/drivers/zink.html>: macOS Zink is experimental with
  very limited capabilities; lists GL version requirements.
- <https://docs.mesa3d.org/macos.html>: default Apple-GLX can forward to system GL;
  that is not a workaround for a guest without accelerated native GL.

## 4. Shorter alternative found: WineD3D's own Vulkan renderer

Both bundled `i386-windows/wined3d.dll` and `x86_64-windows/wined3d.dll` contain:

```
WINE_D3D_CONFIG
renderer
vulkan
Using the Vulkan renderer.
Application using < d3d10 API, defaulting to the OpenGL backend.
Using the Vulkan renderer for d3d10/11 applications.
```

The module has real Vulkan pipeline/allocator/swapchain code strings; this is
not simply a libvulkan import in a GL-only build. CrossOver backend-selection
strings also include `wined3d` (`evidence/graphics-selector-context.log:1-25`).

The likely useful **next experiment**, not executed here, is a fresh GUI-launched
D3D9 smoke workload with process-local settings:

```sh
CX_GRAPHICS_BACKEND=wined3d
WINE_D3D_CONFIG=renderer=vulkan
WINEDLLOVERRIDES='d3d9=b;wined3d=b'
```

Use the CrossOver GUI Terminal launch pattern and verify the launcher actually
passes these settings rather than the bottle's current DXVK configuration.
`WINEDLLOVERRIDES` here asks for bundled D3D9/WineD3D, not DXVK or Mesa. Keep the
existing Vulkan/MoltenVK configuration; capture `+loaddll,+d3d` diagnostics,
device creation, shader errors and a pixel readback before trying RE6.

Upstream Wine's `dlls/wined3d/wined3d_main.c` recognizes the exact environment
syntax above. The matching strings support it as a candidate for this fork,
**not proof that the bundled D3D9 path honors it or renders correctly**. The
automatic <D3D10 fallback may be bypassed by explicit selection, or further
backend limitations may stop execution. It was not safe to infer success from
strings alone. This alternative bypasses GL entirely; it does not make native
macOS OpenGL GPU-accelerated.

Source reference: <https://raw.githubusercontent.com/wine-mirror/wine/master/dlls/wined3d/wined3d_main.c>.
Exact installed-string evidence: `evidence/wined3d-backend-i386-windows.log` and
`wined3d-backend-x86_64-windows.log`.

## 5. WineD3D + Zink integration sketch (prerequisites, NOT a working launcher)

For a native macOS Zink implementation, first supply:

1. x86_64 Mesa/Zink and matching dependencies under `exp-gl3/prefix/`.
2. A real Wine display/GL frontend bridge: a private CGL-to-EGL/Zink backend,
   a custom Wine mac-driver EGL path, or an X11-capable Wine build plus a suitable
   X server/GLX integration. The present machine has no XQuartz; merely installing
   it would not automatically make accelerated indirect GLX work.
3. Compatible Vulkan driver discovery. For a loader-based build, create a real
   local ICD JSON pointing at CrossOver's x86_64 libMoltenVK.dylib. For Mesa's
   macOS `-Dmoltenvk-dir` direct-link build, select that dylib through its actual
   linkage/discovery instead; ICD variables may not be consulted at all.
4. Controlled renderer/version/extension checks, triangle+texture/depth readback,
   and version-specific Zink Vulkan-profile requirements before loading WineD3D.

Only **after** that bridge exists, its process environment could include:

```sh
ROOT=/Volumes/devbox/workspace/gpupatch/build/exp-gl3
LIBGL_ALWAYS_SOFTWARE=0
GALLIUM_DRIVER=zink
MESA_LOADER_DRIVER_OVERRIDE=zink
LIBGL_DRIVERS_PATH="$ROOT/prefix/lib/dri"
DYLD_LIBRARY_PATH="$ROOT/prefix/lib"  # dependencies only; does not replace CGL ABI
VK_ICD_FILENAMES="$ROOT/MoltenVK_icd.json"  # loader-based builds only
CX_GRAPHICS_BACKEND=wined3d
WINE_D3D_CONFIG=renderer=gl
WINEDLLOVERRIDES='d3d9=b;wined3d=b;opengl32=b'
```

Those assignments are a sketch, not executed commands; export/pass them through
the GUI-launch wrapper. `opengl32=b` is correct only for a **modified builtin
Wine GL frontend** that reaches this Mesa bridge. For an alternative Windows-PE
Mesa WGL/Zink distribution, one would need a separately built/tested, matching
PE opengl32 and Vulkan path, use native `opengl32=n,b`, and prove compatibility
with WineD3D's WGL expectations. The macOS Homebrew library is not that DLL.
Do not copy random OpenGL DLLs over the shared bottle's system32 module.

No working native-path libGL replacement or bottle-ready opengl32 is known from
this experiment. Never replace `/System/Library/Frameworks/OpenGL.framework`.

## 6. Same MoltenVK shader-binding bug? / effort and risk

The reported DXVK message, **"cannot reserve texture location 0"**, was supplied
as task context, not reproduced here. It is consistent with a translation/
resource-binding collision, not evidence that Vulkan initialization or all GL
is impossible. WineD3D GLSL -> Mesa NIR -> Zink SPIR-V uses different generated
code and descriptor assignments from DXVK, but converges on MoltenVK's SPIR-V to
Metal compiler. It **might avoid** the specific collision, or **hit the same
limitation** when a shader needs the same texture/depth usage. Neither outcome
is demonstrated. An equivalent texture/depth shader probe and then RE6's actual
shader corpus are required; a Zink triangle alone would not settle the game.

- **Current Zink route:** no quick package/env fix. Architecture, frontend/WSI,
  feature coverage and game shaders all need work; custom integration is likely
  days/weeks or longer, not a credible <10-minute install. No reliable estimate
  for full game correctness or performance can be made yet.
- **WineD3D direct Vulkan:** smallest existing-backend experiment, potentially
  minutes for an isolated smoke test once a suitable GUI probe is ready; still
  experimental for D3D9 and still shares MoltenVK. No rendering success claimed.
- **ANGLE Metal:** avoids MoltenVK's compiler path, but presents EGL/OpenGL ES,
  not a drop-in full desktop CGL/WGL implementation for WineD3D. Needs its own
  bridge/feature work. ANGLE Vulkan would retain the MoltenVK convergence risk.

Zink route: BLOCKED — no installed architecture-compatible Mesa/frontend bridge,
and the queried MoltenVK feature set leaves additional correctness gaps.
