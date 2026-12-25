# wino — public API execution results

Raw logs and clips: `/Volumes/devbox/workspace/gpupatch/build/exp-discovery/` on wino. Sources here: `video.m`, `gpu.m`, `runner.py`, `run.sh`. No injected library. Each probe ran in its own process with a 60 s timeout; `recoveryCount` stayed 0 before and after every invocation. No timeouts. One sparse allocation process aborted; that line stopped.

## 1. NEW-DISCOVERY — VideoToolbox AV1 decode: HW

`video.m` used compressed AVAssetReader samples from 320×240 15 fps `testsrc2` clips (`gen-av1.log`, SVT-AV1 Main 8-bit 4:2:0; `gen-hevc.log`, HEVC control). Require sets enable + require; allow sets only enable; disable sets both false. Times include feeding, luma checksums and draining, exclude session creation. Single runs, not benchmarks.

| Log | Create OSStatus | Frames | ms | HW property OSStatus/value |
|---|---:|---:|---:|---|
| av1-requireb.log | 0 | 15/15 | 23.69 | 0/1 |
| av1-allowb.log | 0 | 15/15 | 23.24 | 0/1 |
| av1-disableb.log | -12906 | — | — | — |
| hevc-requireb.log | 0 | 15/15 | 18.93 | 0/1 |
| hevc-allowb.log | 0 | 15/15 | 20.74 | 0/1 |
| hevc-disableb.log | 0 | 15/15 | 18.93 | -12900/unknown |

`av1-requireb.log`: `codec=61763031 AV1=1`, 15 distinct luma checksums from `0.0000 320x240 Y=9ec0af9c` to `0.9333 320x240 Y=705798ce`; `finish=0 wait=0`. No AV1 software decoder found by this VT configuration. HW is VT's classification inside the VM. Earlier unsuffixed logs are invalid: empty leading sample, codec 0, -12902 even on HEVC. The corrected probe skips zero-sample buffers.

Next: enable hardware on the application's AV1 VT session and test Main 10 at 1080p with the same callback and property checks. Keep an independent fallback for session creation failures.

## 2. NEW-DISCOVERY — compute clamped LOD tracks runtime samplers despite getter 0

`gpu.m dynamic`, `dynamic.log`: `lod=0`, `status=4 pairs=0.75 0 / 2.5 0`. Same pipeline and 8×8 mipmapped texture, two dispatches changing sampler minimum from 0.75 to 2.5, separate sentinel-initialized output ranges. Each pair is clamped/unclamped. `lod.log` also returned 1 for a constexpr minimum of 1. This proves runtime clamp behavior; no nonzero implicit derivative result demonstrated.

Next: add the two runtime sampler pairs as a compute regression beside fragment LOD tests, requiring completed status and both exact pairs.

## 3. CONFIRMS-KNOWN — advertised render and filter features execute

`gpu.m`, getters all 1, command buffers completed (`status=4`).

| Log | Operation | Readback |
|---|---|---|
| pull.log | pull interpolation at pixel center | 0.0625 0.1875 0.3125 0.4375 |
| bary.log | second barycentric weight | 0.0625 0.1875 0.3125 0.4375 |
| rog.log | raster order group color fetch/increment, seven overlapping instances | 7 7 7 7 |
| filter.log | R32Float linear sample centered on 2,4,8,10 | 6; width 4 |
| msaa.log | R32Float 4× resolve of sample IDs 0–3 | 1.5 1.5 1.5 1.5 |

## 4. DEAD-END — resource creation and counters

- `gpu.m resident`, `resident.log`: `set=0 (null)`; no residency set to commit.
- `gpu.m tensor`, `tensor.log`: shared float32[4] creation failed, MTLDeviceErrorDomain 1, `Device does not support Metal 4.`
- `gpu.m counter`, `counter.log`: no counter sets enumerated, `no timestamp set`; no read possible through this path.
- `gpu.m sparse`, `sparse.log`: placement-only assertion during sparse heap creation, process rc -6 before texture creation. Sparse texture execution and placement sparse buffers remain unverified.
- `runner.py ane`, `ane.log`: no matching Neural Engine service visible in guest IOService inventory (grep rc 1).

Private selector audit not performed. SupportFlags2024/2025 meanings UNRESOLVED; no bit assignments inferred.

Best new discovery: AV1 hardware-required decode delivered 15 distinct frames in 23.69 ms — av1-requireb.log
