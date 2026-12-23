# Partial-capability integration plan — 26C91

**Preparation only: no shared-file changes, remote commands, or GPU submissions.**
The diff blocks below are review sketches, not applied patches or executed tests.
They target the local shared sources read on 2026-12-23. Rebase against the other
agents' final exp-caps-v2 / exp-deviceinfo-v2 results before integration.

## Evidence and merge gates

- Fragment LOD queries execute despite the false getter; one scoped getter
  override preserves checked results. Coverage is a fragment subset, not every
  texture/sampler/stage (`tests/exp-caps/RESULTS.md:22-24`).
- CPU-encoded compute ICB already executes and returns 7,10,13,16. **No capability
  override is required** (`tests/exp-caps/RESULTS.md:25`). Do not imply GPU-written
  commands, indirect rendering, or full ICB conformance.
- x86 has native-equivalent HostGPUFamilies bits but no discovered Metal3 host
  predicate (`tests/exp-deviceinfo/FINDINGS.md:11,17-45,107-118`). The existing
  experiment's substring layout check is diagnostic, not production validation
  (`tests/exp-deviceinfo/apple7fix-deviceinfo.m:10-17`).
- Current host ABI rejection happens before any optional override
  (`apple7fix.m:126-140`); current `installed` is one process-global flag
  (`apple7fix.m:34,120,170`). Both affect merge ordering.
- The target is now **27.3.1 / 26C91**. Preserve the earlier 26C62 matrix as
  historical evidence; do not relabel it as a 26C91 result.

**Hold actual merge until:** v2 confirms the intended LOD architecture/sampler
scope, supplies a precise x86 layout/version allowlist, and verifies host fields
are available before family-cache initialization. Native ARM LOD execution is
already evidenced; do not enable x86 LOD solely from an ARM result. No v2 result
is presumed in this plan.

## 1. Unified apple7fix.m plan

### Configuration contract

| Variable | Default / invalid input | Effect |
|---|---|---|
| AP7_MAX_FAMILY | 1005; accept 1001..1011 | Existing cap, including x86 fallback. Apple9 needs explicit 1009. |
| AP7_METAL3 | Off | Existing native host-checked behavior. Always NO from the x86 mask source, even when this is 1. |
| AP7_FAMILYNAME | Off | Existing class-local highest host-supported Apple family, within cap; uses the selected host source. |
| **AP7_LOD** | **Off; only exact `1` enables** | Class-local supportsQueryTextureLOD override, only on architecture/build combinations cleared by v2. Independent of family expansion. |
| **AP7_X86_INFO_HOST** | **Off; only exact `1` enables** | x86-only read-only host-family source when hostSupportsFamily: is absent; not an override of a present predicate. |
| AP7_DEBUG | Off | Existing family diagnostics. |
| AP7_LOG | Existing TMPDIR fallback | Existing log destination. |
| AP7_REQUIRE_MESH | Off; test only | Keep strict unsupported-mesh exit 77. |

Preserve existing flags' parsing behavior; introduce exact-one parsing only for
the two new opt-ins. Enabling either must not change the default family cap.
Use fresh processes for configuration comparisons. The proposed LOD wrapper
also delegates to the original getter if AP7_LOD is later unset, useful for the
isolated regression; it does not install itself when initially disabled.

### Proposed interfaces and storage

```objc
static BOOL env_one(const char *name);
static BOOL apple_family_from_mask(uint32_t mask, NSInteger fam);
static BOOL x86_info_layout_supported(Class cls); // class metadata only
static BOOL read_x86_host_mask(id self, uint32_t *mask_out,
                               uint32_t *clamped_out);
static BOOL x86_info_host_supports(id self, NSInteger fam);
static BOOL lod_scope_supported(void); // cleared build/architecture; mockable
static BOOL patched_queryTextureLOD(id self, SEL _cmd);
static int install_lod_on_class(Class cls);
static int install_family_on_class(Class cls);
static int install_on_class(Class cls); // nonzero if any new hook installed

static _Atomic(IMP) orig_queryTextureLOD = NULL;
// Keep the existing original IMP atomics and installed flag.
enum { AP7_HOST_NONE, AP7_HOST_NATIVE, AP7_HOST_X86_INFO };
static _Atomic int host_source = AP7_HOST_NONE;
static _Atomic int lod_installed = 0;

// Per-device associated storage, NOT one unqualified global mask for all devices.
@interface AP7X86HostCache : NSObject {
@public
    _Atomic(uint64_t) snapshot;
}
@end
// Initialize snapshot with atomic_init(..., 0).
// Packed value: bit 63 valid; bits 0..7 mask; bits 8..39 raw clamped family.
```

The cache object's associated-object key is private to this dylib. Serialize its
first creation and snapshot publication with `@synchronized(self)`; retain it
with the device via objc_setAssociatedObject, then acquire-load the atomic word
into a local variable. This avoids cross-device contamination and publishing a
mask without its validity/cap metadata. Do not retain a raw pointer into an
object as a process-global cache. Failed/undefined early reads return NO without
caching a permanent failure. Publish only a complete validated snapshot using a
release store. Do not repeatedly log per-family queries.

Caching is read-only, per device, assuming host fields become immutable after
initialization. **v2 must confirm that lifetime assumption and timing.** If fields
are not ready during initGPUFamilySupport's queries, later successful reads do
not repair earlier cached capabilities. Resolve that before merging; do not
paper over it by caching a guessed mask or adding a speculative init hook.

### Pure mapping, shared by both regression architectures

```c
static BOOL apple_family_from_mask(uint32_t mask, NSInteger fam) {
    if (mask & ~UINT32_C(0xff)) return NO; // unknown layout/mask semantics
    if (fam >= 1001 && fam <= 1005) return (mask & 1u) != 0;
    if (fam >= 1006 && fam <= 1009)
        return (mask & (UINT32_C(1) << (fam - 1005))) != 0;
    if (fam == 1010) return (mask & (UINT32_C(1) << 6)) != 0;
    if (fam == 1011) return (mask & (UINT32_C(1) << 7)) != 0;
    return NO; // includes Metal3, Metal4, non-Apple values and future families
}
```

Bit 5 is family9b, **not Apple10**. Conservatively do not infer Apple9 from
family9b alone. Host Apple1..5 inherit the observed family5 bit. Raw cap alone
never proves support. The x86 predicate also rejects fam above the validated raw
HostGPUFamilyClamped; patched_supports still applies AP7_MAX_FAMILY independently.
Mapping 1010/1011 permits future validated masks; current mask 63 exposes neither.

### Private-state guards

Compile production field access only under `__x86_64__`; keep the pure mapper
portable for native regression tests. Fail closed for any unsupported condition:

1. Exact target class, observed driver/OS build and full ivar type encoding must
   match a **v2-verified allowlist**. Do not trust substring field-name matching.
2. `_deviceInfo` is inline storage, never `object_getIvar` / pointer-dereferenced.
   On this observed layout its offset is 0x488, extent 0xec, x86 instance size
   1536; verify arithmetic bounds without overflow. Do not reuse ARM's size 1552.
3. Validate the entire 45-union / 45-Defined-marker layout and version fields
   before using relative offsets. Read uint32 values with memcpy, not unaligned
   casts. HostGPUFamilies is +0xac, Defined +0xdf; raw clamp +0x90, Defined +0xd8.
4. Require defined markers and recognized version values, nonzero known-bit
   mask, and plausible clamped-family range (1005..1011 for this layout). Reject
   unknown bits; never substitute literal mask 63 when a read fails.
5. No `_deviceInfo` writes, fake Metal3 answer, new hostSupportsFamily: selector,
   AS/function-table getter spoof, or AP7_INFO_MODE mutation in the integration.

The allowlist's exact encoding/version values are intentionally not invented
here. Until v2 supplies and tests them, **the field reader is a merge blocker**.

### Installer order and conflict resolution

Refactor the existing body into a family leaf without changing the native family
algorithm. Keep one constructor/worker; do not stack two dylib constructors.

```text
install_on_class(cls):
  reject nil / completed installation as today
  lod_changed = 0
  if exact AP7_LOD=1 and lod_scope_supported():
      lod_changed = install_lod_on_class(cls)
  family_changed = install_family_on_class(cls)
  if either changed: release-store installed=1
  log actual per-feature outcomes; return whether either newly installed

install_family_on_class(cls):
  require supportsFamily: and its existing architecture-specific BOOL ABI
  if hostSupportsFamily: exists:
      require its ABI exactly as today; NEVER fall back around wrong ABI
      capture native host IMP; choose AP7_HOST_NATIVE
  else if x86 AND exact AP7_X86_INFO_HOST=1 AND approved class/layout:
      choose AP7_HOST_X86_INFO (no instance read at class-install time)
  else:
      log existing missing-predicate message; return 0
  publish original supportsFamily IMP, native host IMP or NULL, and source
      with release stores BEFORE installing patched_supports
  install supportsFamily class-locally as today
  install optional familyName only if this family installation succeeded
  leave supportsFamily:withFamilyArray:count: untouched

host_supports(self, fam):
  acquire-load native host IMP; if present, call unchanged native path
  otherwise acquire-load source
  if source == X86_INFO: obtain validated per-device snapshot; apply mask/cap
  otherwise NO
```

**Key conflict:** do not leave the current `!mHost` early return ahead of the LOD
leaf. x86 LOD must not depend on enabling x86 family labels, once x86 LOD execution
is separately cleared. LOD rejection must not block native family installation;
family rejection must not block a validated LOD override. `installed` means any
successful installation, not proof all requested hooks succeeded. Keep separate
leaf status in logs. Install once per process; failures require a new process,
not in-place env changes/retry with captured patched IMPs.

LOD getter ABI must be exactly `@encode(BOOL) + "16@0:8"` (`B` on ARM, `c` on x86),
with a nonnull encoding. Store its original IMP with release before replacing.
Use has_own_method + method_setImplementation only for owned methods, otherwise
class_addMethod with the original encoding; never replace an inherited Method.
The wrapper returns YES only for exact AP7_LOD=1, otherwise acquire-loads and
calls `BOOL (*)(id, SEL)` original, null => NO. Do not hook sampling/LOD intrinsics.

Both leaves run from the same single installer path; atomics alone do not make
two simultaneous installer threads safe. Preserve that single-owner lifecycle.

### Required log contract

Keep existing success/missing-predicate substrings for current script assertions;
append fields rather than renaming them. Proposed literal format strings:

```c
"installed supportsQueryTextureLOD patch requested=1 original=%s scope=%s\n"
// original above is the original method's ABI string, NOT a getter invocation
"supportsQueryTextureLOD not installing: reason=%s\n"
"installed supportsFamily patch max=%ld metal3=%d familyName=%d source=%s\n"
// source is native or x86-deviceinfo; report actual optional hook success
"missing hostSupportsFamily/supportsFamily; not installing\n" // preserve off path
"x86 deviceInfo fallback rejected: reason=%s\n"
"x86 deviceInfo host snapshot mask=0x%02x clamped=%u Metal3=0\n"
"x86 deviceInfo host snapshot unavailable: reason=%s\n"
"installation result family=%d lod=%d source=%s\n"
```

Log a validated snapshot only once per device. Do not log a requested flag as
successful installation. The x86 source's metal3 field must be 0 even when
AP7_METAL3=1. New invalid env values must neither install hooks nor read fields.

## 2. Concrete test/build patch sketches (NOT APPLIED)

### tests/patch_regression.m

Use a separate `--lod` invocation so global original IMPs / installed state are
never reset after a successful swizzle. AP7_TESTING makes lod_scope_supported
accept these mock classes; production layout/build gates must remain enabled.
The class-local getter installer is exercised even without any family methods.

```diff
--- a/tests/patch_regression.m
+++ b/tests/patch_regression.m
@@
-int main(void) {
+@interface TestLODBase : NSObject
+- (BOOL)supportsQueryTextureLOD;
+@end
+@implementation TestLODBase
+- (BOOL)supportsQueryTextureLOD { return NO; }
+@end
+@interface TestLODChild : TestLODBase @end
+@implementation TestLODChild @end
+@interface TestLODPeer : TestLODBase @end
+@implementation TestLODPeer @end
+@interface TestBadLOD : NSObject
+- (int)supportsQueryTextureLOD;
+@end
+@implementation TestBadLOD
+- (int)supportsQueryTextureLOD { return 0; }
+@end
+
+static int lod_regression(void) {
+    unsetenv("AP7_LOD");
+    unsetenv("AP7_X86_INFO_HOST");
+    SEL lod = @selector(supportsQueryTextureLOD);
+    IMP original = class_getMethodImplementation([TestLODBase class], lod);
+    const char *disabled[] = {"", "0", "true", "1junk"};
+    for (unsigned i = 0; i < sizeof(disabled)/sizeof(*disabled); ++i) {
+        setenv("AP7_LOD", disabled[i], 1);
+        CHECK(!install_on_class([TestLODChild class]));
+        CHECK(!has_own_method([TestLODChild class], lod));
+    }
+    setenv("AP7_LOD", "1", 1);
+    CHECK(!install_on_class([TestBadLOD class]));
+    CHECK(!has_own_method([TestLODChild class], lod));
+    CHECK(install_on_class([TestLODChild class])); // no host/family methods
+    CHECK(!install_on_class([TestLODChild class]));
+    CHECK(class_getMethodImplementation([TestLODBase class], lod) == original);
+    CHECK([[TestLODChild new] supportsQueryTextureLOD]);
+    CHECK(![[TestLODPeer new] supportsQueryTextureLOD]);
+    CHECK(!has_own_method([TestLODChild class], @selector(supportsFamily:)));
+    unsetenv("AP7_LOD");
+    CHECK(![[TestLODChild new] supportsQueryTextureLOD]); // original delegation
+    printf("PATCH LOD regression PASS checks=%u\n", checks);
+    return 0;
+}
+
+int main(int argc, const char **argv) {
     @autoreleasepool {
+        if (argc == 2 && !strcmp(argv[1], "--lod")) return lod_regression();
+        if (argc != 1) return 64;
         (void)apple7fix_init; // Do not invoke the production constructor.
+        unsetenv("AP7_LOD");
+        unsetenv("AP7_X86_INFO_HOST");
+        CHECK(!apple_family_from_mask(0, 1001));
+        CHECK(apple_family_from_mask(1, 1001));
+        CHECK(apple_family_from_mask(1, 1005));
+        CHECK(!apple_family_from_mask(1, 1006));
+        for (NSInteger f = 1006; f <= 1009; ++f) {
+            uint32_t bit = UINT32_C(1) << (f - 1005);
+            CHECK(apple_family_from_mask(bit, f));
+            CHECK(!apple_family_from_mask(bit, f - 1));
+        }
+        CHECK(!apple_family_from_mask(1u << 5, 1009)); // family9b != Apple9 proof
+        CHECK(!apple_family_from_mask(1u << 5, 1010)); // family9b != Apple10
+        CHECK(apple_family_from_mask(1u << 6, 1010));
+        CHECK(apple_family_from_mask(1u << 7, 1011));
+        CHECK(!apple_family_from_mask(1u << 8, 1005)); // unknown bits
+        for (NSInteger f = 1001; f <= 1009; ++f)
+            CHECK(apple_family_from_mask(63, f));
+        CHECK(!apple_family_from_mask(63, 1010));
+        CHECK(!apple_family_from_mask(63, 1011));
+        CHECK(!apple_family_from_mask(63, 1012));
+        CHECK(!apple_family_from_mask(63, 5001));
+        CHECK(!apple_family_from_mask(63, 5002));
+        CHECK(!apple_family_from_mask(63, -1));
         unsetenv("AP7_MAX_FAMILY");
```

Retain every existing helper-membership, cap, ABI, sibling, familyName, cache-leak
and repeat-install assertion. Additional v2 fixture tests must cover malformed
layout/encoding, unknown version, undersized object, missing Defined markers,
per-device cache separation, and undefined-before-defined reads. Test present
but wrong host ABI cannot select the fallback. Keep field-reader fixtures
separate from real driver loading; do not execute production raw readers on
arbitrary NSObject memory. A third fresh-process `--lod-owned` fixture should
exercise an owned getter and original-YES delegation, complementing the inherited
false-getter test above. Add it with the v2-owned-method implementation tests.

### Build prerequisites and build.sh sketch

Promote the v2-cleared fragment-query + CPU-encoded-ICB tests into
`tests/capability_exec_probe.m`, exposing **only** `lod-query|icb`. Preserve the
known-derivative, every-pixel check and ICB full-buffer sentinel/readback checks.
Do not import RT/functions/dynlib crash probes into the normal validation matrix.
This source does not exist in the current shared build: the following script
sketches depend on that integration, not a nonexistent current binary.

```diff
--- a/build.sh
+++ b/build.sh
@@
-for name in patch_regression family_array_probe gpu_stress; do
+for name in patch_regression family_array_probe gpu_stress capability_exec_probe; do
@@
 "$stage/patch_regression"
+"$stage/patch_regression" --lod
```

Keep three-architecture dylib compilation, signing and lipo checks unchanged.
build.sh compiles but does not run its x86 regression binary today; explicitly
run both x86 invocations later where Rosetta is already installed. Do not install
Rosetta to make the gate appear complete. No GPU work belongs in build.sh.

### tests/validate.sh

New rows use default Apple5 caps. Compare the off getter with a fresh unpatched
baseline, not a hard-coded NO on every possible future OS. On 26C91 the expected
baseline is 0. Both rows must execute the same verified fragment workload.

```diff
--- a/tests/validate.sh
+++ b/tests/validate.sh
@@
 clean=(env -u DYLD_INSERT_LIBRARIES -u AP7_MAX_FAMILY -u AP7_METAL3
-       -u AP7_FAMILYNAME -u AP7_DEBUG -u AP7_REQUIRE_MESH AP7_LOG="$logs/patch.log")
+       -u AP7_FAMILYNAME -u AP7_DEBUG -u AP7_REQUIRE_MESH
+       -u AP7_LOD -u AP7_X86_INFO_HOST AP7_LOG="$logs/patch.log")
@@
 run regression ./build/patch_regression
+run regression-lod ./build/patch_regression --lod
+run baseline-lod-caps ./build/d3dmetal_probe caps
+baseline_lod=$(sed -n 's/^supportsQueryTextureLOD=//p' "$logs/baseline-lod-caps.log")
+[[ $baseline_lod == 0 || $baseline_lod == 1 ]]
+run baseline-lod-exec ./build/capability_exec_probe lod-query
+run baseline-icb ./build/capability_exec_probe icb
+for lod in 0 1; do
+  lod_options=("DYLD_INSERT_LIBRARIES=$lib" "AP7_LOD=$lod")
+  run "lod-$lod-caps" "${lod_options[@]}" ./build/d3dmetal_probe caps
+  expected=$baseline_lod
+  if [[ $lod == 1 ]]; then expected=1; fi
+  grep -qx "supportsQueryTextureLOD=$expected" "$logs/lod-$lod-caps.log"
+  run "lod-$lod-exec" "${lod_options[@]}" ./build/capability_exec_probe lod-query
+  run "lod-$lod-icb" "${lod_options[@]}" ./build/capability_exec_probe icb
+done
```

Before shipping these rows, apply the timeout/health/error guard described in
section 4 to the common run helper. Also add a combined native experimental
family + AP7_LOD=1 row so independent success is not the only coexistence proof.
Existing native families() assumptions stay unchanged; do not run that
host-column-based checker against x86, which still lacks hostSupportsFamily:.

### tests/d3dmetal_validate.sh

Keep baseline/safe/experimental rows unchanged except sanitizing the new vars.
Add explicit on/off x86 rows, both at cap1009 with AP7_METAL3=1, so the Metal3
rejection is tested rather than merely left disabled. Run these rows only on the
validated 26C91 mask-63 target. A different host mask is an unsupported target
for these exact expected values, not permission to fabricate Apple9.

```diff
--- a/tests/d3dmetal_validate.sh
+++ b/tests/d3dmetal_validate.sh
@@
 clean=(env -u DYLD_INSERT_LIBRARIES -u AP7_MAX_FAMILY -u AP7_METAL3
-       -u AP7_FAMILYNAME -u AP7_DEBUG -u AP7_REQUIRE_MESH)
+       -u AP7_FAMILYNAME -u AP7_DEBUG -u AP7_REQUIRE_MESH
+       -u AP7_LOD -u AP7_X86_INFO_HOST)
@@
     "${clean[@]}" ./build/patch_regression-x86_64 > "$logs/x86_64-regression.log" 2>&1
+    "${clean[@]}" ./build/patch_regression-x86_64 --lod > "$logs/x86_64-regression-lod.log" 2>&1
@@
-  for mode in baseline safe experimental; do
+  modes=(baseline safe experimental)
+  if [[ $architecture == x86_64 ]]; then modes+=(x86-info-off x86-info-on); fi
+  for mode in "${modes[@]}"; do
@@
     if [[ $mode == experimental ]]; then
       options+=(AP7_MAX_FAMILY=1009 AP7_METAL3=1)
     fi
+    if [[ $mode == x86-info-off || $mode == x86-info-on ]]; then
+      enabled=0
+      if [[ $mode == x86-info-on ]]; then enabled=1; fi
+      options+=(AP7_MAX_FAMILY=1009 AP7_METAL3=1 "AP7_X86_INFO_HOST=$enabled")
+    fi
@@
-      # This driver slice lacks hostSupportsFamily:. Never invent host support.
-      if grep -q 'hostSupportsFamily: ABI=MISSING' "$logs/$architecture-$mode-caps.log"; then
+      # Read-only field fallback does not add a synthetic host selector.
+      if [[ $mode == x86-info-on ]]; then
+        grep -q 'hostSupportsFamily: ABI=MISSING' "$logs/$architecture-$mode-caps.log"
+        grep -q 'Apple5=1 Apple7=1 Apple9=1 Metal3=0 Metal4=0' "$logs/$architecture-$mode-caps.log"
+        grep -q 'installed supportsFamily patch.*source=x86-deviceinfo' "$logs/$architecture-$mode-patch.log"
+        grep -q 'x86 deviceInfo host snapshot mask=0x3f clamped=1009 Metal3=0' "$logs/$architecture-$mode-patch.log"
+      elif grep -q 'hostSupportsFamily: ABI=MISSING' "$logs/$architecture-$mode-caps.log"; then
         grep -q 'Apple5=1 Apple7=0 Apple9=0 Metal3=0 Metal4=0' "$logs/$architecture-$mode-caps.log"
         grep -q 'missing hostSupportsFamily/supportsFamily; not installing' "$logs/$architecture-$mode-patch.log"
       fi
```

The on/off rows also execute the existing arguments/addresses/wave/rwtexture/BC
samples because they are inside the existing sample loop. Add a separate x86
default-cap row with AP7_X86_INFO_HOST=1 but no AP7_MAX_FAMILY: Apple5 must remain
the cap. A cap1011 row must still reject Apple10/11 for observed mask63.
The existing caps printout omits Apple1..4 and Apple6/8/10/11: add a small complete
Apple1..11 + Metal3/4 inventory before claiming all individual families passed.
The pure mapper tests complement but do not replace that runtime inventory.

Once x86 LOD is independently cleared, build capability_exec_probe-x86_64 and
add LOD on/off + full readbacks with family fallback off, on, and combined. Until
then keep x86 LOD out of production's allowed scope and report it as unavailable,
not a passing native-to-x86 inference. Invalid-layout/flag rows must retain
baseline family behavior and log rejection, never crash.

## 3. Documentation edits to integrate with implementation

### README.md

- Add AP7_LOD=1 and AP7_X86_INFO_HOST=1 to lines 70-73, both off by default,
  exact-one only, with verified architecture/build scope.
- Keep Apple5/1005 as default. Explain x86 fallback additionally needs an explicit
  higher cap; AP7_METAL3=1 never manufactures x86 Metal3 host knowledge.
- Replace the unconditional x86-unmodified statement at lines 100-102 with
  default-off behavior plus the guarded opt-in. Mention raw private state is
  read, not rewritten, and labels still do not implement missing features.
- Add fragment LOD execution and CPU-encoded compute ICB as narrow verified
  subsets, with links to dated evidence; ICB needs no knob. No full-support claim.
- Mark previous 31/38-check totals as historical. Publish new totals only after
  actual integrated matrix runs, with 26C91/source hashes and architecture.

### D3DMETAL.md findings table / inventory

Add rows, not blanket replacements for capability semantics:

| Feature | Execution evidence | Integrated behavior / limit |
|---|---|---|
| Fragment LOD query | Controlled derivative case returns clamped/unclamped LOD 2 at 16 pixels; explicit mip2 sample 0.3 | Getter stays original by default; AP7_LOD=1 opt-in only within cleared scope. Other types/stages/samplers not implied. |
| CPU-encoded compute ICB | One indirect dispatch produces exactly 7,10,13,16 | No patch required; GPU-written ICB and indirect rendering remain unproven. |
| x86 host Apple-family source | Validated mask63 describes Apple1..9 | AP7_X86_INFO_HOST=1 + cap1009 can expose these labels; Metal3 remains NO. |

Qualify lines 43-44: LOD is **unadvertised by baseline getter despite selected
working execution**. Keep dynamic/render libraries, function pointers, RT and
mesh limits explicit. Update lines 50-53 and 78-82 conditionally after merge:
the old no-extra-getter / always-unmodified-x86 statements become outdated with
the new opt-ins. D3DMetal and games remain untested; selected prerequisites do
not prove backend startup or rendering compatibility.

### VALIDATION.md

Add a dated current-target section: macOS 27.3.1/26C91, observed source hashes,
current driver image UUID(s), architectures and configuration. Keep original
26C62 results labeled historical. State **earlier matrix needs rerun**; do not
carry original PASS counts into 26C91. Record the new per-row status and explicit
unsupported/skipped reasons. Include the hang warning below adjacent to GPU
health claims, not just in an appendix.

## 4. 26C91 re-validation checklist (future execution, not performed here)

1. **Coordinate with both running agents first.** Do not overlap their GPU
   probes or edit their experiment directories. Freeze and hash merged sources,
   OS build, architecture, driver UUID and verification scope.
2. **Guard the validation runner before GPU tests.** Each workload is a fresh
   isolated process; use remote Python subprocess timeout=30, kill/reap its
   process group on timeout, and collect ioreg before/after each invocation.
   No named-case retries. Keep stdout/stderr and return code in durable evidence.
   Snapshot failure is not a healthy GPU result. Stop on timeout, recovery delta,
   explicit command-buffer error, GPU Hang Error, or bad readback.
3. **Check errors as well as counters.** The mesh classic-draw attempt returned
   kIOGPUCommandBufferCallbackErrorHang with recoveryCount=0
   (`tests/exp-mesh/REPORT.md:39-51`). Require command completion + nil error in
   every probe, and reject explicit `GPU Hang Error`, `kIOGPUCommandBufferCallbackErrorHang`,
   `MTLCommandBufferErrorDomain` errors or noncompleted status even if process
   exit is 0. Counter zero alone is never an acceptance criterion. Preserve the
   full error domain/code and do not reinterpret SKIP=77 as executed PASS.
4. Run **bash ./build.sh** on the Mac: warnings-as-errors, universal
   arm64/arm64e/x86_64 dylib, ad-hoc sign/strict verify, lipo checks. No GPU work
   in this step. Linux-only syntax checks are not macOS runtime proof.
5. Run native **./build/patch_regression** and **--lod**. Run x86 equivalents
   **./build/patch_regression-x86_64** and **--lod** only if Rosetta is already
   installed. Add fresh-process owned-LOD and field-reader fixtures from v2;
   verify malformed/missing/unknown metadata, bit5 != Apple10, atomic per-device
   snapshot isolation, no wrong-ABI fallback, superclass/sibling isolation.
6. Run **bash ./tests/validate.sh** with sanitized AP7 variables, including new
   LOD on/off rows and the combined native experimental-family/LOD row. Verify
   native family semantics unchanged, default1005, invalid-cap fallback,
   membership helper untouched, familyName local and ten fresh-process starts.
7. Run **bash ./tests/d3dmetal_validate.sh**: existing architecture/sample matrix
   plus x86 off/on/default-cap/cap1011 rows. On the verified mask63 target require
   on+cap1009 Apple9=YES/Metal3=NO; off remains Apple5-only. Separately run cleared
   LOD and CPU-ICB checked execution rows on each evidenced architecture.
8. **Strict mesh remains unsupported, exit 77.** Run metal3render_test with
   AP7_REQUIRE_MESH=1 under default and experimental/combined settings through
   the guarded supervisor; require the known inherited-base detection before
   any mesh draw. Check the raw exit is 77, not a wrapper's converted status.
   Do not repeat direct/indirect/classic-with-mesh crash/hang experiments.
9. **GPU stress baseline/safe/experimental:** inspect each run's command status,
   full-buffer checks, explicit errors, before/after counters and completion
   deadlines. Existing validate.sh includes these three stress configurations;
   verify their separate logs rather than duplicating submissions just to
   increase counts. Add combined-option stress only after the preceding rows
   pass and GPU use is coordinated.
10. Compare defaults without new flags to the pre-merge candidate on **26C91**;
    record that no RT/dynamic-library/function-pointer getter changed and no
    private fields were written. Update documentation with actual results,
    skips, totals and evidence paths; leave full Apple9/Metal3 unclaimed.

## Merge order / stop conditions

1. Collect final v2 contracts and permit only proved scope; reject incompatible
   private layout or uncertain initialization ordering.
2. Land pure mask mapper + mock tests and separate optional-feature installer
   outcomes; preserve native family behavior and old log substrings.
3. Integrate LOD leaf, then x86 read-only fallback/cache; resolve the shared
   early-return/installed-flag conflict in one owner-controlled edit.
4. Integrate productionized execution tests/build recipes, sanitized matrices,
   per-invocation timeout/health/error guards and documentation together.
5. Run the checklist once GPU contention ends; only then accept/release.

Remaining risks: getter-wide LOD advertisement exceeds current fragment-subset
proof; private x86 layout is unsupported ABI; caching can freeze early or stale
state; family expansion changes other capability caches. None of these wins
implements mesh/RT/function tables or proves full Metal3/D3DMetal compliance.
