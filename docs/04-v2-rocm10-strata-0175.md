# v2 COMPLETE GUIDE — ROCm 10.1.0 + Strata Engine/Control 0.1.75.2 on `gfx906`, end-to-end (December 2026)

*Read this in other languages: [Română](04-v2-rocm10-strata-0175.ro.md)*

> **Covered cards:** AMD Radeon VII and AMD Instinct MI50 — both `gfx906` / Vega 20.

This guide is **standalone and end-to-end**: bare OS -> ROCm 10.1.0 -> custom `rocBLAS 5.2`/`hipBLAS 3.2` -> Strata 0.1.75.2 (with the mandatory `gfx906` CUDA-gate patch) -> packed model -> `systemd` service with web UI + OpenAI-compatible API on port 8080. The v1 documentation (ROCm 7.2+ / Strata 0.1.74) remains available as the complete [v1 guide (docs/03)](03-strata-maya-guide.md); what changes in v2 is the stack version and the context window — **~36 tok/s @ 131,072-token context**.

---

## 1. What v2 is and what stays the same

| Component | v1 | v2 |
|---|---|---|
| Distro / kernel | CachyOS `7.3.6-3-cachyos` | CachyOS `7.3.6-3-cachyos` (unchanged) |
| ROCm | 7.2+ (custom, `rocm-7.2.0` branch) | **10.1.0** (`pacman`: `rocm-core 10.1.0`, `hipblas 10.1`, `rocblas 10.1`) |
| LLVM | ROCm-llvm from the `rocm-7.2.0` branch | **23.1.5** |
| Strata Engine + Control | 0.1.74 | **0.1.75.2** |
| `llama.cpp` (HIP) | commit from 2026-11 | commit `918fe468d` (2026-11-28) |
| Context / KV | 65K, `--kv int8` | **131,072, `--kv k8v4`** |
| Hardware | HP Z440, 2x Radeon VII 16 GB HBM2 | **unchanged** |

Unchanged from v1 and **included inline below** so this file works on its own: the custom `rocBLAS 5.2` + `hipBLAS 3.2` builds (preloaded at runtime via `LD_PRELOAD`, which shadows system rocBLAS/hipBLAS symbols process-wide — keep it scoped to the service env shown below), the Tensile `v_dot4_i32_i8` patches, the udev high-performance lock, the HBM2 1000 MHz lock and VRAM isolation via GT 730.

---

## 2. Hardware, BIOS & OS Environment

* **Workstation:** HP Z440 Workstation, BIOS **M60 v02.54** (pinned — **do not update**; newer revisions break boot with 3 GPUs), Intel Xeon E5-2690 v4 (14C/28T, AVX2), 128 GB (8 x 16 GB DDR4-2400 ECC dual-rank RDIMM, all 8 DIMM slots populated), 1000 W PSU. Board 212B provides 4 memory channels x 2 slots; full population (2 DPC) still runs quad-channel at 2400 MT/s (HP whitepaper: RDIMM only, 128 GB max on Z440 — no LRDIMM support).
* **Host RAM sizing (measured 2026-12-27):** the engine mmaps the expert pack, so host RAM is a hard constraint just like VRAM. Resident footprint measured as `VmRSS` of the `strata --serve` process: ~88 GiB with this pack. With only 64 GB total RAM, the same config thrashes the page cache and re-reads NVMe continuously (jerky inference); with 128 GB the disk is touched once at load (~94 GB cumulative) and stays completely silent during inference.

  What we ran on this station: snapshotted `read_bytes` from `/proc/<pid>/io`, sent one 461-token request to `/v1/chat/completions` (`reasoning_effort: none`, prefill 125.5 tok/s), sampled `vmstat 1` for the whole run, then re-read the same counters. Result: `read_bytes` delta exactly 0, `vmstat` `bi` = 0, `si`/`so` = 0, RSS and page cache flat.

  How to spot this problem (symptoms look like a slow GPU, but it is not the GPU):
  - inference stutters or prompt speed sags and spikes although the model "loaded fine"
  - NVMe is busy *during* generation (`iotop` growing, disk LED flickering) — a healthy engine touches the disk only at load
  - `top` shows non-trivial `%wa` (iowait) while the engine runs
  - `grep VmRSS /proc/$(pgrep -f 'strata --serve')/status` exceeds total RAM: thrashing is guaranteed, no measurement even needed
  - `read_bytes` in `/proc/<pid>/io` increases between two identical requests — on a healthy setup the delta is 0
* **GPUs & PCIe topology:**
  - GPU 0 & GPU 1 (`HIP_VISIBLE_DEVICES=0,1`): 2x AMD Radeon VII 16 GB HBM2 (32 GB VRAM total, `gfx906`) on PCIe 3.0 x16 (~12.9 GB/s real per slot)
  - GPU 2 (isolated display out): NVIDIA GeForce GT 730 driving XFCE4/X11 (~0.3 GB VRAM used), keeping 100% of the 32 GB HBM2 free for weights & KV cache
* **Storage layout:**
  - `/` (btrfs, SATA SSD): OS, `~/Strata` source, `~/rocblas-custom` libs, source GGUF shards (`~/strata-models/qwen38-ud-iq4-xs/`)
  - `/mnt/modele` (ext4, NVMe on a PCIe 3.0 x4 adapter): packed Strata model (`/mnt/modele/qwen38-iq4xs-pack/` — 60 GB `experts.bin` + 1.5 GB `dense.bin` + `profile.bin` + tokenizer)
* **OS & shell:** CachyOS x86_64 (Arch Linux rolling, kernel 7.3.x), `fish` shell
* **Mandatory BIOS settings:** Above 4G Decoding = Enabled, PCIe Link Speed = Gen 3 (x16 + x16), ASPM power saving = Disabled

---

## 3. OS Base + ROCm 10.1.0 Packages + Performance Locks

```bash
# Install ROCm SDK (10.1.0 on CachyOS), LLVM, and build tools:
sudo pacman -Syu
sudo pacman -S rocm-hip-sdk rocm-llvm hipblas rocblas cmake ninja git msgpack-cxx python python-pip
sudo usermod -a -G render,video $USER

# Permanent udev rule forcing DPM performance level to "high" on both
# Radeon VIIs at boot (stops Hynix HBM2 voltage-drop panics):
echo 'SUBSYSTEM=="drm", KERNEL=="card[0-9]*", ATTR{device/vendor}=="0x1002", ATTR{device/power_dpm_force_performance_level}="high"' | sudo tee /etc/udev/rules.d/30-amdgpu-high-perf.rules
sudo udevadm control --reload-rules && sudo udevadm trigger

# Kernel memory tuning for massive mmap'd expert files:
sudo sysctl -w vm.swappiness=10
sudo sysctl -w vm.max_map_count=262144
# (to persist, put both values in /etc/sysctl.d/99-strata.conf)
```

Even on ROCm 10.1, Strata still runs against the **custom `rocBLAS 5.2` + `hipBLAS 3.2` prefix built from the `rocm-7.2.0` branch** (next section) — the same preloaded libraries as v1. Lock the HBM2 clock to **1000 MHz** in LACT as on v1.

---

## 4. Custom rocBLAS 5.2 & hipBLAS 3.2 Build with gfx906 Tensile Patch

(ROCm dropped gfx906 Tensile tables, and LLVM rejects the `op_sel:[0,0] op_sel_hi:[1,1]` modifiers generated for Vega 20's `v_dot4_i32_i8` instruction. Building a custom prefix fixes both cleanly. Full background: [docs/01](01-rocm-gfx906-build.md).)

```bash
mkdir -p ~/rocblas-build && cd ~/rocblas-build
git clone --depth 1 --branch rocm-7.2.0 --filter=blob:none --sparse https://github.com/ROCm/rocm-libraries.git
cd rocm-libraries
git sparse-checkout set projects/rocblas shared/tensile projects/hipblas projects/hipblas-common

cd ~/rocblas-build/rocm-libraries/projects/rocblas
env HIP_PATH=/opt/rocm ROCM_PATH=/opt/rocm CXX=/opt/rocm/llvm/bin/clang++ CC=/opt/rocm/llvm/bin/clang \
cmake -S . -B build -G Ninja \
  -DCMAKE_BUILD_TYPE=Release -DCMAKE_INSTALL_PREFIX=$HOME/rocblas-custom -DGPU_TARGETS=gfx906 \
  -DBUILD_CLIENTS_SAMPLES=OFF -DBUILD_CLIENTS_TESTS=OFF -DBUILD_CLIENTS_BENCHMARKS=OFF \
  -DTensile_CODE_OBJECT_VERSION=default -DTensile_LOGIC=asm_full \
  -DTensile_SEPARATE_ARCHITECTURES=ON -DTensile_LAZY_LIBRARY_LOADING=ON \
  -DTensile_TEST_LOCAL_PATH=$HOME/rocblas-build/rocm-libraries/shared/tensile

# Patch Tensile v_dot4_i32_i8 modifiers for gfx906:
TENSILE_DIR=$(find build/virtualenv -type d -name "Tensile" | head -n 1)
sed -i 's/[[:space:]]*op_sel:\[[^]]*\][[:space:]]*op_sel_hi:\[[^]]*\]//g' "$TENSILE_DIR/Components/MAC_I8X4.py"
sed -i 's/ op_sel:\[0,0\] op_sel_hi:\[1,1\]//' "$TENSILE_DIR/Code.py"
ninja -C build -j 14 install

# Build hipblas-common & hipBLAS against the custom rocBLAS:
cd ~/rocblas-build/rocm-libraries/projects/hipblas-common
cmake -S . -B build -G Ninja -DCMAKE_INSTALL_PREFIX=$HOME/rocblas-custom && ninja -C build install

cd ~/rocblas-build/rocm-libraries/projects/hipblas
env HIP_PATH=/opt/rocm ROCM_PATH=/opt/rocm CXX=/opt/rocm/llvm/bin/clang++ CC=/opt/rocm/llvm/bin/clang \
cmake -S . -B build -G Ninja -DCMAKE_BUILD_TYPE=Release -DCMAKE_INSTALL_PREFIX=$HOME/rocblas-custom \
  -DCMAKE_PREFIX_PATH="$HOME/rocblas-custom;/opt/rocm" -DGPU_TARGETS=gfx906 \
  -DBUILD_CLIENTS_SAMPLES=OFF -DBUILD_CLIENTS_TESTS=OFF -DBUILD_CLIENTS_BENCHMARKS=OFF
ninja -C build -j 14 install
```

---

## 5. MANDATORY PATCH: CUDA gate for Strata 0.1.75.1+ on `gfx906`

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

> Note: the patch is needed **only** when recompiling. Already-built `strata` 0.1.75.2 instances keep working normally. Upstream merged the identical gate in `5dae1c838` (first release carrying it: Strata v0.2.39, engine 0.1.91) — when building engine 0.1.91+ the `AND NOT STRATA_HIP_GFX906` conditions are already in `CMakeLists.txt` and this patch must be skipped (`git apply` would fail on it).

---

## 6. v2 build (engine 0.1.75.2, fresh or recompile)

```bash
cd ~ && git clone https://github.com/Niko1221/Strata.git && cd ~/Strata
python -m venv .venv
.venv/bin/pip install --upgrade pip && .venv/bin/pip install -r terminal/requirements.txt

cd ~/Strata
# 1. apply the CUDA-gate patch above (mandatory on 0.1.75.1+)
# 2. if the service is running, stop it so the executable isn't locked
systemctl --user stop strata.service

env HIP_PATH="/opt/rocm" ROCM_PATH="/opt/rocm" \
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

Verification: `~/Strata/build-906/strata --version` -> `strata 0.1.75.2`.

---

## 7. Pack the GGUF Shards onto NVMe (`/mnt/modele`)

Same tool as v1 (~61.5 GB total: `experts.bin` 60 GB + `dense.bin` 1.5 GB + `profile.bin` + `tokenizer`):

```bash
~/Strata/.venv/bin/python ~/Strata/tools/iq_pack.py \
  --gguf ~/strata-models/qwen38-ud-iq4-xs/UD-IQ4_XS/Qwen3.8-Flash-Next-UD-IQ4_XS-00001-of-00004.gguf \
  --out /mnt/modele/qwen38-iq4xs-pack
```

> **Important:** Strata actively reads the `00001` and `00004` GGUF shards at runtime (via `--native` and `--ple-gguf`), so **keep the source GGUF folder intact** — the pack does not fully replace it.

---

## 8. Verified v2 Launch Config (`~/strata-models/strata-qwen38-radeon7.json`) + Service

Real runtime configuration captured from the live service files (26 Dec 2026). Differs from v1 in three places: `--kv k8v4` + `--max-context 131072`, `--ple-io ram`, and `--conversation-cache-mib 8192`:

> **Note:** paths below like `/home/dan/...` and `/mnt/modele/...` are this rig's real paths — replace them with your own, as literal text. The blocks use quoted heredocs (`cat << 'EOF'`), so a `$HOME` dropped in there will **not** expand.

```bash
mkdir -p ~/strata-models

cat << 'EOF' > ~/strata-models/strata-qwen38-radeon7.json
{
  "exe": "/home/dan/Strata/build-906/strata",
  "pack": "/mnt/modele/qwen38-iq4xs-pack",
  "model_name": "Qwen3.8-Flash-Next-UD-IQ4_XS",
  "tokenizer": "/mnt/modele/qwen38-iq4xs-pack/tokenizer",
  "log": "/tmp/strata-engine.log",
  "args": [
    "--pack", "/mnt/modele/qwen38-iq4xs-pack",
    "--native", "/home/dan/strata-models/qwen38-ud-iq4-xs/UD-IQ4_XS/Qwen3.8-Flash-Next-UD-IQ4_XS-00001-of-00004.gguf",
    "--ple-gguf", "/home/dan/strata-models/qwen38-ud-iq4-xs/UD-IQ4_XS/Qwen3.8-Flash-Next-UD-IQ4_XS-00004-of-00004.gguf",
    "--ple-io", "ram",
    "--expert-profile", "/mnt/modele/qwen38-iq4xs-pack/profile.bin",
    "--layer-split", "27",
    "--split-device", "1",
    "--kv", "k8v4",
    "--kv-resident", "20480",
    "--conversation-cache-mib", "8192",
    "--prompt-cache", "1",
    "--spec", "4",
    "--spec-min-p", "0.5",
    "--prefill", "4096",
    "--max-context", "131072"
  ],
  "env": {
    "LD_PRELOAD": "/home/dan/rocblas-custom/lib/libhipblas.so.3.2 /home/dan/rocblas-custom/lib/librocblas.so.5.2",
    "LD_LIBRARY_PATH": "/home/dan/rocblas-custom/lib:/opt/rocm/lib",
    "ROCBLAS_TENSILE_LIBPATH": "/home/dan/rocblas-custom/lib/rocblas/library",
    "HSA_OVERRIDE_GFX_VERSION": "9.0.6",
    "HIP_VISIBLE_DEVICES": "0,1",
    "HSA_ENABLE_SDMA": "0"
  }
}
EOF
```

> **Note on the original test station:** its live config file still carries `STRATA_HIP_PROMPT_F16=1` in the env — it has run cleanly on this exact stack with the custom libs, and there is no verified reason to touch a working engine. The flag is deliberately **not** copied into the block above: fresh setups should not add it, because on other `gfx906` rigs the community reproducibly corrupted output with it (section 9).

### User `systemd` service (port 8080: Web UI + OpenAI-compatible API)

```bash
mkdir -p ~/.config/systemd/user

cat << 'EOF' > ~/.config/systemd/user/strata.service
[Unit]
Description=Strata LLM Server (Qwen3.8-Flash-Next Dual Radeon VII)
After=network.target

[Service]
LimitMEMLOCK=infinity
Type=simple
WorkingDirectory=/home/dan/Strata
Environment="LD_PRELOAD=/home/dan/rocblas-custom/lib/libhipblas.so.3.2 /home/dan/rocblas-custom/lib/librocblas.so.5.2"
Environment="LD_LIBRARY_PATH=/home/dan/rocblas-custom/lib:/opt/rocm/lib"
Environment="ROCBLAS_TENSILE_LIBPATH=/home/dan/rocblas-custom/lib/rocblas/library"
Environment="HSA_OVERRIDE_GFX_VERSION=9.0.6"
Environment="HIP_VISIBLE_DEVICES=0,1"
Environment="HSA_ENABLE_SDMA=0"
ExecStart=/home/dan/Strata/.venv/bin/python /home/dan/Strata/terminal/serve/server.py --engine strata --config /home/dan/strata-models/strata-qwen38-radeon7.json --host 127.0.0.1 --port 8080
Restart=on-failure
RestartSec=10

[Install]
WantedBy=default.target
EOF

systemctl --user daemon-reload && systemctl --user enable --now strata.service
```

Verification:

```bash
systemctl --user status strata.service
curl -s http://127.0.0.1:8080/v1/models   # model list via the OpenAI-compatible API
```

* **Browser UI:** `http://localhost:8080` (chat + **Monitor** tab with live GPU/KV/tok-s telemetry)
* **OpenAI-compatible API:** `http://localhost:8080/v1` for external clients — or point the official desktop app at it via `Models -> Connect an API Model` (no engine download, no update overwriting your binary).

### Output sanity check (10 seconds)

`/v1/models` proves the model loaded. To prove it **generates clean text**, send one deterministic request and read the answer:

```bash
curl -s http://127.0.0.1:8080/v1/chat/completions \
  -H "Content-Type: application/json" \
  -d '{
    "model": "Qwen3.8-Flash-Next-UD-IQ4_XS",
    "temperature": 0.0,
    "max_tokens": 120,
    "reasoning_effort": "none",
    "messages": [
      {"role": "user", "content": "List the first 10 prime numbers separated by commas, then write one concise sentence explaining why 2 is unique among them."}
    ]
  }'
```

Use the model id printed by `/v1/models` above (ours is `Qwen3.8-Flash-Next-UD-IQ4_XS`; `"model": "local"` is not a valid id). `reasoning_effort: "none"` is required for this check: `Qwen3.8-Flash-Next` thinks by default, and a thinking block alone can eat the whole 120-token budget and return `content: ""` with `finish_reason: "length"` — a healthy install would look broken. This is a text-output check covering prompt processing and generation together, not a prefill probe.

Expected result: `2, 3, 5, 7, 11, 13, 17, 19, 23, 29` followed by one coherent sentence, `finish_reason: "stop"` (measured on the original test station, 2.4 s cold). If you get garbled characters, repetition loops or empty content **with** `reasoning_effort: "none"` set, check whether `STRATA_HIP_PROMPT_F16=1` slipped into the service environment and drop it (section 9). The check tests behavior, not the flag: the original test station keeps the flag and passes this same check clean (section 8).

---

## 9. Measured v2 benchmark

* **Strata 0.1.75.2 (HIP, dual Radeon VII 32 GB HBM2):** `Qwen3.8-Flash-Next-UD-IQ4_XS` at **131,072**-token context, KV cache **`--kv k8v4`** with `--kv-resident 20480`, `--layer-split 27`, MTP spec `4` -> **~36 tok/s** (vs. ~34 tok/s @ 65K in v1 — new engine + 2x context, KV `k8v4`, for a net gain of ~6%).

Benchmark snapshot args (from `~/strata-models/strata-qwen38-radeon7-128k.json`, the file the December benchmark was measured with; the live config in section 8 evolved slightly since):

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

Do **not** add `STRATA_HIP_PROMPT_F16=1` on `gfx906`. A community repro (follow-up comments of 23-24 Dec 2026 in Niko1221/Strata issue 10697, which itself tracks a different `gfx906` bug — 4x `gfx906`, ROCm 10.2, engine 0.1.92) shows it reliably corrupts generated text there (garbled turns, repetition loops, empty content, all gone when the flag is dropped), and the engine's own banner warns the flag is tuned only for `gfx103x` and is not bit-identical to the default. It ran clean on our exact stack (2x Radeon VII, ROCm 10.1, engine 0.1.75.2, the custom libs above), which is why it is not a safe default for other setups. A community benchmark (Niko1221/Strata issue 4159) measured ~27% faster prefill with the flag on MI50 / ROCm 10.1 on a different model and stack; we never measured a benefit on ours and upstream keeps the flag opt-in on gfx906 (auto-on only on gfx103x and the Radeon 780M) — for the correctness posture this guide recommends, the answer is the same: leave it off. If a live config already carries the flag and has a clean record on this exact stack — as the original test station does, where it remains enabled — there is no need to touch a working engine; but fresh setups should not add it, and it stays undocumented and unsupported here.

**What the flag does *not* do** (a widely repeated mistake, worth one paragraph because it shapes how you debug): leaving `STRATA_HIP_PROMPT_F16` unset does **not** fall back to an FP32 prompt path. Checked directly in engine 0.1.75 source (`engine/src/prefill/gemm.cu`, `prompt_f16()` declared in `include/strata/prefill/gemm.hpp`): the default route already runs 16-bit prompt GEMMs — BF16 activations are converted to an FP16 image (`bf16_to_f16_rows`) and the GEMMs accumulate in FP32 (`HIPBLAS_COMPUTE_32F`) — precisely because gfx906 has fast FP16 hardware but no BF16 hardware. Setting `=1` only *also* rounds each 16-bit GEMM's output to FP16, which is why it is not bit-identical to the default and why some `gfx906` setups report corrupted text with it on. Same family of misunderstanding around the `v_dot4_i32_i8` patch earlier in this guide: `v_dot4_i32_i8` is native silicon on Vega 20 (the INT8 dot instruction AMD's answer to NVIDIA's `dp4a`), the patch fixes the codegen the LLVM assembler was rejecting, it emulates nothing.

---

## 10. MI50 / Radeon VII portability

* **AMD Instinct MI50** is also `gfx906` (Vega 20, 16/32 GB HBM2): the patch above and the build flags apply identically. Without a GT 730, the MI50 needs a headless server or `HSA_OVERRIDE_GFX_VERSION=9.0.6` kept active.
* On cards with 32 GB HBM2 (MI50 32 GB) you can raise `--kv-resident` and `--max-context` above 131K.
* **Caution:** on 2 × 16 GB, **the context gets sacrificed, not the language experts** — forcing 256K pushes packed experts out of VRAM and output quality visibly degrades (12/12 -> failures on a fixed Romanian language probe; expert-cache hit rate 92.6% -> 84.6%). Details in the README.

---

## 11. System stability: pinning critical packages (CachyOS / Arch)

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

This block is **fish-only**: `set EXTRA (...)` command substitution and `string join` are fish syntax and fail in bash/zsh. Bash equivalent for the `EXTRA` line:

```bash
EXTRA=$(pacman -Qq | grep -E '^(linux-firmware|amdsmi|comgr|miopen|rccl|roc[a-z]+)' | tr '\n' ' ')
```

Warning: the `sed` above **appends** to the existing `IgnorePkg` line. The `s|^#IgnorePkg.*|...|` variant found in auto-generated guides does not work here, because the line is already active (not commented out).

On the tested station (2× Radeon VII, ROCm 10.1) the line covers **60 packages**: the ROCm/HIP/LLVM stack + `linux-cachyos*` + `nvidia-470xx*` + all 14 `linux-firmware*` modules (including `linux-firmware-amdgpu`, which ships the `vega20_*.bin` microcode) + critical dependencies (`rccl`, `comgr`, `miopen-hip`, `rocfft`, `rocsparse`, `rocprim` etc.) + `lib32-llvm-libs` (symmetry with the blocked `llvm-libs`; useful especially if you run Steam/Wine).

### 2. Maintenance rules

* **Don't wipe the pacman cache aggressively:** keep the `.pkg.tar.zst` archives in `/var/cache/pacman/pkg/` for an instant local downgrade (`sudo pacman -U <file>`). Avoid `sudo pacman -Scc`; to reclaim space use `sudo paccache -k3`.
* **Back up `/etc/pacman.conf`:** on a reinstall, restore the copy **before** the first full `pacman -Syu`, otherwise you risk new ROCm/LLVM versions incompatible with the binaries in `~/Strata/build-906`. On this station the backup lives in `~/backup/` together with the versioned list of installed packages (`pachete-AAAA-LL-ZZ.txt`).
* **Watch the `vega20` microcode:** even with `linux-cachyos` blocked, a `linux-firmware-amdgpu` update can change the behavior of `/lib/firmware/amdgpu/vega20_*.bin`. If you choose not to block the firmware, check `dmesg | grep -i amdgpu` and P2P after every system update.
* **Verify the pin after any intervention:** `checkupdates | grep -iE 'rocm|hip|llvm|rccl|linux-firmware'` must return nothing (possibly just `amdgpu_top`, a plain GPU monitor that doesn't affect the stack).

---

*Links: [README (EN)](../README.md) [README (RO)](../README.ro.md) [v1 — complete end-to-end guide (docs/03)](03-strata-maya-guide.md) [Română version of this guide](04-v2-rocm10-strata-0175.ro.md) [applicable patch](patches/v2-gfx906-inkling2-cuda-gate.patch) [01 — ROCm/Tensile build](01-rocm-gfx906-build.md) [02 — llama.cpp tuning](02-llamacpp-tuning-guide.md)*
