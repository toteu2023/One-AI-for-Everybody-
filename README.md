# Dual AMD Radeon VII (`gfx906`) Local AI Workstation — ROCm 7.2+, `llama.cpp` & Strata Guide

![Platform](https://img.shields.io/badge/platform-CachyOS%20%2F%20Arch-blue)
![ROCm](https://img.shields.io/badge/ROCm-7.2%2B%20(gfx906)-green)
![Kernel](https://img.shields.io/badge/kernel-7.3.6--3--cachyos-orange)
![License](https://img.shields.io/badge/license-MIT-lightgrey)

## 📂 Structura Repository-ului & Scripturi

* [`docs/01-rocm-gfx906-build.md`](docs/01-rocm-gfx906-build.md) — Ghid pentru patch-uri Tensile, compilare custom și `gfx906`.
* [`docs/02-llamacpp-tuning-guide.md`](docs/02-llamacpp-tuning-guide.md) — Optimizări A/B pentru `llama.cpp` și P2P.
* [`docs/03-strata-maya-guide.md`](docs/03-strata-maya-guide.md) — Instrucțiuni pentru Strata (`flash_next`) și GGUF.
* [`scripts/`](scripts/) — Scripturi shell pentru Qwen și Gemma pe Dual Radeon VII.


*Read this in other languages: [🇷🇴 Română](README.ro.md)*

A complete, reproducible engineering guide and production script collection for running large language models (LLMs) up to **98 GB** at high throughput (**~34 tok/s**) on **2 × AMD Radeon VII (16 GB HBM2 each, 32 GB total VRAM, ~1 TB/s bandwidth per card)** under **CachyOS / Arch Linux** using a custom-patched **ROCm 7.2+ (`gfx906`)** stack.

> 💡 **Community Inspiration:** Built and tested on a budget workstation, inspired by:
> * [Country Boy Computers – Budget AI-Build Challenge](https://countryboycomputersbg.com) & [HP Z440 Build Video](https://www.youtube.com/watch?v=x7s6Mf4xF9A) (workstation hardware inspiration)
> * [Digital Spaceport](https://youtube.com) ([Strata & `Qwen 3.8 Flash Next` Testing](https://youtube.com))

---

## 🖥️ Workstation Hardware & OS Stack

* **Workstation:** HP Z440 Workstation, BIOS `M60 v02.54` *(migrated from Dell Precision 5820 to bypass the 120W VRM TDP cap)*
* **CPU:** Intel Xeon E5-2690 v4 (14 Cores / 28 Threads @ 2.60 GHz, 135W TDP, AVX2)
* **RAM:** 128 GB DDR4-2400 ECC LRDIMM (Quad-Channel)
* **Compute GPUs:** 2 × AMD Radeon VII 16 GB HBM2 (`gfx906` / Vega 20, ~1 TB/s bandwidth per card, `HIP_VISIBLE_DEVICES=0,1`)
* **Display GPU:** 1 × NVIDIA GeForce GT 730 *(isolates desktop XFCE4/X11 rendering so 100% of HBM2 VRAM remains free for AI)*
* **Power Supply:** 1000W ATX
* **Storage:**
  * `/` (223 GB `btrfs`, SATA SSD): OS, `~/Strata` build, custom `~/rocblas-custom` libraries, and source GGUF shards
  * `/mnt/modele` (116.8 GB `ext4`, PCIe 3.0 x4 NVMe): Packed MoE weights (`experts.bin` 60 GB + `dense.bin` 1.5 GB) for memory-mapped execution
* **Operating System:** CachyOS x86_64 (Kernel `7.3.6-3-cachyos`, `fish` shell)
* **Thermal Management:** LACT with an aggressive fan curve + continuous HBM2 Junction temperature monitoring + static `1000 MHz` MCLK lock

---

## 📊 Real-World Sustained Benchmarks

| Engine | Model & Quantization | Context | Sustained Speed | Key Configuration Notes |
| :--- | :--- | :---: | :---: | :--- |
| **Strata (`flash_next`)** | `Qwen3.8-Flash-Next` (`UD-IQ4_XS`) | **65,536 (65K)** | **~34.0 tok/s** | NVMe `iq_pack` + native `gfx906` kernels (`--layer-split 27`, 43.6% experts in VRAM) |
| **llama.cpp (HIP)** | `Qwen3.6-27B-MTP` (`Q6_K`) | **45,056 (45K)** | **30.22 tok/s** | Native MTP (`--spec-type draft-mtp`), `P2P=0`, `SDMA=0`, CPU core pinning (`164.97 tok/s` pre-fill) |
| **llama.cpp (HIP)** | `Qwen3.8-27B-UD` (`Q6_K`) | **45,056 (45K)** | **28.21 – 29.16 tok/s** | Long-run validated over 25,700+ generated tokens (`-fa on`, `Q8_0` KV cache) |
| **llama.cpp (HIP)** | `Gemma 4 31B` (`Q4_0`) + `E2B` Draft + Vision | **32,768 (32K)** | **17.03 – 24.15 tok/s** | Speculative tandem (`P2P=1`, `SDMA=1`, explicit `ROCBLAS_TENSILE_LIBPATH`) |

---

## ⚡ Quick Start & Strata (`gfx906`) Build Recipe

1. **Install base dependencies (CachyOS / Arch):**
   ```fish
   sudo pacman -S rocm-hip-sdk rocm-llvm hipblas rocblas cmake ninja git msgpack-cxx lact python
   sudo usermod -a -G render,video \$USER
   ```

2. **Compile Strata with native `gfx906` support:**
   ```fish
   cd ~/Strata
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
   ```

> ⚠️ **Service Update Note:** When rebuilding Strata, stop the user service before running `ninja -C build-906 strata` so the binary is not locked:
> ```fish
> systemctl --user stop strata.service
> # ... build ...
> systemctl --user start strata.service
> ```

> 🔑 **Secret of the Build:** The flags above were extracted directly from `CMakeCache.txt` after a successful build. `-DSTRATA_AMD_COMMUNITY_TUNING=ON` is the key flag that enables the `gfx906` tuning table and fixes `"cublasGemmEx: cuBLAS status 6"` during pre-fill.

---

## 🛠️ Troubleshooting & Lessons Learned (Problems Encountered & Fixes)

### 1. Dell Precision 5820 CPU Throttling / Power Cap
* **Problem:** Early Dell 5820 motherboards enforce a strict **120W VRM TDP limit**, restricting higher-wattage Xeon W-22xx processors under sustained AI workloads.
* **Root Cause:** VRM TDP cap on early Dell 5820 boards.
* **Validated Fix:** Migrated the build to an **HP Z440 Workstation** with an **Intel Xeon E5-2690 v4 (135W, 14C/28T)** and **128 GB Quad-Channel ECC RAM**, eliminating VRM throttling and boosting MoE expert streaming.

### 2. `rocBLAS` Build Fails on `develop` Branch & Missing `msgpack`
* **Problem:** Cloning `ROCm/rocm-libraries` on `develop` pulls newer Tensile code without `gfx906` logic, and Arch/CachyOS lacks `msgpack-cxx` by default (`msgpackc-cxxConfig.cmake` not found).
* **Root Cause:** Wrong branch + missing dependency.
* **Validated Fix:** Install `msgpack-cxx` and pin the sparse clone strictly to `--branch rocm-7.2.0` (see [`docs/01-rocm-gfx906-build.md`](docs/01-rocm-gfx906-build.md)):
  ```fish
  sudo pacman -S msgpack-cxx
  ```

### 3. LLVM Assembler Rejects `v_dot4_i32_i8` on `gfx906`
* **Problem:** ROCm 7.2+ removed precompiled `gfx906` Tensile tables, and the bundled Clang/LLVM assembler rejects `op_sel:[0,0] op_sel_hi:[1,1]` modifiers on Vega 20 `v_dot4_i32_i8`.
* **Root Cause:** LLVM 19+ no longer accepts `op_sel` modifiers on `v_dot4_i32_i8`.
* **Validated Fix:** Patch `Tensile/Components/MAC_I8X4.py` and `Tensile/Code.py` via `sed` to strip the unsupported `op_sel` modifiers before running `ninja install`:
  ```fish
  sed -i 's/ op_sel:\[0,0\] op_sel_hi:\[1,1\]//' Code.py
  ```

### 4. `cannot open shared object file: libhipblas.so.3` After Reboot / `sudo`
* **Problem:** Running `llama-server` with `sudo` (for `nice -n -20` and sysfs clock locks) strips `LD_LIBRARY_PATH`, hiding custom ROCm builds stored outside `/opt/rocm`.
* **Root Cause:** `sudo` sanitizes and strips `LD_LIBRARY_PATH`.
* **Validated Fix:** Register the custom library directory permanently in `ldconfig`:
  ```fish
  echo "/home/dan/rocblas-custom/lib" | sudo tee /etc/ld.so.conf.d/rocm-community.conf
  sudo ldconfig
  ```

### 5. System Crashes / Voltage-Drop Panics Under Heavy Load
* **Problem:** Radeon VII cards use sensitive **Hynix HBM2** memory controllers that can panic during rapid dynamic DPM clock/voltage shifts.
* **Root Cause:** Hynix HBM2 voltage instability under dynamic clocks.
* **Validated Fix:** Set `power_dpm_force_performance_level` to `manual`, lock `hbm2_clock_table` to **`1000 MHz`**, and enforce an aggressive fan profile in **LACT** while monitoring Junction temps:
  ```fish
  for card in /sys/class/drm/card*/device/power_dpm_force_performance_level
      echo "manual" | sudo tee "$card"
  end
  ```

### 6. Syntax Corruption & Desyncs on Qwen MTP vs. Slow Gemma Tandem
* **Problem:** On PCIe 3.0 topologies, enabling P2P/SDMA causes micro-second desyncs during Qwen's native parallel MTP head sampling, whereas external draft models (`Gemma 4 31B + E2B`) lose ~3 tok/s without P2P.
* **Root Cause:** Different inter-GPU communication patterns between native MTP heads and external draft models over PCIe 3.0.
* **Validated Fix:**
  * **Qwen MTP:** Force `GGML_HIP_P2P=0`, `HSA_ENABLE_SDMA=0`, `ROCBLAS_TENSILE_LIBPATH=""`.
  * **Gemma 4 Duo:** Enable `GGML_HIP_P2P=1`, `HSA_ENABLE_SDMA=1`, and point `ROCBLAS_TENSILE_LIBPATH` explicitly to `rocblas/library`.

### 7. Desktop Environment Consuming Compute VRAM
* **Problem:** Running XFCE4/X11 on the primary Radeon VII fragments HBM2 memory and triggers OOM errors on 45K–65K context windows.
* **Root Cause:** Display server allocations fragmenting contiguous HBM2 blocks.
* **Validated Fix:** Installed a dedicated **NVIDIA GeForce GT 730** for display output and isolated compute strictly to `HIP_VISIBLE_DEVICES=0,1`.

---

## 📂 Repository Structure

* [`docs/01-rocm-gfx906-build.md`](docs/01-rocm-gfx906-build.md) — Patching Tensile (`MAC_I8X4.py` & `Code.py` for `v_dot4_i32_i8`), building custom `rocBLAS 5.2` + `hipBLAS 3.2`, `ldconfig` setup, and `udev` / HBM2 1000 MHz stability fixes.
* [`docs/02-llamacpp-tuning-guide.md`](docs/02-llamacpp-tuning-guide.md) — A/B validated methodology for `llama.cpp` on `gfx906`, why Qwen MTP prefers `P2P=0` while Gemma 4 Tandem benefits from `P2P=1`, and long-run stability logs.
* [`docs/03-strata-maya-guide.md`](docs/03-strata-maya-guide.md) — Building Strata (`flash_next`) for Dual Radeon VII (`gfx906`), packing GGUF models onto NVMe with `iq_pack.py`, `systemd` service setup, and BIOS requirements.
* [`scripts/`](scripts/) — Production launch scripts (`run_qwen_mtp_bootloader.sh`, `run_qwen38_v92_hfdk.sh`, `run_gemma4_duo_tandem.sh`).

---

## ⚠️ Important Hardware & Portability Notes

1. **BIOS Version & Settings (Mandatory for 3-GPU / 32 GB VRAM Addressing):** Ensure your HP Z440 is running BIOS **`M60 v02.54` (06/12/2020)** or newer. Enable **Above 4G Decoding**, enable **Resizable BAR / Smart Access Memory** (if supported), set PCIe links to **Gen 3 (x16 + x16)**, and disable aggressive PCIe ASPM power saving.
sudo usermod -a -G render,video $USER
