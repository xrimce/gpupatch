# Stability investigation — 2026-12-22

Follow-up: [D3DMETAL.md](D3DMETAL.md) records the Rosetta loader fix,
three-architecture build and standalone D3DMetal-related prerequisite samples.

## Current integration status — 2026-12-23

The live guest is now **macOS 27.3.1 / 26C91**. The original 27.3/26C62 matrix
below is **historical**. The integrated three-slice dylib and expanded matrices
were rerun on 26C91 after integration and **passed**: `build.sh` (57 default
regression checks, 21 + 21 LOD-mode checks, 10,172 x86-mask checks), 45
invocations in `tests/validate.sh` (`build/validation.bhrQKm`), 112 cases in
`tests/d3dmetal_validate.sh` (`build/d3dmetal.GypQrb`, incl. x86-info-off/on:
on = Apple9 YES / Metal3 NO), strict mesh still exits 77, no GPU hang errors in
either evidence dir, final `recoveryCount=0`.

Integrated partial wins:

- Exact startup `AP7_LOD=1`, default off: class-local, architecture-BOOL-ABI-checked
  `supportsQueryTextureLOD` override independent of family installation. Separate
  candidates passed selected fragment pixel checks on native ARM and Rosetta;
  this does not prove every texture/sampler/stage variant.
- Exact `AP7_X86_INFO_HOST=1`, default off: x86-only fallback when the native host
  predicate is absent. Read-only 26C91/class/instance-size/layout/field guards,
  agreeing-device snapshot and atomic publication fail closed. Cap1009 can expose
  observed Apple1–9, never Metal3 from those bits; default cap remains 1005.
- CPU-encoded compute ICB already executes; permanent probes verify sentinel
  initialization and all four expected words. No ICB swizzle was added.

Candidate evidence: [LOD/ICB](tests/exp-caps/RESULTS.md) and
[x86 private-state](tests/exp-deviceinfo/FINDINGS.md). Integrated regression source
retains the original 38 checks plus 19 helper checks (57 total by source count),
with 21 checks each in fresh-process `--lod` and `--lod-owned` modes. These
source counts are not execution results.

Pending 26C91 gates: `build.sh` (including arm64e/signing), native and Rosetta
`patch_regression` plus `--lod`/`--lod-owned`, `x86_mask_test`, `validate.sh`,
`d3dmetal_validate.sh` LOD/ICB and x86 off/on rows, strict mesh exit 77, and
baseline/safe/experimental stress readbacks. See
[integration checklist](tests/exp-integrate/INTEGRATION.md) for supervision rules;
its earlier speculative cache design is superseded by the verified candidate's
startup snapshot, not a per-device associated-object redesign.

For GPU runs, coordinate with ongoing probes and use isolated processes with
30-second Python timeouts and before/after I/O Registry checks. Stop on explicit
command errors, bad readbacks, timeout or recovery changes. **Counters zero do
not prove absence of a GPU hang:** the mesh-pipeline/classic-draw experiment
returned `kIOGPUCommandBufferCallbackErrorHang` with both pixels unchanged and
`recoveryCount=0` ([evidence](tests/exp-mesh/REPORT.md), lines 39–51). Do not rerun that
failed workaround or mistake mesh skip status for a rendering pass.

## Historical target (26C62)

- Mac devbox `wino`: macOS 27.3 (26C62), arm64, VirtualMac2,1.
- Apple Paravirtual GPU driver 71.3.5; loaded arm64e UUID
  `64190201-3F5A-3A85-A568-B55D93E65721`.
- Working copy: `/Volumes/devbox/workspace/gpupatch`.
- Original repository commit: `9014a67295a6947749fa1d00092380a6b06104f0`.

## Observed faults and fixes

### Incorrect private helper override

The original patch treated `supportsFamily:withFamilyArray:count:` as an
"any supported family" query. Direct comparison with the inherited method
showed 33 disagreements across 42 argument combinations. The actual helper
tests whether the requested value occurs in the array, including when that
value is not supported by the GPU. Removed the override entirely. The same
matrix now has zero disagreements and verifies membership explicitly.

### Superclass-wide optional family-name swizzle

The original `familyName` hook used `method_setImplementation` on a potentially
inherited `Method`, affecting unrelated subclasses. The hook now installs on
the target class only and reports the highest family both within the cap and
supported by the host. The isolated regression checks verify that the shared
superclass and a sibling device are unchanged.

### Host capability is not a guest implementation

The old mesh probe used a nonexistent descriptor name
(`MTLMeshPipelineDescriptor`) and invalid shader syntax. The classic descriptor
is `MTLMeshRenderPipelineDescriptor`; it has not disappeared in this runtime.
With valid `[[mesh]]` MSL, both shader compilation and pipeline creation succeed.

Actual mesh draw submission crashed the isolated test process, both without
injection and with cap 1009 + Metal3. Crash reports identify recursion in
`-[_MTLCommandEncoder drawMeshThreadgroups:threadsPerObjectThreadgroup:threadsPerMeshThreadgroup:]`
until the thread hits its stack guard. The patched crash report records 74,706
recursive frames. This is a CPU stack overflow, not evidence of a GPU reset.

The corrected probe compares the encoder method implementation to the base
fallback and skips it if unimplemented. It does not install a fake successful
draw method. Full mesh support remains unresolved; query swizzling alone does
not supply the missing command encoding.

Consequently the default family cap is now 1005. Exposing Apple6–9 and Metal3
requires explicit environment settings. Metal4 and host-unsupported Apple
families are still rejected; non-Apple/Metal families use the captured original
implementation instead of hardcoded answers. Both host and guest predicate
ABIs are checked before installing.

## Checks run

Commands on the Mac:

```sh
cd /Volumes/devbox/workspace/gpupatch
bash ./build.sh
bash ./tests/validate.sh
```

- Universal arm64 + arm64e dylib: warnings-as-errors compilation, ad-hoc
  signing, strict signature verification and both architecture checks passed.
- 38 isolated Objective-C runtime regression checks passed: configuration
  fallback, missing/changed ABI rejection, host bounds, original-family
  behavior, superclass/sibling isolation, membership helper preservation,
  future-family cache leaks and repeat installation.
- 31 integration invocations passed: baseline, safe defaults, cap 1007,
  experimental cap 1009/Metal3/familyName, cap 1011, invalid settings, disabled
  optional flags and ten fresh-process safe-mode starts.
- Basic compute dispatch/readback passed in every configuration tested.
- Classic render output was identical baseline/safe/experimental:
  center pixel BGRA `(77,229,26,255)`.
- Corrected mesh compilation passed. Actual mesh drawing was **skipped** after
  detecting the missing encoder implementation; this is not a mesh-render pass.
- Ray tracing was **skipped** because `supportsRaytracing=NO`. Experimental
  mode changed `supportsRaytracingFromRender` from 0 to 1 despite that; it was
  not treated as execution proof.
- Each baseline/safe/experimental stress run completed 64 nonempty submissions,
  131,072 blit fill commands, two empty submissions and 64 complete-buffer
  readbacks. Total: 393,216 fills, 192 checked readbacks, six empty submissions.
- Final I/O Registry GPU statistics: `recoveryCount=0`, `lastRecoveryTime=0`.
- Strict mesh mode returned 77 for the unsupported encoder; explicitly
  disabling strict mode returned 0 while reporting the skip.
- Local shell syntax and `git diff --check` passed.

Native runtime observations above were obtained through ordinary shell tools,
Objective-C runtime queries and macOS crash reports, not native decompilation.

## Evidence and boundaries

Evidence on the Mac:

- `build/baseline/`: original source build, family/compute/render results and
  the original private-helper mismatch matrix.
- `build/candidate/`: intermediate probe/build output.
- `build/validation.CPjMbC/`: final matrix logs and patch installation log.
- `build/strict-mesh.log`, `build/optional-mesh.log`: strict-mode exit checks.
- `~/Library/Logs/DiagnosticReports/metal3render_test-2026-12-22-200438*.ips`:
  the two isolated mesh-probe crash reports.

A local copy of the final matrix and strict-mode logs is retained as
`build/wino-validation.tar.gz` in the Linux working copy.

The test results cover these workloads, not long-running application stability
or complete Apple9/Metal3 compliance. No game/application was launched or
reconfigured. Existing files under `cleanpro` and `RobloxPatched`, OS security
settings and system driver binaries were not modified. No commit was pushed.

Rebuilt artifacts are in `build/`; the root-level tracked binaries remain
historical and must not be mistaken for the rebuilt patch. To disable injection,
launch the target process without `DYLD_INSERT_LIBRARIES`. The pre-change source
and binaries also remain available from the cloned Git commit and the separate
`build/baseline/` artifacts.
