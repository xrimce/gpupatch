# gpupatch — Apple Paravirtual GPU family patch (Apple7–9 / Metal3)

Runtime (DYLD-insert) patch for `AppleParavirtDevice` on macOS Apple
Virtualization VMs. The guest-visible Metal device is clamped to
`MTLGPUFamilyApple5` even when the host is newer. This patch exposes the
host-supported families through `-[MTLDevice supportsFamily:]` without
modifying any system binary.

## What was found

- VM: macOS 27.3 (26C62), `VirtualMac2,1`, `Apple M4 Pro (Virtual)`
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
| `apple7fix.m` | Patch source. Constructor dlopens the driver bundle and adds a `supportsFamily:` override on `AppleParavirtDevice` (real IMP lives in `_MTLDevice`). Authoritative predicate backed by `hostSupportsFamily:`, capped at `AP7_MAX_FAMILY` (default 1009). |
| `libapple7fix.dylib` | Built patch (arm64, adhoc-signed) |
| `apple7test.m` / `apple7test` | Family query + language-version + compute dispatch/readback test |
| `metal3render_test.m` / `metal3render_test` | Offscreen triangle render + readback, mesh-compile probe, ray-tracing accel-structure probe |
| `apple7.log` | Sample patch install log |
| `probes/` | Exploratory probes (`meshcompile.m`, `meshprobe.m`, `mesh.metal`) used during analysis |

## Build

```sh
clang -dynamiclib -fobjc-arc -framework Foundation -framework Metal -O2 \
  -o libapple7fix.dylib apple7fix.m

clang -fobjc-arc -framework Foundation -framework Metal -O2 \
  -o apple7test apple7test.m
clang -fobjc-arc -framework Foundation -framework Metal -O2 \
  -o metal3render_test metal3render_test.m
```

## Run

```sh
# baseline
./apple7test
./metal3render_test

# patched (Apple7–9; add AP7_METAL3=1 for Metal3)
DYLD_INSERT_LIBRARIES=$PWD/libapple7fix.dylib AP7_LOG=$PWD/apple7.log ./apple7test
DYLD_INSERT_LIBRARIES=$PWD/libapple7fix.dylib AP7_LOG=$PWD/apple7.log AP7_METAL3=1 ./metal3render_test
```

Env knobs: `AP7_MAX_FAMILY` (1001–1011, default 1009), `AP7_METAL3=1`,
`AP7_FAMILYNAME=1` (patches `familyName` to `@"Apple9"`), `AP7_DEBUG=1`,
`AP7_LOG=<path>`.

## Verified results

- Patched: Apple6–9 = YES, Apple10/11 = NO, Metal4 = NO,
  Metal3 = YES with `AP7_METAL3=1`
- Compute pipeline dispatch + readback: PASS patched
- Classic triangle render to offscreen texture: PASS patched,
  center pixel BGRA(77,229,26,255), identical to baseline
- Shader language versions 2.3–4.0 and `bfloat` compile even unpatched
  (compiler was never the bottleneck; the cap is the query layer)
- Mesh shading: NOT reachable via classic API on macOS 27
  (`MTLMeshPipelineDescriptor` removed at runtime; mesh moved to the
  MTL4 API). Mesh compile fails identically baseline/patched with
  `unknown attribute 'mesh_out'` — graceful `NSError`, no crash,
  GPU `recoveryCount=0`

## Limits

- Per-process injection only; hardened/platform binaries may strip
  `DYLD_INSERT_LIBRARIES`
- `supportsFeatureSet:` expands 0–16 → 0–18 as an init-time side effect
- Private IOGPU checks reading `_deviceInfo` directly still see the
  Apple5-era guest struct

Originals also live in `/Volumes/devbox/workspace/cleanpro/`
(`apple7fix.m`, `apple7test.m`, `metal3render_test.m`, `libapple7fix.dylib`),
modeled on the earlier `paravirtfix.m` swizzle pattern.
