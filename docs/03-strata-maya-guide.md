# 03 — V1 COMPLETE GUIDE: End-to-End Strata (`flash_next`) Build & Run on Dual Radeon VII (`gfx906`)

This is the **complete v1 guide** (ROCm 7.2+ / Strata 0.1.74 stack): one file that takes you from a bare OS to a running server with a web UI and an OpenAI-compatible API. It is the community's pinned build recipe (pinned by Country Boy Computers in the benchmark video thread), maintained here as the reference v1 document. Measured result: **~34.0 tok/s** sustained generation at **65,536 (65K) context** on `Qwen3.8-Flash-Next` (`UD-IQ4_XS`, ~98 GB).

For the **v2** stack (ROCm 10.1.0 + Strata 0.1.75.2, ~36 tok/s @ 131K context) see the standalone complete guide: [docs/04](04-v2-rocm10-strata-0175.md) (EN) / [docs/04 .ro](04-v2-rocm10-strata-0175.ro.md).

> **One deviation from the original pinned comment:** `STRATA_HIP_PROMPT_F16=1` has been removed from every documented runtime env (24 Dec 2026). A community repro (follow-up comments of 23-24 Dec 2026 in [Niko1221/Strata#10697](https://github.com/Niko1221/Strata/issues/10697) — the issue itself tracks a different `gfx906` bug) shows the flag reliably corrupts generated text on other `gfx906` rigs, with no measured benefit. Everything else is verbatim from the pinned recipe.

---

## 1. Hardware, BIOS & OS Environment

* **Workstation:** HP Z440 Workstation, BIOS **M60 v02.54** (pinned — **do not update**; newer revisions break boot with 3 GPUs), Intel Xeon E5-2690 v4 (14C/28T, AVX2), 128 GB DDR4-2400 ECC (also validated on 64 GB RAM with the guardrails below), 1000 W PSU.
* **GPUs & PCIe topology:**
  - GPU 0 & GPU 1 (`HIP_VISIBLE_DEVICES=0,1`): 2x AMD Radeon VII 16 GB HBM2 (32 GB VRAM total, `gfx906`) on PCIe 3.0 x16 (~12.9 GB/s real per slot)
  - GPU 2 (isolated display out): NVIDIA GeForce GT 730 driving XFCE4/X11 (~0.3 GB VRAM used), keeping 100% of the 32 GB HBM2 free for weights & KV cache
* **Storage layout:**
  - `/` (223 GB btrfs, SATA SSD): OS, `~/Strata` source, `~/rocblas-custom` libs, and source GGUF shards (`~/strata-models/qwen38-ud-iq4-xs/`)
  - `/mnt/modele` (116.8 GB ext4, NVMe on a PCIe 3.0 x4 adapter): packed Strata model (`/mnt/modele/qwen38-iq4xs-pack/` — 60 GB `experts.bin` + 1.5 GB `dense.bin` + `profile.bin` + tokenizer)
* **OS & shell:** CachyOS x86_64 (Arch Linux rolling, kernel 7.3.x), `fish` shell, ROCm 7.2+ / Clang 22 / Ninja
* **Mandatory BIOS settings:** Above 4G Decoding = Enabled, PCIe Link Speed = Gen 3 (x16 + x16), ASPM power saving = Disabled

---

## 2. How the Hybrid VRAM + NVMe + RAM Architecture Works

The 48 layers of **Qwen3.8-Flash-Next** (`UD-IQ4_XS`, ~98 GB total) are distributed across both Radeon VII GPUs using `--layer-split 27`:

* **GPU 0 (`gfx906`):** Layers `0–26`
* **GPU 1 (`gfx906`):** Layers `27–47`
* **Expert placement:** Keeps `10,711` expert slots (`43.6%`) resident directly inside the combined **32 GB HBM2 VRAM**, while memory-mapping the remaining weights from a PCIe 3.0 x4 NVMe SSD (`/mnt/modele`) via `--mmap-experts`.

---

## 3. OS & ROCm Base Setup + Permanent High-Performance DPM Lock

```bash
# Install ROCm SDK, LLVM, and build tools:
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

> The `udev` rule above pins DPM to `high`. For the fine-grained **HBM2 1000 MHz clock lock** (long-term Hynix stability) use LACT — see the debugging notes in the README.

---

## 4. Custom rocBLAS 5.2 & hipBLAS 3.2 Build with gfx906 Tensile Patch

(ROCm 7.2+ dropped gfx906 Tensile tables, and LLVM rejects the `op_sel:[0,0] op_sel_hi:[1,1]` modifiers generated for Vega 20's `v_dot4_i32_i8` instruction. Building a custom prefix fixes both cleanly. Full background: [docs/01](01-rocm-gfx906-build.md).)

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

> If `libhipblas.so.3` goes missing after `sudo`: register the custom paths in `/etc/ld.so.conf.d/rocm-community.conf` and run `sudo ldconfig`.

---

## 5. Clone & Compile Strata for Dual gfx906

```bash
cd ~ && git clone https://github.com/Niko1221/Strata.git && cd ~/Strata
python -m venv .venv
.venv/bin/pip install --upgrade pip && .venv/bin/pip install -r terminal/requirements.txt
# (If a future Strata update renames requirements.txt, check `ls ~/Strata/terminal/*req* ~/Strata/*req*`)

env HIP_PATH="/opt/rocm" ROCM_PATH="/opt/rocm" \
cmake -S engine -B build-906 -G Ninja \
  -DCMAKE_BUILD_TYPE=Release \
  -DCMAKE_C_COMPILER=/opt/rocm/llvm/bin/clang \
  -DCMAKE_CXX_COMPILER=/opt/rocm/llvm/bin/clang++ \
  -DCMAKE_PREFIX_PATH="$HOME/rocblas-custom;/opt/rocm" \
  -DCMAKE_HIP_ARCHITECTURES=gfx906 \
  -DGPU_TARGETS="gfx906;gfx906" \
  -DSTRATA_HIP_GFX906=ON \
  -DSTRATA_AMD_COMMUNITY_TUNING=ON \
  -DSTRATA_NATIVE_EXPERTS=ON \
  -DSTRATA_OWN_CPU_QUANT=ON \
  -DSTRATA_Q6K_EXPERTS=ON \
  -DSTRATA_BUILD_INKLING2=OFF \
  -DSTRATA_GEOMETRY=flash_next
ninja -C build-906 -j 14 strata
```

> **Service note:** before any recompile (`ninja -C build-906 strata`), stop the service with `systemctl --user stop strata.service` — Ninja cannot overwrite a running binary — then restart it with `systemctl --user start strata.service`.

### Shell function (`fish`) & Strata settings (optional, interactive shell)

```fish
mkdir -p ~/.config/fish/functions ~/.config/strata ~/Strata-data

echo "function strata --wraps='/home/dan/Strata/.venv/bin/python /home/dan/Strata/terminal/strata.py' --description 'alias strata /home/dan/Strata/.venv/bin/python /home/dan/Strata/terminal/strata.py'
    /home/dan/Strata/.venv/bin/python /home/dan/Strata/terminal/strata.py \$argv
end" > ~/.config/fish/functions/strata.fish

echo '{
 "data_dir": "/home/dan/Strata-data",
 "installs": [
  "/home/dan/Strata/terminal"
 ]
}' > ~/.config/strata/settings.json
```

### Fast update (`git pull` + rebuild)

```fish
cd ~/Strata
git pull
ninja -C build-906 -j 14 strata
systemctl --user restart strata.service
```

---

## 6. Pack the GGUF Shards onto NVMe (`/mnt/modele`)

Convert the multi-part MoE GGUF weights into a fast NVMe-resident pack (~61.5 GB total: `experts.bin` 60 GB + `dense.bin` 1.5 GB + `profile.bin` + `tokenizer`):

```bash
~/Strata/.venv/bin/python ~/Strata/tools/iq_pack.py \
  --gguf ~/strata-models/qwen38-ud-iq4-xs/UD-IQ4_XS/Qwen3.8-Flash-Next-UD-IQ4_XS-00001-of-00004.gguf \
  --out /mnt/modele/qwen38-iq4xs-pack
```

> **Important:** Strata actively reads the `00001` and `00004` GGUF shards at runtime (via `--native` and `--ple-gguf`), so **keep the source GGUF folder intact** — the pack does not fully replace it.

---

## 7. Verified v1 Launch Config (`~/strata-models/strata-qwen38-radeon7.json`)

Splits all 48 layers via `--layer-split 27` across both 16 GB Radeon VIIs, keeping 10,711 hot expert slots (`43.6%`) resident in HBM2 and streaming the rest from NVMe via `--mmap-experts`, while `--conversation-cache-mib 0` prevents SIGABRT/OOM crashes on 64 GB RAM rigs:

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
    "--expert-profile", "/mnt/modele/qwen38-iq4xs-pack/profile.bin",
    "--layer-split", "27",
    "--split-device", "1",
    "--kv", "int8",
    "--kv-resident", "20480",
    "--conversation-cache-mib", "0",
    "--prompt-cache", "1",
    "--mmap-experts",
    "--spec", "4",
    "--spec-min-p", "0.5",
    "--prefill", "4096",
    "--max-context", "65536"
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

> **128 GB RAM tip:** with 128 GB system RAM you can keep the balanced 64K settings above or raise `--max-context` to `131072` and `--conversation-cache-mib` to `16384`. For the recommended 131K setup on the v2 stack (KV `k8v4`), see [docs/04](04-v2-rocm10-strata-0175.md).

---

## 8. Run as a Background `systemd` Service (Port 8080: Web UI + OpenAI-Compatible API)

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

* **Browser UI:** `http://localhost:8080` (chat + the **Monitor** tab with live GPU/KV/tok-s telemetry)
* **OpenAI-compatible API:** `http://localhost:8080/v1` for external clients — agents, or the official desktop app via `Models -> Connect an API Model`

---

## 9. Portability & Hardware Sizing

1. **Mandatory BIOS settings** (also covered in section 1): Above 4G Decoding `Enabled` (required to address 32 GB VRAM across two GPUs), PCIe Gen 3 (x16 + x16) with ASPM disabled.
2. **Minimum sizing for `Qwen3.8-Flash-Next`** (`--layer-split 27 --kv-resident 20480`):
   * **VRAM:** 32 GB total (2 × 16 GB). On single 16 GB or 24 GB GPUs, lower `--layer-split` (e.g. `12–18`) and `--kv-resident`.
   * **System RAM:** minimum 64 GB (128 GB quad-channel recommended for unrestricted 65K–128K context).
   * **Storage:** PCIe 3.0/4.0 x4 NVMe SSD (~62 GB for the packed model + ~100 GB for source GGUF shards).
3. **The whole `gfx906` family:** the Tensile / LLVM `v_dot4_i32_i8` patches, the `rocBLAS 5.2` / `hipBLAS 3.2` builds and all rules above apply identically on **AMD Instinct MI50** and **Radeon Pro Vega II** (16/32 GB HBM2).
4. **Local paths:** replace `/home/dan/...` and `/mnt/modele/...` with your own `$HOME` and NVMe mount point before running.

---

*Links: [README (EN)](../README.md) [README (RO)](../README.ro.md) [v2 — complete ROCm 10.1.0 guide (EN)](04-v2-rocm10-strata-0175.md) [v2 (RO)](04-v2-rocm10-strata-0175.ro.md) [01 — ROCm/Tensile build](01-rocm-gfx906-build.md) [02 — llama.cpp tuning](02-llamacpp-tuning-guide.md)*
