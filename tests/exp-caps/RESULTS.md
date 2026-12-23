# One-shot capability execution experiments — 2026-12-23

## Target and scope

Connected using non-interactive `devbox-profile work ssh -T wino -- /bin/sh -s`.
All remote experiment writes were confined to
`/Volumes/devbox/workspace/gpupatch/build/exp-caps/`.
Shared patch/render sources and system/driver files were not edited.

The live target reports **macOS 27.3.1 (26C91), arm64**, newer than the earlier
27.3 (26C62) documentation. See `evidence/provenance.json` for source/binary
hashes and target identity. The three source hashes match the local files.
`evidence/sha256.txt` verifies the copied logs/JSON, not an external attestation.

Both experiment binaries compiled with `-Wall -Wextra -Werror -fobjc-arc -O2`.
The experimental dylib was ad-hoc signed and strictly verified.

## Findings

| Feature | Verdict | Observed execution / first failure | Patch implication |
|---|---|---|---|
| Texture LOD queries | WORKS-EXECUTES, tested fragment subset | Getter is false, but clamped/unclamped LOD queries return 2 at all 16 pixels for controlled derivatives. Explicit mip-2 sampling returns 0.3. Baseline exit 0; one Apple9/Metal3 + LOD-getter spoof also exits 0 with identical checked output. | Genuine hidden query capability in this sample. A narrowly scoped opt-in getter override is a candidate, not evidence for every texture type/sampler case. |
| Compute explicit LOD / gradients | WORKS-EXECUTES | Both `level(2)` and explicit quarter-coordinate gradients sample the expected mip value 0.3. Baseline exit 0. | Already functional without labels or getters. Explicit sampling is not a LOD-query proof. |
| Compute implicit LOD query | UNTESTED-BLOCKED for meaningful numerical proof | Compiles and dispatches; returns 0. No controlled implicit-derivative reference in this compute case, so probe deliberately returns 77, not PASS. | Do not treat this output as equivalent to the fragment derivative test. |
| ICB | WORKS-EXECUTES, CPU-encoded compute subset | `AppleParavirtIndirectCommandBuffer` creation succeeds. One indirect dispatch writes exactly 7,10,13,16. Baseline exit 0. | No patch required for this path. GPU-written commands, indirect rendering and other ICB combinations remain untested. |
| Compute ray tracing | ABSENT-IMPL on the tested binding path | Shader/pipeline compile; triangle AS allocation and build command complete. Binding the AS aborts at `PGSerializerComputeCommandEncoder setAccelerationStructure:atBufferIndex:` with `Not implemented` (SIGABRT, Python returncode -6). No intersection readback occurs. | Requires real serializer/driver support for AS binding and verified downstream tracing, not just `supportsRaytracing=YES`. The completed AS command alone does not prove its contents correct. |
| Visible function pointers | ABSENT-IMPL on the tested table path | Shader/linked pipeline compile. Pipeline table-creation method forwards to absent `AppleParavirtDevice newVisibleFunctionTableWithDescriptor:`; caught unrecognized-selector exception, exit 3. | Requires a real device function-table/resource/driver implementation plus executed-call verification. Getter changes cannot supply a missing method. |
| Dynamic libraries | UNTESTED-BLOCKED | Baseline `newDynamicLibrary:error:` returns nil, `MTLBinaryArchiveDomain` code 5, device unsupported. One scoped getter + Apple9/Metal3 spoof advances through library creation and dependent shader compilation, then dependent pipeline creation fails with `CompilerError` code 2, `Compilation failed`; exit 1. | A real getter gate exists, but getter spoof alone is insufficient. Need lower-level compiler/linker diagnostics/reference validation before claiming absent implementation or implementing a fix. |

Render-stage dynamic libraries/function pointers were not tested. No ray tracing
or function-table spoof retry was made after the explicit implementation failure.
The experimental overrides are investigation scaffolding, not a production fix.

## Evidence map

- `evidence/baseline-lod-query.log`, `evidence/spoof-lod-query.log`: all checked pixels.
- `evidence/baseline-lod-sample.log`: explicit mip/gradient sampling.
- `evidence/baseline-lod-query-compute.log`: explicitly unproven compute query.
- `evidence/baseline-icb.log`: ICB creation, dispatch and checked results.
- `evidence/baseline-rt.log`: first missing RT serialization operation.
- `evidence/baseline-functions.log`: missing device function-table selector.
- `evidence/baseline-dynlib.log`, `evidence/spoof-dynlib.log`: baseline gate and deeper pipeline failure.
- Per-invocation JSON and before/after I/O Registry logs record status and GPU health.

## Safety and reproducibility

`run_probes.py` uses a new isolated process per case, a Python 30-second timeout,
and process-group termination on timeout. It reads I/O Registry recovery counters
before and after every invocation, refuses repeated named experiments, and writes
a STOP marker on timeout/recovery. No test timed out; all nine invocations retained
`recoveryCount=0` and `lastRecoveryTime=0`.

Commands run remotely, once each:

```sh
cd /Volumes/devbox/workspace/gpupatch/build/exp-caps
python3 run_probes.py build
python3 run_probes.py baseline lod-sample lod-query-compute lod-query dynlib functions icb rt
python3 run_probes.py spoof lod-query dynlib
```

Do not rerun these commands in the existing evidence directory: reservations are
intentional. Future experiments require separately authorized new identities.

## Bottom line

LOD querying is genuinely implemented despite its false getter, and basic ICB
compute execution already works. RT and visible function tables expose concrete
missing guest paths. Dynamic libraries advance past a getter gate but fail deeper.
This is **partial capability recovery**, not full Apple9/Metal3 support.

## Fixes — candidate LOD opt-in and ICB regression coverage

### Candidate change

`apple7fix-lod.m` is a full candidate copy of shared `apple7fix.m`, whose baseline
SHA-256 is `7945a83f7a85398047c5d4682347bf8530e2990f004686e4c3ac8e12f8e5824c`.
Neither shared `apple7fix.m` nor shared `tests/patch_regression.m` was edited.

- Exact startup opt-in **`AP7_LOD=1`** only. Unset, `0`, empty and other strings
  leave the original LOD method unchanged. This is not live env-based rollback:
  launch a fresh process without the opt-in to restore original behavior.
- Independent `lod_installed` guard; validate the existing getter's encoding as
  `@encode(BOOL)` + `16@0:8` (`B16@0:8` arm64, `c16@0:8` x86_64).
- For the production-selected `AppleParavirtDevice` class, replace only an owned
  method; otherwise add a class-local method using its original encoding.
  Never replace superclass/sibling IMPs; never invent a missing getter.
- Log successful installation including `AP7_LOD=1`, ABI and tested-subset scope.
- Install LOD before the independent family guard. Missing `hostSupportsFamily:`
  still prevents family swizzling, but need not prevent a valid LOD override.
- No ICB patch: `icb_probe.m` locks in the already-functional CPU-encoded compute
  dispatch, sentinel output initialization, complete 4-word expected-vs-actual
  readback, nonzero failures, and honest untested-render/GPU-written status.

Core integration diff excerpt (full diff: `diff -u apple7fix.m tests/exp-caps/apple7fix-lod.m`):

```diff
@@
 static _Atomic int installed = 0;
+static _Atomic int lod_installed = 0;
@@
+    if (!option || strcmp(option, "1")) return 0;
+    snprintf(expected, sizeof(expected), "%s16@0:8", @encode(BOOL));
@@
+    if (has_own_method(cls, sel)) {
+        method_setImplementation(method, (IMP)patched_queryTextureLOD);
+    } else if (!class_addMethod(cls, sel, (IMP)patched_queryTextureLOD, type)) {
@@
 static int install_on_class(Class cls) {
-    if (!cls || atomic_load_explicit(&installed, memory_order_acquire)) return 0;
+    int lod = install_lod_on_class(cls);
+    if (!cls || atomic_load_explicit(&installed, memory_order_acquire)) return lod;
```

### Remote verification on macOS 27.3.1 / 26C91

All new remote writes stayed in
`/Volumes/devbox/workspace/gpupatch/build/exp-caps-v2/`.
The candidate dylib contains arm64+x86_64, compiled with warnings-as-errors,
ad-hoc signed, strictly verified, and both slices verified separately by lipo.
An initial *build-only* lipo argument-order error was corrected before any probe;
`evidence-v2/initial-build-3.log` preserves that error. No workload was retried.

| Gate | arm64 | x86_64 / Rosetta |
|---|---|---|
| Mock inherited getter | PASS, 38 checks | PASS, 38 checks |
| Mock owned getter | PASS, 38 checks | PASS, 38 checks |
| Mock missing host predicate | PASS, 40 checks | PASS, 40 checks |
| Existing shared regression source against candidate via private include shim | PASS, 38 checks | PASS, 38 checks |
| Fragment LOD: baseline / candidate-unset / candidate-zero | PASS, getter 0, all 16 pixels checked per process | PASS, getter 0, all 16 pixels checked per process |
| Fragment LOD: candidate-on / candidate-experimental | PASS, getter 1, all 16 pixels checked per process | PASS, getter 1, all 16 pixels checked per process |
| ICB: baseline / shared-safe / candidate-experimental | PASS, exact 7,10,13,16 each | PASS, exact 7,10,13,16 each |

The mock checks cover exact opt-in parsing, missing/wrong-ABI rejection,
superclass/parent/sibling isolation, owned/inherited method installation,
idempotence, and independent missing-host behavior. Six mock processes execute
232 checks total; the two existing regression processes add 76 checks.

On the actual x86 driver, the getter exists with `c16@0:8`, so LOD installs;
family swizzling still logs the missing host predicate and leaves Apple9/Metal3
false even with experimental family env vars. This was asserted by the runner.

All **24/24 isolated invocations exit 0**, without timeout or assertion failures;
`recoveryCount=0` and `lastRecoveryTime=0` before/after each. Each process has a
hard Python 30-second deadline and a stop-on-timeout/recovery guard.

Remote artifact/log names map directly to local `evidence-v2/`:

- `{arm64,x86_64}-mock-{inherited,owned,missing-host}.log`.
- `{arm64,x86_64}-existing-baseline.log`.
- `{arm64,x86_64}-lod-{baseline,candidate-unset,candidate-zero,candidate-on,candidate-experimental}.log`.
- `{arm64,x86_64}-icb-{baseline,safe,candidate-experimental}.log`.
- Corresponding `*-patch.log`, `*.json`, `*-before-ioreg.log`, `*-after-ioreg.log`.
- `build-complete.json`: target version and source/binary hashes.
- `evidence-sha256.txt`: copied evidence hashes; verified locally, as were all
  five source hashes. Shared-safe dylib hash matches the preexisting build.

### Exact main-agent integration instructions

1. Compare the current shared source to the baseline hash above. If unchanged,
   review/apply **only** the unified diff from `apple7fix-lod.m`; if changed,
   manually port its LOD state/helper and `install_on_class` changes without
   overwriting concurrent work. The three early family-error returns also return
   the independent `lod` installation result. Preserve all family ABI checks.
2. Retain `patch_regression-lod.m` as a separate test; when making it permanent,
   change its include from `"apple7fix-lod.m"` to `"../../apple7fix.m"` if kept
   here, or `"../apple7fix.m"` if moved directly into `tests/`. Run its three
   argument modes in fresh processes on arm64 and x86_64. Do not combine them
   in-process: the installation guards intentionally persist for process life.
3. Promote `icb_probe.m` into the test suite, compile both slices, and run baseline,
   safe injection and LOD+experimental injection. Add `-u AP7_LOD` to clean env
   arrays in both validation scripts; otherwise inherited opt-ins contaminate
   baseline evidence. Add explicit LOD unset/0/1 cases rather than changing defaults.
4. Rebuild the production dylib using its existing **three-slice** build (retain
   arm64e; this private candidate deliberately tested only arm64+x86_64), signing
   and architecture checks. Re-run existing regression/integration gates plus
   bounded LOD pixel and ICB readback cases against that integrated artifact.
5. Document `AP7_LOD=1` as opt-in, scoped to tested fragment queries. Do not
   integrate `exp_getters.m` or enable RT/dynlib/function-table spoofing.

Remaining limits: LOD texture types/sampler states and x86 beyond these samples
are not exhaustively validated. GPU-written ICBs and indirect rendering remain
**untested**. No full Apple9/Metal3/D3DMetal/game compatibility claim follows.
