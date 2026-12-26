# gpupatch — Apple Paravirtual GPU family patch (Apple7–9 / Metal3)

Runtime (DYLD-insert) patch for `AppleParavirtDevice` on macOS Apple
Virtualization VMs. The guest-visible Metal device is clamped to
`MTLGPUFamilyApple5` even when the host is newer. This patch can expose
host-supported families through `-[MTLDevice supportsFamily:]` without
modifying any system binary.

For CrossOver/D3DMetal investigation, see [D3DMETAL.md](D3DMETAL.md).

For native arm64 OpenGL apps on the VM, see the [WineMetalGL launcher and rendering test](tests/exp-winemetalgl/NATIVE.md).

**Default changed to Apple5 for stability.** Newer families require explicit
`AP7_MAX_FAMILY=1009`. A host-supported feature is not necessarily implemented
by the guest driver. This is a capability-query patch, not a complete GPU
driver upgrade. See [VALIDATION.md](VALIDATION.md) for the measured limits.

## What was found

- Initial VM matrix: macOS 27.3 (26C62), `VirtualMac2,1`, `Apple M4 Pro (Virtual)`.
  Current target is 27.3.1 (26C91); the merged matrix passed there (see
  [VALIDATION.md](VALIDATION.md)). Opt-in wins: `AP7_LOD=1` (fragment LOD
  queries) and, on x86_64/Rosetta only, `AP7_X86_INFO_HOST=1` (Apple-family
  labels from the validated `_deviceInfo` mask; Metal3 stays NO).
- Device: `Apple Paravirtual device`, driver
  `AppleParavirtGPUMetalIOGPUFamily` 71.3.5 / kernel
  `com.apple.driver.AppleParavirtGPUIOGPUFamily` 15.0.0
- Guest `supportsFamily:`: Apple1–5 only; Apple6–11 and Metal3/4 = NO
- Host (`-[AppleParavirtDevice hostSupportsFamily:]`): Apple1–9 and
  Metal3 = YES; Apple10/11, Metal4 = NO
- `deviceInfo` struct: `HostGPUFamilyClamped = 1009` (Apple9),
  `HostGPUFamilies = 63` (families 5,6,7,8,9,9b), `GpuCoreCount = 20`,
  `SupportFlags2023 = 7` (guest-advertised `SupportsApple5` cap)

## Files

| File | Purpose |
|---|---|
| `apple7fix.m` | Class-local `supportsFamily:` override, host-checked and capped at `AP7_MAX_FAMILY` (default 1005). Non-Apple/Metal queries preserve the original implementation. |
| `build.sh` | macOS build, universal arm64/arm64e/x86_64 dylib, ad-hoc signing/verification, isolated regression gate. Writes to `build/`, not the tracked historical binaries. |
| `apple7test.m` / `apple7test` | Family query + language-version + compute dispatch/readback test |
| `metal3render_test.m` | Classic triangle readback, corrected mesh shader/pipeline/readback probe, ray-tracing capability/allocation probe. Skips the known unimplemented mesh encoder path. |
| `tests/` | Isolated runtime regression tests, private-helper membership checks, fixed-workload GPU stress and configuration/startup matrix. |
| `tests/d3dmetal_probe.m` | Native/Rosetta Metal prerequisite samples: argument buffers, GPU pointer tables, SIMD operations, R32Uint read/write textures and BC1/3/5/7 sampling. Does not run D3DMetal. |
| `tests/capability_exec_probe.m` / `tests/icb_probe.m` | Checked fragment LOD-query and CPU-encoded compute ICB subsets; not full feature conformance. |
| `apple7.log` | Sample patch install log |
| `probes/` | Historical exploratory probes; their mesh syntax/conclusions are superseded by `metal3render_test.m`. |

## Build

```sh
bash ./build.sh
bash ./tests/validate.sh  # integration matrix; requires AppleParavirtDevice
bash ./tests/d3dmetal_validate.sh  # also checks x86_64 if Rosetta is installed
```

Use the rebuilt files under `build/`. The root-level tracked executables and
dylib are historical artifacts and do **not** include these fixes.

## Run

```sh
# baseline
./build/apple7test
./build/metal3render_test

# safe default: retains Apple5, does not advertise Metal3/4
DYLD_INSERT_LIBRARIES="$PWD/build/libapple7fix.dylib" \
  AP7_LOG="$PWD/build/patch.log" ./build/apple7test

# experimental: reports newer families, NOT full feature implementation
DYLD_INSERT_LIBRARIES="$PWD/build/libapple7fix.dylib" \
  AP7_LOG="$PWD/build/patch.log" AP7_MAX_FAMILY=1009 AP7_METAL3=1 \
  ./build/metal3render_test
```

Env knobs: `AP7_MAX_FAMILY` (1001–1011, default 1005; invalid values also use
1005), `AP7_METAL3=1`, `AP7_FAMILYNAME=1` (reports the highest host-supported
Apple family within the configured cap), `AP7_DEBUG=1`, `AP7_LOG=<path>`.
New opt-ins (both **off by default**, exact string `1` only):

- `AP7_LOD=1`: advertise `supportsQueryTextureLOD`. Fragment queries with controlled
  derivatives passed checked pixel readbacks on arm64 and Rosetta; other texture
  types, sampler states and stages are not exhaustively validated. This is a
  startup override: unset it in a **new process** to restore original reporting.
- `AP7_X86_INFO_HOST=1`: when the x86 host predicate is missing, use a read-only
  host-family snapshot guarded to build **26C91** and its measured private layout.
  Add `AP7_MAX_FAMILY=1009` to expose observed Apple1–9. The default cap remains
  1005, and x86 **Metal3 remains NO**, even with `AP7_METAL3=1`.

`AP7_REQUIRE_MESH=1` makes the render test fail rather than accept a mesh skip.

## Verified results

- Experimental cap 1009: Apple6–9 = YES, Apple10/11 = NO, Metal4 = NO,
  Metal3 = YES with `AP7_METAL3=1`. Safe default: Apple1–5 only.
- Compute pipeline dispatch + readback: PASS baseline, safe and experimental
- Classic triangle render to offscreen texture: PASS patched,
  center pixel BGRA(77,229,26,255), identical to baseline
- Shader language versions 2.3–4.0 and `bfloat` compile even unpatched
  (compiler was never the bottleneck; the cap is the query layer)
- Mesh: the classic API **exists** as `MTLMeshRenderPipelineDescriptor`.
  Correct MSL compiles and pipeline creation succeeds, but the paravirtual
  render encoder inherits an unimplemented base draw method. Calling it caused
  recursive stack overflow in both baseline and experimental runs. The fixed
  probe detects and skips this path before calling it.
- Ray tracing: `supportsRaytracing=NO` in both modes. Allocation alone is not
  execution proof, and `supportsRaytracingFromRender` can change as a cache
  side effect of advertising newer families.
- Historical matrix (before these new opt-ins): 31 successful test invocations, including 10 fresh starts;
  38 isolated regression checks; 393,216 blit fills across three GPU stress
  runs with complete readbacks. Final GPU `recoveryCount=0`.
- Separate 26C91 candidates verify the fragment LOD subset (getter NO by default,
  YES with opt-in) and CPU-encoded compute ICB output `7,10,13,16`; ICB needs no
  patch. See [LOD/ICB evidence](tests/exp-caps/RESULTS.md) and
  [x86 snapshot evidence](tests/exp-deviceinfo/FINDINGS.md). These candidate
  results are not a completed validation of the merged artifact.

## Limits

- Per-process injection only; hardened/platform binaries may strip
  `DYLD_INSERT_LIBRARIES`
- The x86_64 slice prevents Rosetta injection failures. This guest's x86 driver
  lacks `hostSupportsFamily:`; family queries stay unmodified unless the guarded
  `AP7_X86_INFO_HOST=1` fallback succeeds. LOD installs independently. The snapshot
  requires all enumerated exact-class devices to agree and does not track future
  hotplug/state changes. It neither creates an x86 Metal3 predicate nor implements
  newer features.
- Experimental mode changes cached capabilities during device initialization;
  `supportsFeatureSet:` expands 0–16 → 0–18 on this guest. Do not equate this
  with implementation of every feature in those families.
- The private `supportsFamily:withFamilyArray:count:` method checks membership,
  not supported capabilities. It is deliberately no longer overridden.
- Private IOGPU checks reading `_deviceInfo` directly still see the
  Apple5-era guest struct
- GPU health needs command-status/error and readback checks, not counters alone:
  a mesh-pipeline/classic-draw experiment returned an explicit GPU Hang Error
  while `recoveryCount` stayed zero. Do not use that path as a mesh fallback.

The separate originals in `/Volumes/devbox/workspace/cleanpro/` are unchanged.
This work lives in `/Volumes/devbox/workspace/gpupatch/` on the Mac.
No application launcher, system binary, OS security setting, or persistent
injection configuration was changed. Run without `DYLD_INSERT_LIBRARIES` to
disable this process-local patch.
