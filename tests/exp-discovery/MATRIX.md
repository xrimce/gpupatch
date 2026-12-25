# Matrix and argument buffers — wino, macOS 27.3.1 / 26C91

**128 distinct argument-buffer samplers worked despite a reported maximum of 96. MPS also wrote all four output matrices when asked for two. Explicit two-matrix views fixed the latter in three runs.**

Sources: `matrix_main.mm`, `matrix_runner.py`, `matrix_run.sh`. Raw logs in `/Volumes/devbox/workspace/gpupatch/build/exp-discovery/` on wino. Each case ran in a fresh process, Python timeout 60 s. `recoveryCount` stayed 0 before and after every probe. No hangs. Execution passes required Metal status 4 (completed) and checked readback from all-one sentinel outputs. Single runs except where specified.

## NEW — MPS batch selection and verified workaround

Four 64×64 FP32 matrices per buffer, 16,384 bytes per matrix. SDK definitions of `batchStart` and `batchSize` are in `matrix_headers.log`. Every submitted case completed with status 4.

| Evidence | Request | Readback |
|---|---|---|
| `matrix_batch.log`, `matrix_batchb.log` | start 1, size 2, descriptor count 4 | Both runs changed all 8,192 guard words. Detailed repeat: all four matrices matched their own CPU products, 4,096/4,096 each. First values −79, 182, −307, 366. |
| `matrix_prefix.log` | start 0, size 2, descriptor count 4 | Same four complete products. This also occurs with a zero start. |
| `matrix_full.log` | start 0, size 4 | All 16,384 values correct on three runs. |
| `matrix_window.log` | start 0, size 2, descriptor count 2, offset 16,384 bytes | All 8,192 requested values exact, first 182 and last −37. All 8,192 outside words still `0xffffffff`, three runs. |

For this shape, construct **all three** `MPSMatrix` views with `initWithBuffer:offset:descriptor:`, offset `first * matrixBytes`, descriptor `matrices` equal to the requested count, then use `batchStart=0`. The discrepancy was inside the four-matrix allocation. These results do not identify whether MPS or the virtual device caused it.

## NEW — distinct sampler and resource indexing

- `matrix_s96.log`, `matrix_s128.log`: `maxArgumentBufferSamplerCount=96`. Created 96 then 128 live configurations in separate processes, `supportArgumentBuffers=YES`, `lodMinClamp=i/32`, linear mip filtering. The 128 case had **128 different GPU resource IDs**. A single argument buffer indexed a shared R32Float texture with constant mip values 0, 32, 64, 96, 128. Sampling at explicit level 0 produced exactly `i` for every slot, including `95:95 96:96 127:127`, `bad=0`. This resolves the earlier two-state reuse question for this device and process. The SDK defines the advertised count per app; 128 is an observation, not a portable guarantee.
- `matrix_slots.log`: one argument buffer, 256 distinct buffers and 256 distinct 4×4 R32Uint textures. All 256 pairs matched `(17*i+3, 1006+16*i)`. Selected values: `0:3,1006 95:1618,2526 96:1635,2542 127:2162,3038 255:4338,5086`.
- `matrix_nested2.log`, `matrix_nested3.log`: argument encoders nested through device pointers, root → leaf and root → middle → leaf, then data buffer. All 256 values matched `17+3*i` in each case, endpoints **17, 782**.

## NEW — SIMD-group matrix kernels

| Evidence | Result |
|---|---|
| `matrix_fp16.log`, `matrix_bf16.log` | FP16 and BF16 8×8 multiply-accumulate with nonzero addend, threadgroup loads and store. All 64 outputs per type matched CPU exactly, `first=-12 last=12 bad=0`. Small integer-valued operands test arithmetic, not rounding edge cases. |
| `matrix_tile.log` | FP32 64×64×64 GEMM via 64 SIMD groups, each accumulating eight 8×8 tile products. Stride 72 floats, transpose flag on B load and result store, output `(A Bᵀ)ᵀ`. All 4,096 values exact, `first=-58 last=23 sum=4191 bad=0 guards=512`; every padding word preserved. |

### DEAD-END — unavailable variants and tensor compiler

- `matrix_i8.log`, `matrix_i16.log`: MTLLibraryErrorDomain 3, `static_assert failed due to requirement 'is_simdgroup_matrix_element_v<char>'` and corresponding `<short>`, `invalid element type 'T' for 'simdgroup_matrix'`. The toolchain's `metal_simdgroup_matrix` constrains multiply-accumulate to floating-point elements.
- `matrix_packed.log`, `matrix_transpose.log`: MTLLibraryErrorDomain 3, `use of undeclared identifier 'simdgroup_load_packed'` and `use of undeclared identifier 'simdgroup_transpose'`. The working load/store overloads take a final Boolean transpose argument.
- Toolchain headers include `metal_tensor`, `metal_cooperative_tensor`, `metal_simdgroup_matrix`; no separate `cooperative_matrix` API found. `matrix_coop.log`: buffer-backed MetalPerformancePrimitives `matmul2d`, 64³, cooperative destination, failed pipeline compilation with `CompilerError` 2, `error: unsupported deferred-static-alloca-size function body` and `error: expression could not be resolved to a constant at device compile time`. `matrix_direct.log`: direct tensor destination also failed with the latter error. `matrix_tiny.log`: 8³ rejected earlier by the descriptor size static assertion in `MPPTensorOpsMatMul2dImpl.h:9518`, MTLLibraryErrorDomain 3. No cooperative tensor execution established. Prior standalone `MTLTensor` creation failed with `Device does not support Metal 4.` (`tensor.log`).

## NEW — 512³ FP32 MPS GEMM and timestamps

Each run checked every column of rows 0, 95, 256 and 511 against a CPU dot product (2,048 comparisons, zero mismatches). Wall time covers commit through wait. Nominal TFLOPS = `2 × 512³ / seconds / 10¹²`.

| Log | Operation | First / last | Cold ms | Warm ms | Warm TFLOPS |
|---|---|---:|---:|---|---|
| `matrix_mps.log` | AB | 0 / 188 | 4.996750 | 0.535208, 0.548625 | 0.50155, 0.48929 |
| `matrix_ta.log` | AᵀB | −61 / −97 | 4.917083 | 0.593292, 0.551625 | 0.45245, 0.48663 |
| `matrix_tb.log` | ABᵀ | 231 / −89 | 5.085625 | 0.574834, 0.539083 | 0.46698, 0.49795 |

`GPUStartTime`/`GPUEndTime` were positive and increasing. AB warm intervals `1670.084639750..1670.085107292` and `1670.086107042..1670.086596875` gave 0.467542 and 0.489833 ms, slightly below wall time. The custom tiled compute kernel reported 4.443125 ms vs 4.570166 ms wall. These are command-buffer intervals, not isolated arithmetic timings.

**CONFIRMS — descriptor only:** `matrix_desc.log` returned `32768x32768 bytes=4294967296` for FP32 at 131,072 bytes/row. No allocation or maximum executable size inferred.

## DEAD-END — residency and sparse textures

- `matrix_resident.log`: labeled `MTLResidencySetDescriptor` with `initialCapacity=4` returned `set=0 error=(null)`. No set to add or commit.
- `matrix_headers.log`: `MTLTextureDescriptor` exposes `placementSparsePageSize`; `isSparse` is read-only on the texture. No non-placement descriptor flag found. The earlier `sparse.log` already used `MTLHeapTypeSparse` and asserted during heap creation before texture creation. No retry of that failed path; resident versus unmapped sampling remains unverified.

Best matrix/buffer discovery: 128 distinct sampler states produced 128 exact mip-ramp readbacks despite a reported limit of 96 — matrix_s128.log (`distinct=128`, `status=4`, `bad=0`).
