# v2 — ROCm 10.1.0 + Strata Engine/Control 0.1.75.2 stack on `gfx906` (December 2026)

*Read this in other languages: [Română](04-v2-rocm10-strata-0175.ro.md)*

> **Covered cards:** AMD Radeon VII and AMD Instinct MI50 — both `gfx906` / Vega 20.
> The **v1** documentation (ROCm 7.2+ / Strata 0.1.74) remains intact in `docs/01`–`docs/03` for compatibility; this guide is **additive**.

---

## 1. What v2 is and what stays the same

| Component | v1 | v2 |
|---|---|---|
| Distro / kernel | CachyOS `7.3.6-3-cachyos` | CachyOS `7.3.6-3-cachyos` (unchanged) |
| ROCm | 7.2+ (custom, `rocm-7.2.0` branch) | **10.1.0** (`pacman`: `rocm-core 10.1.0`, `hipblas 10.1`, `rocblas 10.1`) |
| LLVM | ROCm-llvm from the `rocm-7.2.0` branch | **23.1.5** |
| Strata Engine + Control | 0.1.74 | **0.1.75.2** |
| `llama.cpp` (HIP) | commit from 2026-11 | commit `918fe468d` (2026-11-28) |
| Hardware | HP Z440, 2× Radeon VII 16 GB HBM2 | **unchanged** |

The hardware, BIOS settings, Tensile `v_dot4_i32_i8` patches, custom `rocBLAS 5.2` + `hipBLAS 3.2` builds (`LD_PRELOAD` at runtime), the HBM2 1000 MHz lock and VRAM isolation via GT 730 remain **exactly as in v1** — see `docs/01-rocm-gfx906-build.md`.

---

## 2. MANDATORY PATCH: CUDA gate for Strata 0.1.75.1+ on `gfx906`

**Problem:** starting with Strata Engine **0.1.75.1**, the `engine/src/inkling2/` subdirectory contains CUDA plug-ins that are wired in **automatically** whenever `STRATA_ENABLE_CUDA` is enabled. On pure-HIP setups on `gfx906` (Radeon VII / Instinct MI50) this makes CMake try to compile CUDA/NVIDIA targets and the **build fails** before HIP/ROCm is ever reached.

**The fix (mandatory):** in `engine/src/inkling2/CMakeLists.txt`, add `AND NOT STRATA_HIP_GFX906` to the `STRATA_ENABLE_CUDA` conditions, so the CUDA auto-enable gate is disabled for the community `gfx906` targets.

### The real applied diff (lines 195 and 239, engine 0.1.75.2)

```diff
diff --git a/engine/src/inkling2/CMakeLists.txt b/engine/src/inkling2/CMakeLists.txt
--- a/engine/src/inkling2/CMakeLists.txt
+++ b/engine/src/inkling2/CMakeLists.txt
@@ -192,7 +192,7 @@ if(STRATA_BUILD_TESTS)
 endif()
 
 # Optional GPU backend plug-ins (automatically wired when backend lane lands its subfolder!)
-if(STRATA_ENABLE_CUDA)
+if(STRATA_ENABLE_CUDA AND NOT STRATA_HIP_GFX906)
   if(MSVC AND NOT DEFINED CMAKE_CUDA_RUNTIME_LIBRARY)
     set(CMAKE_CUDA_RUNTIME_LIBRARY Shared)
   endif()
@@ -236,7 +236,7 @@ if(STRATA_ENABLE_CUDA)
   target_link_libraries(strata-inkling PRIVATE strata_inkling_ep_cuda)
   target_compile_definitions(strata-inkling PRIVATE INKLING_ENABLE_EP_CUDA=1)
 endif()
-if(EXISTS "${CMAKE_CURRENT_SOURCE_DIR}/cuda/CMakeLists.txt" AND STRATA_ENABLE_CUDA)
+if(EXISTS "${CMAKE_CURRENT_SOURCE_DIR}/cuda/CMakeLists.txt" AND STRATA_ENABLE_CUDA AND NOT STRATA_HIP_GFX906)
   add_subdirectory(cuda)
 endif()
 if(EXISTS "${CMAKE_CURRENT_SOURCE_DIR}/hip/CMakeLists.txt" AND STRATA_ENABLE_HIP)
```

### Quick apply

```fish
cd ~/Strata
git apply ~/One-AI-for-Everybody-/docs/patches/v2-gfx906-inkling2-cuda-gate.patch
```

Or manually with `sed` (identical effect, both spots):

```fish
sed -i 's/^if(STRATA_ENABLE_CUDA)$/if(STRATA_ENABLE_CUDA AND NOT STRATA_HIP_GFX906)/' engine/src/inkling2/CMakeLists.txt
sed -i 's/AND STRATA_ENABLE_CUDA)$/AND STRATA_ENABLE_CUDA AND NOT STRATA_HIP_GFX906)/' engine/src/inkling2/CMakeLists.txt
```

> Note: the patch is needed **only** when recompiling. Already-built `strata` 0.1.75.2 instances keep working normally.

---

## 3. v2 build (recompiling engine 0.1.75.2)

```fish
cd ~/Strata
# 1. apply the patch above (mandatory on 0.1.75.1+)
# 2. stop the service so the executable isn't locked
systemctl --user stop strata.service

cmake -S engine -B build-906 -G Ninja \
  -DCMAKE_BUILD_TYPE=Release \
  -DCMAKE_C_COMPILER=/opt/rocm/llvm/bin/clang \
  -DCMAKE_CXX_COMPILER=/opt/rocm/llvm/bin/clang++ \
  -DGPU_TARGETS="gfx906;gfx906" \
  -DSTRATA_HIP_GFX906=ON \
  -DSTRATA_AMD_COMMUNITY_TUNING=ON \
  -DSTRATA_NATIVE_EXPERTS=ON \
  -DSTRATA_OWN_CPU_QUANT=ON \
  -DSTRATA_Q6K_EXPERTS=ON \
  -DSTRATA_GEOMETRY=flash_next
ninja -C build-906 strata

# 3. restart the service
systemctl --user start strata.service
```

Verification: `~/Strata/build-906/strata --version` → `strata 0.1.75.2`.

---

## 4. Measured v2 benchmark

* **Strata 0.1.75.2 (HIP, dual Radeon VII 32 GB HBM2):** `Qwen3.8-Flash-Next-UD-IQ4_XS` at **131,072**-token context, KV cache **`--kv k8v4`** with `--kv-resident 20480`, `--layer-split 27`, MTP spec `4` → **~36 tok/s** (vs. ~34 tok/s @ 65K in v1 — new engine + 2× context, KV `k8v4`, for a net gain of ~6%).

Real runtime configuration (from `~/strata-models/strata-qwen38-radeon7-128k.json`, the tested path):

```
--pack /mnt/modele/qwen38-iq4xs-pack
--native .../Qwen3.8-Flash-Next-UD-IQ4_XS-00001-of-00004.gguf
--ple-gguf .../Qwen3.8-Flash-Next-UD-IQ4_XS-00004-of-00004.gguf
--expert-profile /mnt/modele/qwen38-iq4xs-pack/profile.bin
--layer-split 27 --split-device 1
--kv k8v4 --kv-resident 20480
--mmap-experts --spec 4 --spec-min-p 0.5
--prefill 4096 --max-context 131072
```

Runtime environment (same as v1, minus one flag): `LD_PRELOAD` on the custom `libhipblas.so.3.2` + `librocblas.so.5.2`, `HSA_OVERRIDE_GFX_VERSION=9.0.6`, `HIP_VISIBLE_DEVICES=0,1`, `HSA_ENABLE_SDMA=0`.

Do **not** add `STRATA_HIP_PROMPT_F16=1` on `gfx906`. A community repro (Niko1221/Strata issue 10697, 4x `gfx906`, ROCm 10.2, engine 0.1.92) shows it reliably corrupts generated text there (garbled turns, repetition loops, empty content, all gone when the flag is dropped), and the engine's own banner warns the flag is tuned only for `gfx103x` and is not bit-identical to the default. It ran clean on our exact stack (2x Radeon VII, ROCm 10.1, engine 0.1.75.2, the custom libs above), which is why it is not a safe default for other setups. A community benchmark (Niko1221/Strata issue 4159) measured ~27% faster prefill with the flag on MI50 / ROCm 10.1 on a different model and stack; we never measured a benefit on ours and upstream keeps the flag opt-in on gfx906 (auto-on only on gfx103x and the Radeon 780M) — for the correctness posture this guide recommends, the answer is the same: leave it off.

---

## 5. MI50 / Radeon VII portability

* **AMD Instinct MI50** is also `gfx906` (Vega 20, 16/32 GB HBM2): the patch above and the build flags apply identically. Without a GT 730, the MI50 needs a headless server or `HSA_OVERRIDE_GFX_VERSION=9.0.6` kept active.
* On cards with 32 GB HBM2 (MI50 32 GB) you can raise `--kv-resident` and `--max-context` above 131K.

---

## 6. System stability: pinning critical packages (CachyOS / Arch)

Being a rolling-release distro, a simple `sudo pacman -Syu` can bump the kernel, ROCm, LLVM or the GPU microcode and break the custom builds (`v_dot4_i32_i8`), the `inkling2` CMake builds or P2P stability on `gfx906`.

### 1. Freeze the kernel, ROCm, LLVM, video driver and microcode

The `IgnorePkg` line in `/etc/pacman.conf` blocks the AI stack without getting in the way of everyday utility installs (pacman just prints `warning: ... ignoring package upgrade` for the blocked packages):

```fish
# first check it doesn't already exist, to avoid duplicating on repeated runs:
grep linux-firmware /etc/pacman.conf

set EXTRA (pacman -Qq | grep -E '^(linux-firmware|amdsmi|comgr|miopen|rccl|roc[a-z]+)' | tr '\n' ' ' | string join ' ')
sudo sed -i "/^IgnorePkg/ s/ *$/ $EXTRA/" /etc/pacman.conf
grep "^IgnorePkg" /etc/pacman.conf | wc -w   # total blocked packages
```

Warning: the `sed` above **appends** to the existing `IgnorePkg` line. The `s|^#IgnorePkg.*|...|` variant found in auto-generated guides does not work here, because the line is already active (not commented out).

On the tested station (2× Radeon VII, ROCm 10.1) the line covers **60 packages**: the ROCm/HIP/LLVM stack + `linux-cachyos*` + `nvidia-470xx*` + all 14 `linux-firmware*` modules (including `linux-firmware-amdgpu`, which ships the `vega20_*.bin` microcode) + critical dependencies (`rccl`, `comgr`, `miopen-hip`, `rocfft`, `rocsparse`, `rocprim` etc.) + `lib32-llvm-libs` (symmetry with the blocked `llvm-libs`; useful especially if you run Steam/Wine).

### 2. Maintenance rules

* **Don't wipe the pacman cache aggressively:** keep the `.pkg.tar.zst` archives in `/var/cache/pacman/pkg/` for an instant local downgrade (`sudo pacman -U <file>`). Avoid `sudo pacman -Scc`; to reclaim space use `sudo paccache -k3`.
* **Back up `/etc/pacman.conf`:** on a reinstall, restore the copy **before** the first full `pacman -Syu`, otherwise you risk new ROCm/LLVM versions incompatible with the binaries in `~/Strata/build-906`. On this station the backup lives in `~/backup/` together with the versioned list of installed packages (`pachete-AAAA-LL-ZZ.txt`).
* **Watch the `vega20` microcode:** even with `linux-cachyos` blocked, a `linux-firmware-amdgpu` update can change the behavior of `/lib/firmware/amdgpu/vega20_*.bin`. If you choose not to block the firmware, check `dmesg | grep -i amdgpu` and P2P after every system update.
* **Verify the pin after any intervention:** `checkupdates | grep -iE 'rocm|hip|llvm|rccl|linux-firmware'` must return nothing (possibly just `amdgpu_top`, a plain GPU monitor that doesn't affect the stack).

---

*Links: [README (EN)](../README.md) · [README (RO)](../README.ro.md) · [Română version of this guide](04-v2-rocm10-strata-0175.ro.md) · [applicable patch](patches/v2-gfx906-inkling2-cuda-gate.patch) · v1 guides: [`01-rocm-gfx906-build.md`](01-rocm-gfx906-build.md), [`02-llamacpp-tuning-guide.md`](02-llamacpp-tuning-guide.md), [`03-strata-maya-guide.md`](03-strata-maya-guide.md)*
