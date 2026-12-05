# Dual AMD Radeon VII (gfx906) Local AI Workstation — ROCm 7.2+, llama.cpp & Strata Guide

A complete, reproducible engineering guide and production script collection for running large language models (LLMs) at high throughput on **2 × AMD Radeon VII (16 GB HBM2 each, 32 GB total VRAM)** under **CachyOS / Arch Linux** using a custom-patched **ROCm 7.2+ (`gfx906`)** stack.

> 💡 **Community Inspiration:** Built and tested on a budget workstation, inspired by:
> * [Country Boy Computers – Budget AI-Build Challenge](https://countryboycomputersbg.com) & [YouTube Channel](https://www.youtube.com/watch?v=x7s6Mf4xF9A) (HP Z440 workstation inspiration)
> * [Digital Spaceport](https://youtube.com) (Strata & `Qwen 3.8 Flash Next` testing)




---

## 🖥️ Workstation Hardware & OS Stack

* **Workstation:** HP Z440 Workstation *(migrated from Dell Precision 5820 to bypass the 120W VRM TDP cap)*
* **CPU:** Intel Xeon E5-2690 v4 (14 Cores / 28 Threads @ 2.60 GHz)
* **RAM:** 128 GB DDR4 Quad-Channel
* **Compute GPUs:** 2 × AMD Radeon VII 16 GB HBM2 (`gfx906` / Vega 20, ~1 TB/s bandwidth per card)
* **Display GPU:** 1 × NVIDIA GeForce GT 730 *(isolates desktop rendering so 100% of HBM2 VRAM remains free for AI)*
* **Storage:** Dedicated NVMe (`/mnt/modele`) for packed MoE weights and GGUF models
* **Operating System:** CachyOS x86_64 (Kernel 7.3.x, `fish` shell)
* **Thermal Management:** LACT with an aggressive fan curve + continuous HBM2 Junction temperature monitoring + static `1000 MHz` MCLK lock

---

## 📊 Real-World Sustained Benchmarks

| Engine | Model & Quantization | Context | Sustained Speed | Key Configuration Notes |
| :--- | :--- | :---: | :---: | :--- |
| **Strata (`flash_next`)** | `Qwen3.8-Flash-Next` (`UD-IQ4_XS`) | **65,536 (65K)** | **~34.0 tok/s** | NVMe `iq_pack` + native `gfx906` kernels (`--layer-split 27`) |
| **llama.cpp (HIP)** | `Qwen3.6-27B-MTP` (`Q6_K`) | **45,056 (45K)** | **30.22 tok/s** | Native MTP (`--spec-type draft-mtp`), `P2P=0`, `SDMA=0`, CPU core pinning (`164.97 tok/s` pre-fill) |
| **llama.cpp (HIP)** | `Qwen3.8-27B-UD` (`Q6_K`) | **45,056 (45K)** | **28.21 – 29.16 tok/s** | Long-run validated over 25,700+ generated tokens (`-fa on`, `Q8_0` KV cache) |
| **llama.cpp (HIP)** | `Gemma 4 31B` (`Q4_0`) + `E2B` Draft + Vision | **32,768 (32K)** | **17.03 – 24.15 tok/s** | Speculative tandem (`P2P=1`, `SDMA=1`, explicit `ROCBLAS_TENSILE_LIBPATH`) |

---

## 📂 Repository Structure

* [`docs/01-rocm-gfx906-build.md`](docs/01-rocm-gfx906-build.md) — Patching Tensile (`MAC_I8X4.py` & `Code.py` for `v_dot4_i32_i8`), building custom `rocBLAS 5.2` + `hipBLAS 3.2`, `ldconfig` setup, and `udev` / HBM2 1000 MHz stability fixes.
* [`docs/02-llamacpp-tuning-guide.md`](docs/02-llamacpp-tuning-guide.md) — A/B validated methodology for `llama.cpp` on `gfx906`, why Qwen MTP prefers `P2P=0` while Gemma 4 Tandem benefits from `P2P=1`, and thermal best practices.
* [`docs/03-strata-maya-guide.md`](docs/03-strata-maya-guide.md) — Building Strata (`flash_next`) for Dual Radeon VII (`gfx906`), packing GGUF models with `iq_pack.py`, and BIOS requirements (*Above 4G Decoding*, *Resizable BAR*).
* [`scripts/`](scripts/) — Ready-to-use launch scripts (update `/home/dan/...` and `/mnt/...` paths to match your local setup).

---

## ⚠️ Important Hardware & Portability Notes

1. **BIOS Settings (Mandatory for 32 GB Dual-GPU Addressing):** Enable **Above 4G Decoding**, enable **Resizable BAR / Smart Access Memory** (if supported), set PCIe links to **Gen 3 (x16 + x16)**, and disable aggressive PCIe ASPM power saving.
2. **Hynix HBM2 Stability:** Radeon VII cards use sensitive Hynix HBM2 controllers. Locking memory clocks to **1000 MHz** (`power_dpm_force_performance_level=manual`) and using **LACT** to keep Junction temperatures in check prevents voltage-drop crashes under sustained 65K context loads.
3. **Custom Paths:** All scripts in `/scripts` reflect my local workstation paths (`/home/dan`, `/mnt/Stocare`, `/mnt/modele`). Adjust these variables before running.
