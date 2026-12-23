# CrossOver / D3DMetal investigation

## Outcome

Several relevant Metal features work inside `wino`, including in x86_64
processes under Rosetta. Fixed a reproducible injection-time abort by adding
the missing x86_64 dylib slice. **D3DMetal startup and RE4 Remake remain
untested.** CrossOver was deliberately not installed, and no D3DMetal runtime
was found in the inspected standard application/library locations.

The results do not establish full Direct3D 12, Metal 3, or Argument Buffers
Tier 2 conformance. These are small, checked execution samples, not a surrogate
implementation of D3DMetal.

## Confirmed execution

The original samples below passed without injection, with safe-mode injection, and with
experimental injection, in both arm64 and x86_64 processes:

| Sample | What was actually verified |
|---|---|
| Argument buffer | Encode two buffer bindings, dispatch a shader and verify all 16 results. This basic sample alone is not proof of Tier 2 completeness. |
| GPU addresses | Encode a root table pointing to two leaf GPU-address entries, select different source buffers in the shader, dispatch and verify all results. |
| SIMD operations | Reduction and XOR shuffle across one 32-lane SIMD group, with every lane checked. |
| Read/write texture | Read and update a 4×4 R32Uint texture in a compute shader; verify all 16 texels. |
| BC textures | Upload separately constructed BC1, BC3, BC5 and BC7 blocks, sample each on the GPU, verify returned color against the known block. Output starts with a sentinel, not an already-correct color. |

### Partial wins on 27.3.1 / 26C91 (2026-12-23)

These are separately verified candidate results, not completed validation of the
merged shared artifact; the full integrated rerun is pending.

| Finding | Checked evidence / integrated opt-in | Limit |
|---|---|---|
| Fragment LOD queries | arm64 and Rosetta controlled derivatives: clamped/unclamped LOD 2 at all 16 pixels, mip-2 sample 0.3. `AP7_LOD=1` fixes the false-negative getter independently of family swizzling. | Off by default, exact startup opt-in. Not every texture/sampler/stage variant. |
| CPU-encoded compute ICB | Indirect dispatch returns all four expected words `7,10,13,16`, without capability changes. | No patch needed; GPU-written ICB and indirect rendering untested. |
| x86 host Apple-family snapshot | `AP7_X86_INFO_HOST=1` plus cap1009 uses guarded, read-only HostGPUFamilies=63 to expose Apple1–9. | Build26C91/layout-specific; default off; no x86 Metal3 inference, even with AP7_METAL3=1. |

See [LOD/ICB results](tests/exp-caps/RESULTS.md) and
[private-state/x86 results](tests/exp-deviceinfo/FINDINGS.md). Mesh, RT binding,
visible function tables and deeper dynamic-library linking remain unresolved.

The GPU remained at `recoveryCount=0`, `lastRecoveryTime=0` after the final
prerequisite and existing stress matrices.

These features already worked at the original Apple5 capability level.
Advertising Apple9 was not needed to make these particular samples execute.

## Capability inventory, not execution proof

Both driver architectures report:

- Argument Buffers Tier 2 (`raw=1`; the enum is zero-based).
- Read/write texture Tier 2.
- BC texture compression, shader barycentrics, pull-model interpolation,
  raster-order groups, 32-bit float filtering and 32-bit MSAA.
- Maximum argument-buffer sampler count: 96.
- Texture LOD queries: **not advertised by the baseline getter**, despite the
  fragment execution subset above; opt-in reporting is now available.
- Dynamic libraries, render dynamic libraries, function pointers and ray tracing:
  **not advertised**, with no integrated getter overrides.

The barycentric, interpolation, raster-order and MSAA reports were not separately
execution-tested. The BC and read/write tests exercise selected formats only.
The nested pointer-table sample is not an exhaustive bindless-resource test.

Native experimental mode changes the family labels and
`supportsRaytracingFromRender` cache response. The separate `AP7_LOD=1` opt-in
also changes the LOD getter based on selected execution evidence; it does not
change the other unsupported getters or raise resource limits.

Apple documents Argument Buffers Tier 2 as a requirement for libraries produced
by Metal shader converter. That makes these tests relevant, but it is **not**
an exhaustive contract for every D3DMetal version or game:

- [Metal shader converter requirements](https://developer.apple.com/metal/shader-converter/)
- [CrossOver graphics backend settings](https://support.codeweavers.com/en_US/advanced-settings-in-crossover-mac-26)

## Rosetta loader fault and fix

Before this follow-up, injecting `build/libapple7fix.dylib` into the x86_64
Metal smoke test terminated at the loader with exit 134:

```text
fat file, but missing compatible architecture (have 'arm64,arm64e', need 'x86_64')
```

The dylib now contains x86_64, arm64 and arm64e slices. Compilation treats
warnings as errors, verifies the ad-hoc signature and checks all three slices.
The earlier isolated runtime test suite passed 38 checks separately on arm64 and
x86_64; the expanded merged suite awaits rerun. Family-method ABI validation uses the architecture's `BOOL`
encoding (`B` on arm64, `c` on x86_64), and new overrides retain the original
method encoding.

The actual guest x86 driver has `supportsFamily:` but **does not implement
`hostSupportsFamily:`**. By default the injected library logs the missing
predicate and skips family installation; LOD can still install independently.
The formerly aborting x86 compute test ran to completion with injection.
The new exact `AP7_X86_INFO_HOST=1` opt-in uses a validated startup snapshot only
when that method is absent; it never bypasses a present method's ABI rejection.
With cap1009 the measured mask allows Apple1–9, but Metal3 stays NO. Unknown OS
builds, layouts, undefined/invalid fields or disagreeing devices reject the
fallback. Snapshot caching does not follow later device/state changes.

This fixes the architecture-related injection abort, not every compatibility
check a Windows graphics backend might perform. D3DMetal's actual process and
backend architecture still need to be observed when it is available.

## Reproduce

On the Mac:

```sh
cd /Volumes/devbox/workspace/gpupatch
bash ./build.sh
bash ./tests/d3dmetal_validate.sh
bash ./tests/validate.sh
```

The historical prerequisite matrix ran six cases in each of three configurations
on two architectures: 36 successful invocations, including 48 small GPU
submissions with checked readbacks. The expanded merged suite was rerun on
26C91 and passed: 112 cases (8 per mode; arm64 modes baseline/safe/experimental/
lod-off/lod-on/lod-experimental, x86_64 additionally x86-info-off/on), evidence
in `build/d3dmetal.GypQrb` (`results.tsv`, 112 PASS rows). With
`AP7_X86_INFO_HOST=1` + cap 1009, Rosetta reports Apple9 YES / Metal3 NO
(validated snapshot `mask=63 clamped=1009`); without it, Apple5 only.
Rosetta cases are only launched if the Rosetta package is already installed.
Nothing in these scripts installs it.

The historical 31-invocation integration matrix passed again after the loader change,
including the three stress runs totaling 393,216 fill commands. Mesh drawing
remains explicitly skipped due to the previously established missing encoder;
this is not represented as a successful mesh-render test.

Future GPU validation must use isolated bounded processes and compare explicit
command-buffer errors/readbacks as well as I/O Registry snapshots. A mesh
pipeline with a classic draw returned `kIOGPUCommandBufferCallbackErrorHang`
despite `recoveryCount=0`; zero counters alone do not prove hang-free execution
([mesh evidence](tests/exp-mesh/REPORT.md)).

Evidence on the Mac:

- `build/d3dmetal.f7lEpp/`: final prerequisite logs and `results.tsv`.
- `build/validation.Vek8oE/`: repeated existing integration matrix.
- `build/rosetta-injected-before.log`: original loader abort.
- `build/rosetta-injected-after.log`, `build/rosetta-patch-after.log`: completed
  x86 compute test and fail-closed installation decision.
- `build/d3dmetal-initial/`: initial inventory and execution samples.

A local copy is saved in `build/wino-d3dmetal-validation.tar.gz` in the Linux
working copy. Observations came from normal shell tools and runtime probes;
no native decompilation is claimed.

## Next acceptance gate

When CrossOver or the evaluation runtime is available, run its actual D3DMetal
device initialization, then a minimal Direct3D 12 render/readback workload,
then RE4 with ray tracing disabled initially. Capture the failing API and shader
errors before changing capabilities. A missing mesh encoder alone does not
establish whether RE4's rendering path will work.

No CrossOver trial, game, or additional package was installed. No OS driver,
security setting, application launcher, persistent injection setting, or
existing `cleanpro`/`RobloxPatched` file was changed. Source and rebuilt artifacts
remain in this repository; no changes were pushed.
