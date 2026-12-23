# Mesh encoder investigation — 2026-12-23

## Verdict: NO-PATH (bounded to the inspected and tested paths)

Connected successfully using `devbox-profile work ssh -T wino -- /bin/sh -s`.
The machine now reports **macOS 27.3.1, build 26C91**, not the older 27.3/26C62
documented in the repository. See `manifest.json:2`.

All remote files were created under
`/Volumes/devbox/workspace/gpupatch/build/exp-mesh/`. The shared patch and system
driver were not edited. Local source and retrieved evidence are under
`tests/exp-mesh/`. These are ordinary Objective-C runtime/shell observations,
not REA decompilation or protocol inspection.

## Observations

1. Both normal encoding and parallel encoding's child use
   `AppleParavirtRenderCommandEncoder`, inheriting through
   `PGSerializerRenderCommandEncoder` to `_MTLCommandEncoder`.
   Neither concrete class supplies a mesh draw override in its own method list.
   Pipeline creation returns `AppleParavirtRenderPipelineState`.
   Full class/method dumps: `baseline-dump.log`, `expanded-dump.log`.
2. With the experiment copy of the existing family patch, queries report
   Apple9=1 and Metal3=1, but the mesh implementations remain base methods:
   direct `drawMeshThreadgroups:` = `0x1968fe118`, indirect = `0x1968fe1d0`,
   `drawMeshThreads:` = `0x1968fe174`, `setMeshBuffer:offset:atIndex:` =
   `0x1968fe0d0`, and `setObjectThreadgroupMemoryLength:atIndex:` =
   `0x1968fe0c0`. These are session-specific addresses, not patch offsets.
   See `expanded-selected-methods.log:1-16`.
3. Parallel child + direct mesh draw: SIGSEGV, return code -11, immediately
   after entering the draw (`baseline-parallel.log`, `baseline-parallel.json`).
4. Indirect mesh draw: SIGSEGV, return code -11
   (`baseline-indirect.log`, `baseline-indirect.json`). The retained report
   `crashes/expmesh_probe-2026-12-23-133430.ips:47` records recursion in
   `-[_MTLCommandEncoder drawMeshThreadgroupsWithIndirectBuffer:indirectBufferOffset:threadsPerObjectThreadgroup:threadsPerMeshThreadgroup:]`,
   with recursion depth **104372**, 104377 original frames, and stack-guard
   `EXC_BAD_ACCESS` / `KERN_PROTECTION_FAILURE`. No separate parallel-draw crash
   report was available when evidence was collected; its precise stack is unknown.
5. Mesh pipeline + classic `drawPrimitives:` reaches submission but fails:
   command status 5, `MTLCommandBufferErrorDomain` code 2,
   `kIOGPUCommandBufferCallbackErrorHang`. Center and corner both remain the
   initial magenta BGRA `(255,0,255,255)`, rather than red center / blue corner.
   See `baseline-classic.log:9-10`. This is not a fallback implementation.

## Safety and coverage

Each process ran once with Python `subprocess.run(..., timeout=30)` and before/
after `/usr/sbin/ioreg -l -w0 | grep recoveryCount` snapshots. None timed out.
Every snapshot, including `final-ioreg.log`, recorded recoveryCount=0 and
lastRecoveryTime=0; nevertheless the classic draw returned an explicit GPU Hang
Error. Zero counters must not be described as proof that no hang occurred.

All three draw experiments were baseline only. Further GPU submissions stopped
after the hang error. The expanded-family run was inventory only: no command
buffer was submitted. `drawMeshThreads:` was inventoried but not executed.
No working path or candidate mesh execution swizzle was found or claimed.

## Integration conclusion

There is **no supported minimal change to apple7fix.m** from this experiment.
Do not redirect mesh draws to the indirect selector or to classic draws.
The proven missing piece is concrete guest mesh command encoding, including
mesh/object resource binding support; successful pipeline creation does not
establish usable mesh pipeline execution. Transport/backend support remains
unknown because it was not inspected. A real implementation would need a
supported guest serializer/backend path or a substantial shader translation
layer, not another capability getter override.

Sources: `runtime_probe.m`, `run_once.py`. `apple7fix-exp.m` is the unmodified
remote shared-source snapshot used solely to build the experimental family-label
dylib. `manifest.json` records source SHA-256 hashes. The experimental dylib and
probe executable remain on the Mac; no candidate execution patch was produced.
