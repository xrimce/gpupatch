# Compute on wino — macOS 27.3.1 / 26C91

**GPU-generated compute dispatch and render draw both executed.** Measured sustained FP32 throughput strongly favors hardware-backed paravirtual execution. No incorrect readbacks observed.

Sources: `compute_main.mm` (case names below), `compute_runner.py`, `compute_run.sh`. Raw logs on wino: `/Volumes/devbox/workspace/gpupatch/build/exp-discovery/compute_<case>.log` unless noted. No injected library. Python launched a fresh process per case, timeout 60 s including performance runs. `recoveryCount` stayed 0 and sampled memory pressure stayed 1 before/after each; no timeout. Successful cases required completed command buffers and checked values. Buffer outputs started as all-one bits unless seeded explicitly. Except for timings, these are single-run results.

## 1. NEW — sustained FP32 and copy rates

| Case | Cold | Warm 1 | Warm 2 | Warm 3 |
|---|---:|---:|---:|---:|
| `fma` ms | 28.157 | 10.472 | 10.369 | 10.373 |
| TFLOPS | 2.441 | 6.562 | 6.628 | 6.625 |
| `blit` ms | 64.387 | 21.128 | 20.932 | 20.769 |
| Payload GB/s | 33.353 | 101.643 | 102.593 | 103.398 |

Monotonic wall time from commit through completion, excluding setup and CPU verification. `fma`: 2,048 groups × 1,024 threads × 2,048 iterations × 8 FP32 lanes × 2 operations per FMA = 68,719,476,736 nominal FLOPs. Two independent float4 recurrences with runtime multipliers. All 16,777,216 floats per run matched CPU `fmaf` exactly (`first=468.433533 last=473.475586 bad=0`). `blit`: eight 256 MiB copies between the same shared buffers per run; full final `memcmp=0` each time. Counting both reads and writes gives ~205 GB/s nominal traffic, not measured DRAM bandwidth.

Warm median 6.625 TFLOPS is plausible for an M4 Pro-class GPU and far above expected ordinary guest CPU FP32 fallback. Copy rate alone is less diagnostic on unified memory. Host GPU configuration, clocks, scheduling and native baseline unknown; no claim of a precise fraction of peak or direct hardware identification.

## 2. NEW — GPU-written indirect command buffers

- `icb`: generator kernel received the ICB via argument buffer and read **73** from a separate buffer. It encoded `concurrent_dispatch_threads` with group width 32. A second encoder in the same command buffer executed that command with inherited pipeline and buffers. All 73 words matched `700+i`; `icb 700 772 guard=ffffffff`. The partial group stopped exactly where requested.
- `draw`: analogous GPU-encoded triangle with vertex count 3. Render execution changed all 16 R32Float pixels from clear value −1 to 37. No CPU encoding of individual ICB commands in either test.

## 3. NEW — contended integer atomics

- `atomic`: 400 × 256 threads, eight device counters seeded at 17. All eight ended at **12,817**, net 102,400 increments. Each of 400 threadgroup-local counters went from 0 to **256**, with barriers before and after contention.
- `texture`: 102,400 atomic adds to four R32Uint texels seeded `3 4 5 6` yielded **25603 25604 25605 25606**. These cases test relaxed addition, not ordering guarantees for unrelated loads.

## 4. CONFIRMS — limits; NEW — 128 argument slots

| Case | Evidence |
|---|---|
| `limit` | 1,024 threads with 32,768 bytes dynamic threadgroup memory. Wrote the final 1,024 words of that allocation, synchronized, read in reverse. All values `1024..1` correct. |
| `threadsOver`, `memOver` | **DEAD-END for execution:** Metal API Validation stopped encoding with assertions `1025 ... must be <= 1024` and `length(32784) must be <= 32768.` Both subprocesses returned −6 (SIGABRT), no NSError. Neither invalid workload was submitted. |
| `alloc1`, `alloc4` | Separate shared allocations returned lengths 1,073,741,824 and 4,294,967,296. GPU blit fills changed first/last words from `ffffffff` to `11111111` / `22222222` on both. No allocation failure. Only endpoints touched; full residency and the advertised 7,516,192,768-byte maximum remain unverified. |
| `slots` | Tier 2 (raw enum 1), `maxArgumentBufferSamplerCount=96`. Argument encoder bound **128 sampler slots and 128 separate textures**. Alternating two sampler states selected mip 0/1. All 128 samples matched `i+1+1000*(i%2)`; indices 0,95,96,127 returned `1 1096 97 1128`. Slot count can exceed 96 with reuse. This does not establish support for 97 distinct live sampler states. |

## 5. NEW — strict binary archive reload

`write`: added compute pipeline functions and serialized `compute_cache.bin`, **6,179 bytes**. `load`: fresh process recreated the function descriptor, attached the disk archive, required `MTLPipelineOptionFailOnBinaryArchiveMiss`, created the pipeline and executed it. All 32 words matched **170..201**. This proves the archive workflow for this pipeline; source was still used to make the function. No startup speedup measured.

## 6. NEW — SIMD, quad and cooperative matrix execution

- `compute_simdb.log` (case `simd`): width 32. Every lane `i` returned ballot popcount **11** for `i%3==0`, shuffle-down/up rotation `(i+1)%32`, quad shuffle `i^1`, and quad sum `16*floor(i/4)+6` (6,22,38,54,70,86,102,118). First/last tuples `11,1,1,6` and `11,0,30,118`. Earlier `compute_simd.log` was a source error (`get_mask`, MTLLibraryErrorDomain 3); the executed version casts the vote to `ulong`.
- `matrix`: one SIMD group ran `simdgroup_multiply` on FP32 8×8 matrices `A=1..64` row-major and `B=ones+identity`. All 64 results matched `37+72*row+column`, first row **37..44**, last **541..548**.

## 7. NEW — MPS GEMM; Core ML UNTESTED

`mps`: device `MPSMatrixMultiplication` 4×4 FP32 output exactly matched the CPU triple loop:

```text
 41  51  33  29
 97 123  93  77
153 195 153 125
209 267 213 173
```

No ready model in the experiment inputs. No Core ML placement inference from MPS.

## 8. CONFIRMS — disjoint compute results under queued and concurrent dispatch

`two`: committed two command buffers on one queue before waiting. Independent outputs **0..1023** and **2000..3023**. `eight`: eight concurrent-type compute encoders opened and ended successively on one command buffer. `parallel`: eight independent dispatches inside one `MTLDispatchTypeConcurrent` encoder. Both passed all 8,192 words: buffer `i` contained `2000*i..2000*i+1023`, ending at **15023**. Metal permits one active ordinary compute encoder per command buffer. These tests establish correct results, not physical overlap.

Best compute discovery: GPU-written ICB dispatch and draw both executed correctly — compute_icb.log (700..772, guard ffffffff) and compute_draw.log (16 pixels × 37).
