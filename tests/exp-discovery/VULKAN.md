# Vulkan on wino — macOS 27.3.1 / 26C91

**The historical Apple Paravirtual device advertised 94 device extensions. All 17 enabled by RE6 DXVK appear in that list.** No live MoltenVK ICD was available for this pass. The live headless results below are from Chrome's CPU SwiftShader ICD. No hidden or broken paravirtual GPU feature was established by execution.

Logs: `/Volumes/devbox/workspace/gpupatch/build/exp-discovery/vulkan_*.log`. Each live test ran in its own process with Python timeout 60 s. `recoveryCount` was 0 before and after each, no hangs. Direct ICD loading worked over SSH. No installs.

## DEAD-END — live MoltenVK comparison

CrossOver's previously recorded x86_64 `/Applications/CrossOver.app/Contents/SharedSupport/CrossOver/lib64/libMoltenVK.dylib` is gone from that path. No alternate bundle or Homebrew MoltenVK library was found. See `vulkan_paths.log`, `vulkan_cx_absent.log`, `vulkan_brew_absent.log`. There is no current two-ICD MoltenVK diff. Re-run `bash tests/exp-discovery/vulkan_run.sh` when the bundle is available; it detects the two paths, builds for the corresponding architecture and runs the same tests. The sparse case currently queries format support only.

## CONFIRMS — historical CrossOver MoltenVK inventory

`vulkan_historical.log` includes the full original `../exp-gl3/moltenvk-query.log` list and selected `../exp-cx/re6-fix/dxvk-debug.log` lines. **16 instance, 94 device** extensions. DXVK reported `Apple Paravirtual device`, Vulkan **1.2.290**, driver **0.2.2018**. The archived query lacks instance version, vendor/device IDs, conformance version, subgroup properties and timestamp period.

| Capability | Historical GPU evidence | Live GPU execution |
|---|---|---|
| Geometry, tessellation, dual-source blend, depth clamp | Direct feature query `1,1,1,1`; logicOp=0 | Untested |
| Timeline semaphore | `VK_KHR_timeline_semaphore` listed and enabled by DXVK; DXVK printed `timelineSemaphore=0` | Untested |
| Ballot/shuffle | `VK_EXT_shader_subgroup_ballot`, `VK_EXT_shader_subgroup_vote`, `VK_EXT_subgroup_size_control`, `VK_KHR_shader_subgroup_extended_types`; shuffle bit unknown | Untested |
| Float16/Int8 | `VK_KHR_shader_float16_int8`, `VK_KHR_shader_float_controls`, 8/16-bit storage listed; arithmetic bits unknown | Untested |
| Timestamps | KHR and EXT calibrated timestamps listed; queue valid bits unknown | Untested |
| Descriptor indexing, robustness | `VK_EXT_descriptor_indexing`, `VK_EXT_robustness2`, `VK_EXT_image_robustness` listed; individual support bits unknown | Untested |
| Additional leads | `VK_EXT_shader_atomic_float`, `VK_EXT_fragment_shader_interlock`, `VK_KHR_fragment_shader_barycentric`, `VK_EXT_transform_feedback`, `VK_KHR_buffer_device_address` | Untested |
| Sparse binding/residency | Core feature bits absent from prior capture; extension list cannot decide this | Untested |
| Mesh, ray tracing, descriptor buffer, cooperative matrix | No EXT/NV mesh, KHR ray tracing pipeline, acceleration structure or ray query, EXT descriptor buffer, KHR/NV cooperative matrix in captured list | No advertised path |

**NEW — DXVK cross-check.** `enabled 17 missing set()` for device extensions. `VK_KHR_win32_surface` on Wine's instance side is absent from the direct Mac list, which includes `VK_EXT_metal_surface` and `VK_MVK_macos_surface`. DXVK printed tessellation and dual-source blend as 0 where the direct physical-device query returned 1. Thus DXVK's enabled-feature log cannot establish that the physical device lacks timeline semaphores or other features shown as 0. The priority retest is a direct timeline query and counter readback.

DXVK reported one **14,336 MiB** device-local heap. Type 0 `0x1` device local; type 1 `0xf` device local + host visible/coherent/cached; type 2 `0x11` device local + lazily allocated. These share one heap; the capacities are not additive.

## NEW — live SwiftShader CPU control

`vulkan_swift_inventory.log`: direct arm64 `libvk_swiftshader.dylib`, **SwiftShader Device (LLVM 10.0.0)**, type 4 CPU, instance/device **1.3.0**, driver 20971520 (5.0.0), vendor `0x1ae0`, device `0xc0de`, conformance **1.3.3.1**. **14 instance, 84 device** extensions; full lists, core feature fields, Vulkan 1.2 descriptor-indexing bits and float-control fields in log. The 1.2 aggregate is authoritative here; unused individual extension structures are zero-initialized. One 2 GiB device-local heap, one type `0xf`, queue family 0 flags `0x7`, 64 valid timestamp bits.

| Check | Claim | Execution / evidence |
|---|---|---|
| Timeline | 1 | NEW `vulkan_swift_timeline.log`: initial 0, host signals 1 then 2, both 1 s waits returned VK_SUCCESS, counters **1, 2** |
| Ballot and shuffle | width 4, stages `0x31`, ops `0xbf` including quad, quadAll=0 | NEW `vulkan_swift_sub.log`: 32 invocations, eight repeats of `(lane:popcount,shuffle,width)` = `0:2,1,4 1:2,0,4 2:2,3,4 3:2,2,4`; all checked |
| FP16 | shaderFloat16=0 | DEAD-END `vulkan_swift_half.log`: skipped |
| Timestamp | 1 ns/tick | NEW `vulkan_swift_timestamp.log`: 1320780592791 → 1320780653500, **60,709 ns** vs submit/wait 371,875 ns. All 262,144 words of 1 MiB fill matched `12345678`. Single sample, plausible scale only. |
| Sparse | sparseBinding and all sparseResidency bits 0 | CONFIRMS `vulkan_swift_sparse.log`: sampled optimal RGBA8 2D single-sample format count **0**, no bind attempted |
| Core true | robustBufferAccess, samplerAnisotropy, multiDrawIndirect, drawIndirectFirstInstance, depthClamp, fragmentStoresAndAtomics, shaderStorageImageMultisample, descriptorIndexing | Inventory only |
| Core false / absent | geometryShader, tessellationShader, shaderInt8/16/64 false; robustness2, mesh, ray tracing, descriptor buffer and cooperative matrix extensions absent | Inventory only |

Sources: `vulkan_probe.cpp`, `vulkan_runner.py`, `vulkan_run.sh`, `vulkan_sub.comp`, `vulkan_half.comp`. Local glslang generated SPIR-V; the Mac build used existing Vulkan core header revision 275. Shader and timestamp outputs were initialized to all-one sentinels.

Best Vulkan discovery: DXVK enabled all 17 device extensions from the captured MoltenVK inventory, but its zero feature flags understate directly queried support for tessellation and dual-source blending — vulkan_historical.log (`enabled 17 missing set()`, `DEVICE index=0`, DXVK feature lines).
