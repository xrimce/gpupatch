# Private-state / Rosetta experiment — 2026-12-23

## Outcome

Connected non-interactively to `wino`. No shared source or system binary was
changed. First-pass remote artifacts are under
`/Volumes/devbox/workspace/gpupatch/build/exp-deviceinfo/`. Local sources and
selected evidence are under `tests/exp-deviceinfo/`; `evidence.tar.gz` contains
the complete retained text logs, run metadata and disassembly.

**Apple-family host data on x86: FOUND. Metal3 host predicate on x86: NONE found.**
**Full implementation through private-state changes: BLOCKED by missing code.**
This is ordinary shell/runtime/otool evidence, not REA decompilation.

**Follow-up: the opt-in x86 Apple-family candidate is implemented and verified
on macOS 27.3.1 / 26C91.** See the v2 section below. This fixes capability
query installation under Rosetta, not missing mesh/RT implementations.

## Layout observed on both architectures

`_deviceInfo` is inline at object byte offset 1160 (`0x488`), not a pointer.
Its runtime type encoding describes 45 four-byte union fields, followed by
45 one-byte `Defined` markers, padding, and two uint32 version fields.
Its bounded extent is 236 (`0xec`) bytes, ending at object offset `0x574`.
Both architectures are little-endian with 8-byte pointers. Native device
instance size is 1552 bytes; Rosetta instance size is 1536 bytes.

Offsets below are relative to `_deviceInfo`; add `0x488` for object offsets.
All listed data fields are uint32, with identical baseline values on ARM/x86.

| Field | Relative | Object | Value | Defined byte, relative |
|---|---:|---:|---:|---:|
| MaxMetalShaderVersion | 0x44 | 0x4cc | 0x20007 | 0xc5 |
| SupportFlags2023 | 0x6c | 0x4f4 | 7 | 0xcf |
| SupportFlags2024 | 0x80 | 0x508 | 3071 | 0xd4 |
| GpuCoreCount | 0x84 | 0x50c | 20 | 0xd5 |
| HostGPUFamilyClamped | 0x90 | 0x518 | 1009 | 0xd8 |
| ArgumentBuffersTier | 0x94 | 0x51c | 0 | 0xd9 (0/undefined) |
| ArgumentBuffersMaxSamplerCount | 0x98 | 0x520 | 0 | 0xda (0/undefined) |
| SupportFlags2025 | 0xa4 | 0x52c | 3 | 0xdd |
| HostGPUFamilies | 0xac | 0x534 | 63 | 0xdf |
| MaxMetalShaderVersionMajor | 0xe4 | 0x56c | 2 | n/a |
| MaxMetalShaderVersionMinor | 0xe8 | 0x570 | 7 | n/a |

The marker for union field index i is at `0xb4+i`. HostGPUFamilies bits
0..7 are named family5, family6, family7, family8, family9, family9b,
family10, family11. Bit 5 is **not** Apple10. SupportFlags2023 names only
SupportsApple5, dynamic attribute stride and multisample-array support;
there is no named Apple9 or Metal3 enable bit in that union.

Compare `evidence/arm64-baseline.log:136-195` and
`evidence/x86_64-baseline.log`. All 59 dumped words are unchanged by the
existing experimental patch, independently on both architectures.

## Consumers and one experimental library

Native `setupSupportedHostGPUFamiliesWithStruct` (driver image offset
0x1dac0) reads `_deviceInfo+0xac` at instruction 0x1daf0 and tests its bits.
Native `hostSupportsFamily:` (0x211e0) searches the separately initialized
`_supportedHostFamilies` vector, whose pointer ivar is at object offset
1512 (0x5e8). See `evidence/static-selected.txt` and native runtime logs.

`apple7fix-deviceinfo.m` includes the shared patch without editing it. It
hooks `initGPUFamilySupport` on AppleParavirtDevice only and applies guarded
process-memory changes immediately before invoking the original method:

- `AP7_INFO_MODE=buffers`: writes the already-observed public limits, tier
  raw value 1 and sampler count 96, plus their Defined bytes.
- `AP7_INFO_MODE=cap5`: negative control; narrows HostGPUFamilyClamped to
  1005 and HostGPUFamilies to 1.
- `AP7_X86_INFO_HOST=1`: experimental x86 host predicate reads family bits
  from validated inline storage. It never infers Metal3 from Apple-family bits.

Results: buffer-field writes change neither the measured getters nor actual
execution. On native ARM, narrowing the raw host fields after host-vector
construction does not narrow the existing host predicate: Apple9 and cached
feature sets 17/18 remain exposed. On x86, our live field-based predicate
responds to the same narrowing: Apple9 becomes NO, feature sets return to
0..16 and supportsRaytracingFromRender returns to 0. This identifies query/cache
effects; it does not establish that no other consumer uses these fields.

## Execution results

Every execution experiment used Python subprocess timeout=30, with I/O Registry
recovery snapshots before/after. All recorded recovery counts remained 0.
No full RT execution succeeded; the two RT attempts aborted with SIGABRT (-6),
not a GPU reset or a timeout.

| Workload | Baseline | Private-state candidate |
|---|---|---|
| Native classic triangle | PASS | PASS |
| Native mesh | Compile/pipeline succeed; encoder skipped | Same missing base implementation |
| Native fragment calculate_clamped_lod | PASS, BGRA(0,0,64,255) | Same PASS |
| Native RT build/bind/intersect attempt | Abort at AS binding | Same abort at AS binding |
| Rosetta classic triangle | Prior baseline available | PASS with Apple9 field predicate |
| Rosetta mesh | Missing inherited base method observed | Still skipped |

The LOD getter is NO even while this selected fragment LOD query executes and
passes checked readback. This does not establish every LOD operation/variant.
See `evidence/baseline-lod.log` and `evidence/candidate-lod.log`.

The RT sample compiles its intersection shader, creates a compute pipeline,
gets nonzero AS/scratch sizes (1536/6400), allocates resources, and encodes
the build. It then aborts **before command-buffer commit** at
`-[PGSerializerComputeCommandEncoder setAccelerationStructure:atBufferIndex:]`:
`failed assertion 'Not implemented'`. No AS build/intersection execution is
claimed. See `evidence/baseline-rt.log` and `evidence/candidate-rt.log:1-3`.
RT is not synonymous with, or by itself a universal requirement for, the
Apple9/Metal3 family labels; this is an additional measured implementation gap.

## Rosetta predicates and selector bodies

The runtime class-chain inventory finds familyName, inherited supportsFamily:,
initGPUFamilySupport and the membership helper; hostSupportsFamily: and all
three native setupSupportedHostGPUFamilies methods are absent. The x86 slice's
exported symbols provide no host/family alternative in the bounded name search.
No claim is made about every unidentified private C routine.

The native-equivalent HostGPUFamilies mask and its Defined marker **are**
available on x86 at the same offsets. The candidate exposes Apple1..9 while
rejecting Apple10/11 and Metal3; the x86 triangle still passes. This only
provides host Apple-family information, not guest feature implementations.

Selector strings exist for mesh, AS and intersection APIs in the x86 bundle.
Runtime ownership shows actual mesh drawing still inherits _MTLCommandEncoder;
newAccelerationStructureWithSize: and newIntersectionFunctionTableWithDescriptor:
are inherited from IOGPUMetalDevice, not implemented by AppleParavirtDevice.
PGSerializer classes have their own intersection/AS-binding IMPs, but selected
bodies are unconditional MTLReportFailure stubs. AS-binding IMP offsets are
0x1bc9c (arm64e) and 0x1eb20 (x86). Presence is not execution support.
supportsDynamicLibraries/supportsRenderDynamicLibraries/supportsFunctionPointers
also have direct return-zero bodies in the driver.

## What a full-support change would actually require

1. A version/layout-validated, architecture-correct host-family source for x86
   can use the observed fields for Apple families. Metal3 needs independent
   evidence; do not just return YES or equate its enum with Apple9 bits.
2. Mesh needs a real encoder/serializer implementation and a compatible host
   command path (or a correct translation), not a fake successful draw/no-op.
3. To support the tested RT path, implement AS resource binding and required
   intersection/function-table serialization, then prove build and hit/miss
   readbacks. Bypassing the assertion is not an implementation.
4. Keep unsupported capability getters false. Expand coverage feature by
   feature; this investigation does not establish complete family compliance.

No exact byte patch or proven complete implementation is known from this work.
The isolated library is diagnostic, not an integration-ready replacement.
The existing shared apple7fix.m, system drivers, security settings, packages,
cleanpro and RobloxPatched were not changed.

## Reproduction inputs

Sources: `deviceinfo_probe.m`, `execution_probe.m`, `apple7fix-deviceinfo.m`.
The latter includes `../../apple7fix.m`; retain the shared-source digest in
the remote manifest when comparing results after integration.

The library was compiled with clang `-dynamiclib -fobjc-arc -framework Foundation
-framework Metal -O0 -arch arm64 -arch arm64e -arch x86_64` and ad-hoc signed.
Device discovery was compiled separately for arm64 and x86_64. The LOD/RT
execution probe was compiled for native ARM only. Rosetta render was compiled
from the existing `../../metal3render_test.m` into this experiment directory.

Candidate environment: `DYLD_INSERT_LIBRARIES=<experiment>/libapple7fix-deviceinfo.dylib`,
`AP7_MAX_FAMILY=1009`, `AP7_METAL3=1`, `AP7_INFO_MODE=buffers` (or `cap5`),
and `AP7_LOG=<experiment>/<case>.patch.log`. Add `AP7_X86_INFO_HOST=1` on x86.
Set TMPDIR and CLANG_MODULE_CACHE_PATH inside the experiment directory.
Run `deviceinfo_probe` / `deviceinfo_probe-x86_64` for discovery,
`execution_probe lod` for checked LOD execution, and the existing render test
for classic/mesh-skip results. The deliberately unsupported `execution_probe rt`
currently aborts: only run isolated via Python subprocess timeout=30, with
before/after recoveryCount checks. Per-run JSON retains command/environment,
exit code and recovery snapshots for the eleven mutation/execution cases.

## V2: opt-in x86 predicate candidate (26C91)

Candidate: `tests/exp-deviceinfo/apple7fix-x86.m`, a complete standalone copy
of current shared `apple7fix.m` plus the guarded x86 fallback. It does not
include or edit shared source. `apple7fix-x86.patch` is its unified diff.
Remote files are exclusively in
`/Volumes/devbox/workspace/gpupatch/build/exp-deviceinfo-v2/`.
The shared baseline SHA-256 is
`7945a83f7a85398047c5d4682347bf8530e2990f004686e4c3ac8e12f8e5824c`.
The tested remote candidate exactly matches the local candidate digest in
`evidence-v2/manifest.json`.

### Behavior and guards

- Compile-time x86_64 only; a real `hostSupportsFamily:` always takes priority.
  No private-state fallback is compiled into either ARM slice.
- Missing real host predicate requires **exactly** `AP7_X86_INFO_HOST=1`.
  `AP7_MAX_FAMILY` remains independently required to exceed default Apple5.
  Neither opt-in alone exposes Apple9.
- `kern.osversion` must be exactly `26C91`. A future build is rejected even
  if it happens to retain the same offsets. Revalidate before allowlisting it.
- Require exact class AppleParavirtDevice, x86 instance size 1536, and an own
  `_deviceInfo` ivar found by `class_copyIvarList`. Discover its absolute
  offset; require alignment, placement after superclass storage, and exactly
  236 bytes before the next ivar. There is no hardcoded absolute `0x488` read.
- Check the entire known runtime type encoding: 3844 bytes and its recorded
  noncryptographic FNV-1a fingerprint. This is a build-layout identity guard,
  not a security/authenticity mechanism.
- Enumerate unmodified devices before installing overrides. Require at least
  one exact-class instance, SupportFlags2023=7, clamped family in 1005..1011
  and represented by its mask bit, nonzero mask with no bits above bit 7,
  and nonzero Defined markers at relative 0xcf/0xd8/0xdf.
- All enumerated matching devices must agree on mask and clamped family.
  Atomically publish both as one packed snapshot, plus the exact target class.
  Queries do not reread private instance memory. Unknown subclasses do not
  inherit permission to use the snapshot. This targets the observed fixed-host
  VM; hotplug/differing-host devices after installation are not validated.
- Any failed guard logs rejection and returns before method installation.
  No fake host selector, deviceInfo writes, init hook or cache rebuild is used.
- Apple5 uses bit 0; Apple6..9 bits 1..4; Apple10/11 bits 6/7. Bit 5 is
  Apple9b and cannot accidentally enable Apple10. Apple1..4 are allowed only
  with the Apple5 bit: the measured host/guest support Apple1..5 together;
  arbitrary nonzero masks are not treated as backward support.
- Fallback Metal3/Metal4/future-family answers remain NO even with
  `AP7_METAL3=1`. Non-Apple/Metal queries still delegate to the original IMP.
  familyName and membership-helper behavior retain the existing patch rules.

The x86 preload takes an unmodified device snapshot before swizzling, rather
than changing init-time state. Family label answers can therefore diverge
from previously initialized feature caches; this candidate does not assert
cache consistency or full family conformance.

### Proof (no earlier crash-prone probes repeated)

`validate_x86_candidate.py` builds/runs with a 30-second Python subprocess
timeout per command, saving recoveryCount snapshots before/after. Its 25
commands all exited 0 with recoveryCount 0 before and after every command.
See `evidence-v2/results.json`; complete logs are in `v2-evidence.tar.gz`.

| Check | Result |
|---|---|
| Linux strict C11 helper tests | PASS, 141 checks (`linux-x86-logic.log`) |
| Mac strict warnings-as-errors build | PASS, arm64 + arm64e + x86_64 |
| Ad-hoc signing, strict verification, slice checks | PASS |
| Same pure-helper tests on Mac | PASS, 141 checks |
| Candidate native runtime regression | PASS, 38 original checks |
| Candidate x86 runtime regression | PASS, 48 checks including opt-in/layout rejection |
| Rosetta both opt-ins | Apple1..9 YES; Apple10/11, Metal3/4 NO |
| Rosetta x86 opt-in absent | Apple1..5 only; no override installed |
| Rosetta x86 opt-in with default cap | Apple1..5 only |
| Rosetta cap 1011 | Apple10/11 still NO from actual mask |
| Rosetta classic triangle | PASS BGRA(77,229,26,255) |
| Native ARM with x86 opt-in on/off vs shared patch | Complete apple7test output byte-identical |

The runtime suite also verifies real-host-method preference, original-family
delegation, membership preservation, superclass isolation and repeat-install
rejection. Synthetic field-value failures are covered by the pure-helper suite;
not every malformed Objective-C ivar layout was synthesized.
Rosetta `host=no` in apple7test is expected: the absent real host selector is
not fabricated. `evidence-v2/x86-on.patch.log` records the validated mask=63,
clamped=1009, offset=1160 and one device. Mesh and RT still explicitly skip in
`evidence-v2/x86-triangle.log`; this is not full Apple9/Metal3 support.

### Integration handoff / rollback

Review/apply `apple7fix-x86.patch` to shared source in the main session only.
Retain the pure-helper and candidate regression tests when integrating; rebase
the diff if the recorded shared-source digest has changed. Re-run the existing
build/integration gates after integration, then update user-facing docs to
describe the new opt-in and the build pin. No shared build script was changed.

To test the standalone dylib already in the remote v2 directory:

```sh
AP7_X86_INFO_HOST=1 AP7_MAX_FAMILY=1009 AP7_METAL3=1 \
  AP7_LOG="$PWD/opt-in.patch.log" \
  DYLD_INSERT_LIBRARIES="$PWD/libapple7fix-x86.dylib" ./device-x86_64
```

Run from the v2 experiment directory; Metal3 deliberately stays NO on x86.
Unset `AP7_X86_INFO_HOST` to restore fail-closed x86 behavior, or remove
DYLD_INSERT_LIBRARIES to disable the patch. No persistent injection is added.
The new flag still advertises host capabilities the guest may not implement:
applications can choose unsupported paths and crash/hang/reset. No reset was
observed in these checks; long-running game/D3DMetal compatibility is unproven.

**x86 predicate fix ready: YES — verified opt-in Apple-family fallback on
26C91; Metal3 and missing feature implementations are deliberately not claimed.**

## Permanent mask unit test integration

`tests/x86_mask_test.m` defaults to defining AP7_X86_LOGIC_ONLY and including
the integrated `../apple7fix.m`. AP7_X86_TEST_SOURCE can override that include
for candidate-copy testing; its header documents the command. No frameworks,
driver loading or GPU submissions are used. Eight independently reported
groups perform 10,172 checks covering observed/empty/Apple5 masks, every named
bit (including Apple9b vs Apple9/10), Metal-family denial, field-value and
Defined-marker rejection, and deterministic layout fingerprints. Empty input's
defined FNV digest is not a valid layout; runtime length guards remain separate.

Both arm64 and x86_64 compiled with `-Wall -Wextra -Werror` and passed all
10,172 checks on macOS 27.3.1 / 26C91, using the **integrated shared source**
(SHA-256 `0a0479d6d15f6760c4b3e6c0ef8b8ddc7ad2a8a34777d110675fb5e97eddaa43`).
Evidence: `/Volumes/devbox/workspace/gpupatch/build/exp-deviceinfo-v3/`,
including manifest.json, results.json, run-arm64.log and run-x86_64.log.
RecoveryCount remained 0 before/after both compiles and runs.

This is pure-logic proof only: it does not validate a live ivar layout, exercise
method installation or prove guest feature execution. Live guards and Rosetta
render/query evidence remain in the v2 candidate validation rows above.
