# Dual AMD Radeon VII (`gfx906`) Local AI Workstation — ROCm 7.2/10.1, `llama.cpp` & Strata Guide

![Platform](https://img.shields.io/badge/platform-CachyOS%20%2F%20Arch-blue)
![ROCm](https://img.shields.io/badge/ROCm-7.2%2B%20%2F%2010.1.0%20(gfx906)-green)
![Kernel](https://img.shields.io/badge/kernel-7.3.6--3--cachyos-orange)
![License](https://img.shields.io/badge/license-MIT-lightgrey)
![v2](https://img.shields.io/badge/v2-ROCm%2010.1.0%20%C2%B7%20Strata%200.1.75.2-brightgreen)

*Read this in other languages: [🇷🇴 Română](README.ro.md)*

> 🆕 **v2 update (December 2026):** new tested stack — **CachyOS `7.3.6-3` + ROCm 10.1.0 + LLVM 23.1.5 + Strata Engine & Control 0.1.75.2** → **~36 tok/s** on `Qwen3.8-Flash-Next-UD-IQ4_XS` @ **131,072-token context** (KV cache `--kv k8v4`, 20,480 resident tokens). A **mandatory CMake patch** is required for Strata 0.1.75.1+ on `gfx906` (Radeon VII / AMD Instinct MI50) — see the [v2 guide](docs/04-v2-rocm10-strata-0175.md). The v1 stack (ROCm 7.2+ / Strata 0.1.74) remains fully documented as the complete end-to-end [v1 guide](docs/03-strata-maya-guide.md).

> **Compatibility note:** This guide targets the entire **`gfx906`** family — **AMD Radeon VII**, **AMD Instinct MI50** (16 GB or 32 GB HBM2), and **Radeon Pro Vega II** (16 GB or 32 GB HBM2). The Tensile / LLVM `v_dot4_i32_i8` patches, the CUDA-gate CMake patch for Strata 0.1.75.1+, and the HBM2 1000 MHz lock apply identically across these cards. MI50 and Vega II users may need to adjust `HIP_VISIBLE_DEVICES`, power limits, and cooling profiles — see `docs/01-rocm-gfx906-build.md` and `docs/02-llamacpp-tuning-guide.md`.

## 📂 Repository Structure & Scripts

* 🆕 [`docs/04-v2-rocm10-strata-0175.md`](docs/04-v2-rocm10-strata-0175.md) ([Română](docs/04-v2-rocm10-strata-0175.ro.md)) — **v2 complete guide (standalone, end-to-end):** bare OS -> ROCm 10.1.0 -> custom `rocBLAS 5.2`/`hipBLAS 3.2` -> Strata 0.1.75.2 with the mandatory `gfx906` CUDA-gate patch -> packed model -> `systemd` service; ~36 tok/s @ 131K benchmark.
* [`docs/01-rocm-gfx906-build.md`](docs/01-rocm-gfx906-build.md) — Tensile patch guide, custom builds and `gfx906`.
* [`docs/02-llamacpp-tuning-guide.md`](docs/02-llamacpp-tuning-guide.md) — A/B optimizations for `llama.cpp` and P2P.
* [`docs/03-strata-maya-guide.md`](docs/03-strata-maya-guide.md) — **v1 complete guide (end-to-end):** bare OS -> ROCm 7.2+ -> custom `rocBLAS 5.2`/`hipBLAS 3.2` -> Strata build -> GGUF pack -> launch config -> `systemd` service with web UI + OpenAI-compatible API on port 8080. The community's pinned recipe.
* [`scripts/`](scripts/) — Shell scripts for Qwen and Gemma on dual Radeon VII.
* [`docs/patches/v2-gfx906-inkling2-cuda-gate.patch`](docs/patches/v2-gfx906-inkling2-cuda-gate.patch) — ready-made CMake patch, mandatory for Strata 0.1.75.1+ on `gfx906`.

A complete, reproducible engineering guide and production script collection for running large language models (LLMs) up to **98 GB** at high throughput (**~36 tok/s**) on **2 × AMD Radeon VII (16 GB HBM2 each, 32 GB total VRAM, ~1 TB/s bandwidth per card)** under **CachyOS / Arch Linux** on patched `gfx906` stacks (**ROCm 7.2+ / 10.1.0**), inspired by setups from [Country Boy Computers](https://countryboycomputersbg.com) and [Digital Spaceport](https://www.youtube.com/@DigitalSpaceport).

---

## 🖥️ Workstation Hardware & OS Stack

* **Workstation:** HP Z440 Workstation (BIOS `M60 v02.54` — pinned, **do not update**, see notes below), Intel Xeon E5-2690 v4 (14C/28T, 135W), 128 GB DDR4-2400 ECC LRDIMM.
* **Compute GPUs:** 2 × AMD Radeon VII 16 GB HBM2 (`gfx906` / Vega 20, `HIP_VISIBLE_DEVICES=0,1`).
* **Display GPU:** 1 × NVIDIA GeForce GT 730 *(isolates XFCE4/X11 to keep 100% HBM2 VRAM free for AI)*.
* **Storage & OS:** CachyOS x86_64 (`7.3.6-3-cachyos`), SATA SSD for system/builds, PCIe 3.0 x4 NVMe (`/mnt/modele`) for packed MoE weights, and a 125.7 GiB `zram0` compressed-RAM swap (CachyOS default).

---

## 📊 Summary of Benchmarks & Quick Start

Sustained speeds reach **~36 tok/s** on the v2 stack (Strata 0.1.75.2, `Qwen3.8-Flash-Next` @ 131K ctx) and **~34.0 tok/s** on v1 (65K ctx), while `llama.cpp` (HIP) reaches **30.22 tok/s** with fine-tuned P2P/SDMA and MTP configurations.

To build Strata and configure the environment:

> The **complete end-to-end recipes** (bare OS -> running service, copy-paste ready) are the [**v1 guide**](docs/03-strata-maya-guide.md) and the [**v2 guide**](docs/04-v2-rocm10-strata-0175.md); the snippet below is just the short path.

```bash
sudo pacman -S rocm-hip-sdk rocm-llvm hipblas rocblas cmake ninja git msgpack-cxx lact python
sudo usermod -a -G render,video "$USER"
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

> ⚠️ **Service note:** before recompiling (`ninja -C build-906 strata`), stop the service with `systemctl --user stop strata.service` so the active executable isn't locked (Ninja can't overwrite a running binary), then restart it with `systemctl --user start strata.service`.

---

## 🆕 v2 — ROCm 10.1.0 + Strata Engine/Control 0.1.75.2 (December 2026)

| Component | v1 | v2 |
|---|---|---|
| ROCm | 7.2+ (custom `rocm-7.2.0` branch) | **10.1.0** (`pacman`) |
| LLVM | `rocm-7.2.0` branch | **23.1.5** |
| Strata Engine + Control | 0.1.74 | **0.1.75.2** |
| `Qwen3.8-Flash-Next-UD-IQ4_XS` | ~34 tok/s @ 65K ctx | **~36 tok/s @ 131K ctx**, KV `--kv k8v4` (resident 20,480) |

**Mandatory patch — Strata 0.1.75.1+ on `gfx906` (Radeon VII / AMD Instinct MI50):** since engine 0.1.75.1, `engine/src/inkling2/CMakeLists.txt` auto-wires the CUDA plug-ins whenever `STRATA_ENABLE_CUDA` is on, which makes CMake try NVIDIA targets and **breaks the HIP build** on `gfx906`. Gate both `STRATA_ENABLE_CUDA` conditions (lines ~195 and ~239) with `AND NOT STRATA_HIP_GFX906`:

```diff
-if(STRATA_ENABLE_CUDA)
+if(STRATA_ENABLE_CUDA AND NOT STRATA_HIP_GFX906)
...
-if(EXISTS "${CMAKE_CURRENT_SOURCE_DIR}/cuda/CMakeLists.txt" AND STRATA_ENABLE_CUDA)
+if(EXISTS "${CMAKE_CURRENT_SOURCE_DIR}/cuda/CMakeLists.txt" AND STRATA_ENABLE_CUDA AND NOT STRATA_HIP_GFX906)
```

Apply the ready-made patch from [`docs/patches/v2-gfx906-inkling2-cuda-gate.patch`](docs/patches/v2-gfx906-inkling2-cuda-gate.patch), then rebuild with the exact v1 recipe (same `-DGPU_TARGETS="gfx906;gfx906" -DSTRATA_HIP_GFX906=ON` flags) — plus Tensile patches, custom `rocBLAS 5.2`/`hipBLAS 3.2` preload and HBM2 1000 MHz lock, all unchanged from v1. Upstream merged the same gate in Strata v0.2.39 (engine 0.1.91, commit `5dae1c838`), so recipes for engine 0.1.91+ skip this patch. Full details: [**v2 guide**](docs/04-v2-rocm10-strata-0175.md).

**Update 24 Dec 2026 — `STRATA_HIP_PROMPT_F16=1` removed from every documented runtime env:** a community repro (follow-up comment of 23 Dec 2026 in [Niko1221/Strata#10697](https://github.com/Niko1221/Strata/issues/10697#issuecomment-8008493658) — the issue itself tracks a different `gfx906` bug) shows it reliably corrupts generated text on other `gfx906` rigs under ROCm 10.2 / engine 0.1.92. It ran clean here with the custom libs but never showed a measured benefit, so it was dropped from the config blocks in [`docs/03`](docs/03-strata-maya-guide.md) and [docs/04](docs/04-v2-rocm10-strata-0175.md) (EN + RO). Fresh setups should not add it; a station already running cleanly with the flag (like the original test station, where it remains enabled) has no reason to touch a working engine — see the note in docs/04.

> **Update 25 Dec 2026 — Qwen picture reader:** from Strata v0.2.37 the main-route picture reader defaults to **CPU (0 VRAM) on cards under 23 GB** — Radeon VII and MI50 included — so no env change is needed; force `--vision gpu` if you want it on-GPU anyway. And if a community benchmark tempts you with ~27% faster prompt processing on MI50 ([Niko1221/Strata#4159](https://github.com/Niko1221/Strata/issues/4159)): those numbers were measured on a different stack — upstream keeps `STRATA_HIP_PROMPT_F16` opt-in on `gfx906` for exactly the correctness reason above, so this guide leaves it off.

### 🌐 Endpoints, Browser UI & Agentic Workflow (Hermes Agent / OpenClaw)

Because the custom `gfx906` build runs `strata` as a headless `systemd` service (`strata.service`) instead of the stock desktop bundle, access is split across local endpoints:

* **Browser UI (`http://localhost:8080`):** Opens the Strata web interface and **Monitor** tab (real-time GPU load, KV cache, and tok/s telemetry) for direct chat without desktop sandboxes.
* **OpenAI-Compatible API (`http://localhost:8080/v1`):** Exposes a standard local API endpoint for external clients—no Docker wrappers needed.
* **Agentic Tool-Calling via Hermes Agent / OpenClaw:** Connecting **Hermes Agent** and **OpenClaw** directly to `http://localhost:8080/v1` provides native shell execution, file management, and system diagnostics across the full **131K context window**.
* **Strata Desktop App Integration (`Models -> Connect an API Model`):** you can keep the official desktop app without letting it manage the engine — point it at the running service by entering `http://127.0.0.1:8080/v1` under **Models -> Connect an API Model**, and the desktop UI chats through your custom `gfx906` build (no engine download, no update overwriting your binary). Field-discovered by David from **Country Boy Computers** on a 2 × MI50 + VII rig (December 2026). As of app version 0.2.28, API connections route chat (and enabled skill instructions); local engine tuning and local tool execution remain separate.
* **VRAM Budget Note (32 GB vs. MTP):** On 2 × 16 GB cards (32 GB VRAM), prioritizing a **131,072-token context** (`--kv k8v4`, `--kv-resident 20480`) leaves no spare VRAM for a ~5.2 GB MTP draft model; 64 GB+ setups (e.g., 2 × MI50 32 GB) can load both MTP and packed experts in VRAM.
* **MoE under tight VRAM: the context gets sacrificed, not the language experts (measured, December 2026):** `Qwen3.8-Flash-Next` is trained natively on 262,144 tokens (HF `max_position_embeddings=262144`; YaRN only engages beyond that), but forcing a larger window on 2 × 16 GB pushes the packed MoE experts out of VRAM — and output quality pays the bill. A fixed 12-probe Romanian language probe (feminine-plural adjective agreement, real-word spelling, no dropped letters) passes **12/12 at 131K context with experts resident in VRAM, even with ~101K tokens actually in the KV cache**, yet degrades visibly at 256K: uninflected adjectives, invented words, missing letters. Expert-cache telemetry shows the pressure: **92.6% hit rate on a short conversation, falling to 84.6% at 101K** — a healthy margin at 131K — while the residual misses (0.1–0.2% of routed experts) appear to be reloaded over PCIe. Why grammar specifically breaks at 256K is only partly explained (KV–expert interaction is the leading suspect; we have not pinned the physical mechanism), but the practical rule on 32 GB is simple: **shrink the context before you shrink expert residency.**

---

## 🛠️ Debugging Lessons Summary

* **Power limit & motherboard revision (Dell 5820 → HP Z440):** older Dell Precision 5820 motherboard revisions cap CPUs at 120 W TDP (they refuse to boot with a Xeon W-2235 or higher). Migrating to the **HP Z440** (Xeon E5-2690 v4 @ 135 W TDP, 128 GB ECC, 1000 W PSU) removed this limitation entirely.
* **Strict BIOS version & BAR/MMIO mapping:** on the Dell 5820 only **BIOS 2.41.0** worked (the upgrade to **2.50.2** bricked boot with 3 GPUs due to hidden MMIO / Above 4G Decoding settings), and on the HP Z440 keep strictly **BIOS M60 v02.54 (2020-06-12)** with *Above 4G Decoding* enabled.
* **Dedicated display GPU (`GT 730 2GB` vs. `Radeon Pro WX 2100`):** a third AMD card (`Radeon Pro WX 2100`) alongside the two Radeon VII cards blocks boot (Option ROM / `amdgpu` driver conflict). The stable solution is the **NVIDIA GT 730 2GB (GK208B)** with the `nvidia-470xx-dkms` driver in an **X11** session. On this exact rig, reliable POST also required a **PS/2** keyboard and a **low-resolution HD** monitor (measured here, not claimed as universal).
* **LLVM assembler errors (`v_dot4_i32_i8`):** apply `sed` patches to `Tensile/Components/MAC_I8X4.py` and `Tensile/Code.py` (from `--branch rocm-7.2.0`) before building.
* **Missing libraries (`libhipblas.so.3` after `sudo`):** register the custom paths in `/etc/ld.so.conf.d/rocm-community.conf` and run `sudo ldconfig`.
* **HBM2 stability:** manually lock HBM2 clocks to `1000 MHz` in LACT with an aggressive fan profile to prevent voltage droop.
* **Multi-GPU sync on PCIe 3.0:** `P2P=0, SDMA=0` for native Qwen MTP vs. `P2P=1, SDMA=1` for the Gemma 4 31B + E2B tandem.

---

## ⚠️ Important Hardware & Portability Notes

1. **Mandatory BIOS settings (3 GPUs / 32 GB VRAM):** use BIOS `M60 v02.54` (2020-06-12) strictly — newer revisions caused boot failures with 3 GPUs. Enable **Above 4G Decoding**, set the slots to **PCIe Gen 3 (x16 + x16)** and disable ASPM.
2. **Stock ROCm vs. custom `rocBLAS`:**
   * **`llama.cpp` only:** runs directly against the stock `rocm-hip-sdk`, `hipblas` and `rocblas` `pacman` packages (`-DGGML_HIP=ON -DAMDGPU_TARGETS=gfx906`).
   * **Strata (`flash_next`) & maximum prefill speed:** requires the custom `rocBLAS 5.2` + `hipBLAS 3.2` build from the `rocm-7.2.0` branch with the `v_dot4_i32_i8` patch.
3. **Local paths:** scripts and guides use the tested paths (`/home/dan/rocblas-custom/lib` for Strata, `/mnt/Stocare/rocm/lib` for `llama.cpp`, `/mnt/modele` for NVMe weights). Adapt these paths to your system before running.

---

## 🙏 Acknowledgments & Gratitude

* **[Country Boy Computers](https://countryboycomputersbg.com)** — the ["Budget AI-Build Challenge"](https://countryboycomputersbg.com/budget-ai-build-challenge/) and [the inspiration for the HP Z440 build](https://www.youtube.com/@CountryBoyComputers).
* **[Digital Spaceport](https://www.youtube.com/@DigitalSpaceport)** — testing and benchmarks with [`Strata` and `Qwen 3.8 Flash Next`](https://www.youtube.com/@DigitalSpaceport).
* **David ([Country Boy Computers](https://www.youtube.com/@CountryBoyComputers))** — community showcase: this guide tested on **2 × AMD Instinct MI50 + 1 × Radeon VII** (80 GB total VRAM): [Unsupported Mi50 + Radeon VII run Strata: Qwen-Flash-Next](https://www.youtube.com/watch?v=VMdOqIZJRok). Thanks as well for the rigorous `STRATA_HIP_PROMPT_F16` repro report ([Niko1221/Strata#10697](https://github.com/Niko1221/Strata/issues/10697#issuecomment-8008493658)) that led to dropping that flag from this guide.
* **[Niko1221/Strata](https://github.com/Niko1221/Strata)** & **[ggml-org/llama.cpp](https://github.com/ggml-org/llama.cpp)** — the open-source inference engines. Thanks to the Strata team for shipping this guide's `gfx906` CMake gate in v0.2.39 ([#10697](https://github.com/Niko1221/Strata/issues/10697)).
* **The ROCm / `gfx906` community** — the Tensile `v_dot4_i32_i8` patches and the Vega 20 optimizations.

---

*(For detailed troubleshooting steps regarding Dell 5820 VRM caps, Tensile/LLVM `v_dot4_i32_i8` patches, `libhipblas.so.3` paths, HBM2 1000 MHz clock locking, and complete repository documentation, please refer to the full files in [`docs/`](docs/) and [`scripts/`](scripts/).)*
