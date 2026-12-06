# Dual AMD Radeon VII (`gfx906`) Local AI Workstation — ROCm 7.2+, `llama.cpp` & Strata Guide

![Platform](https://img.shields.io/badge/platform-CachyOS%20%2F%20Arch-blue)
![ROCm](https://img.shields.io/badge/ROCm-7.2%2B%20(gfx906)-green)
![Kernel](https://img.shields.io/badge/kernel-7.3.6--3--cachyos-orange)
![License](https://img.shields.io/badge/license-MIT-lightgrey)

## 📂 Structura Repository-ului & Scripturi

* [`docs/01-rocm-gfx906-build.md`](docs/docs/docs/01-rocm-gfx906-build.md) — Ghid pentru patch-uri Tensile, compilare custom și `gfx906`.
* [`docs/02-llamacpp-tuning-guide.md`](docs/02-llamacpp-tuning-guide.md) — Optimizări A/B pentru `llama.cpp` și P2P.
* [`docs/03-strata-maya-guide.md`](docs/03-strata-maya-guide.md) — Instrucțiuni pentru Strata (`flash_next`) și GGUF.
* [`scripts/`](docs/docs/docs/scripts) — Scripturi shell pentru Qwen și Gemma pe Dual Radeon VII.

*Read this in other languages: [🇷🇴 Română](README.ro.md)*

A complete, reproducible engineering guide and production script collection for running large language models (LLMs) up to **98 GB** at high throughput (**~34 tok/s**) on **2 × AMD Radeon VII (16 GB HBM2 each, 32 GB total VRAM, ~1 TB/s bandwidth per card)** under **CachyOS / Arch Linux** using a custom-patched **ROCm 7.2+ (`gfx906`)** stack, inspired by setups from [Country Boy Computers](https://countryboycomputersbg.com) and [Digital Spaceport](https://youtube.com).

---

## 🖥️ Workstation Hardware & OS Stack

* **Workstation:** HP Z440 Workstation (`M60 v02.54`), Intel Xeon E5-2690 v4 (14C/28T, 135W), 128 GB DDR4-2400 ECC LRDIMM.
* **Compute GPUs:** 2 × AMD Radeon VII 16 GB HBM2 (`gfx906` / Vega 20, `HIP_VISIBLE_DEVICES=0,1`).
* **Display GPU:** 1 × NVIDIA GeForce GT 730 *(isolates XFCE4/X11 to keep 100% HBM2 VRAM free for AI)*.
* **Storage & OS:** CachyOS x86_64 (`7.3.6-3-cachyos`), SATA SSD for system/builds, PCIe 3.0 x4 NVMe (`/mnt/modele`) for packed MoE weights.

---

## 📊 Summary of Benchmarks & Quick Start

Sustained speeds reach **~34.0 tok/s** on Strata (`Qwen3.8-Flash-Next`) and **30.22 tok/s** on `llama.cpp` (HIP) with fine-tuned P2P/SDMA and MTP configurations. 

To build Strata and configure the environment:
```fish
sudo pacman -S rocm-hip-sdk rocm-llvm hipblas rocblas cmake ninja git msgpack-cxx lact python
sudo usermod -a -G render,video \$USER
cd ~/Strata
cmake -S engine -B build-906 -G Ninja -DCMAKE_BUILD_TYPE=Release -DGPU_TARGETS="gfx906;gfx906" -DSTRATA_HIP_GFX906=ON -DSTRATA_AMD_COMMUNITY_TUNING=ON -DSTRATA_GEOMETRY=flash_next
ninja -C build-906 strata
```

*(For detailed troubleshooting steps regarding Dell 5820 VRM caps, Tensile/LLVM `v_dot4_i32_i8` patches, `libhipblas.so.3` paths, HBM2 1000 MHz clock locking, and complete repository documentation, please refer to the full files in [`docs/`](docs/docs/docs/01-rocm-gfx906-build.md) and [`scripts/`](docs/docs/docs/scripts).)*
