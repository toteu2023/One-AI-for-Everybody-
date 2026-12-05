# 03 — Building & Running Strata (`flash_next`) on Dual Radeon VII (`gfx906`)

Using **Strata** with NVMe-packed MoE weights (`iq_pack.py`), custom `gfx906` HIP kernels, and `LD_PRELOAD`-injected `rocBLAS 5.2` / `hipBLAS 3.2` achieves **~34.0 tok/s sustained generation at 65,536 (65K) context** on `Qwen3.8-Flash-Next` (`UD-IQ4_XS`).

---

## 1. Hybrid VRAM + NVMe + RAM Architecture

The 48 layers of **Qwen3.8-Flash-Next** (`UD-IQ4_XS`, ~98 GB total) are distributed across both Radeon VII GPUs using `--layer-split 27`:
* **GPU 0 (`gfx906`):** Layers `0–26`
* **GPU 1 (`gfx906`):** Layers `27–47`
* **Expert Placement:** Keeps `10,711` expert slots (`43.6%`) resident directly inside the combined **32 GB HBM2 VRAM**, while memory-mapping the remaining weights from a PCIe 3.0 x4 NVMe SSD (`/mnt/modele`) via `--mmap-experts`.

---

## 2. Cloning & Setting Up the Python Environment (`.venv`)

```bash
sudo pacman -S --needed python python-pip
cd ~
git clone https://github.com
cd ~/Strata

python -m venv .venv
.venv/bin/pip install --upgrade pip
.venv/bin/pip install -r terminal/requirements.txt
```
*(Note: If a future Strata update renames `requirements.txt`, check `ls ~/Strata/terminal/*req* ~/Strata/*req*`.)*

---

## 3. Compiling & Updating the Strata C++/HIP Engine (`gfx906`)

### Initial Build (`fish` shell)
```fish
cd ~/Strata

env HIP_PATH="/opt/rocm" ROCM_PATH="/opt/rocm" \
cmake -S engine -B build-906 -G Ninja \
  -DCMAKE_BUILD_TYPE=Release \
  -DCMAKE_C_COMPILER=/opt/rocm/llvm/bin/clang \
  -DCMAKE_CXX_COMPILER=/opt/rocm/llvm/bin/clang++ \
  -DCMAKE_PREFIX_PATH="\$HOME/rocblas-custom;/opt/rocm" \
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

### Shell Function (`fish`) & Strata Settings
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

### Fast Update (`git pull` + Rebuild)
```fish
cd ~/Strata
git pull
ninja -C build-906 -j 14 strata
systemctl --user restart strata.service
```

---

## 4. Packing GGUF Models onto NVMe (`/mnt/modele`)

Convert multi-part MoE GGUF weights into a fast NVMe-resident pack (~61.5 GB total: `experts.bin` 60 GB + `dense.bin` 1.5 GB + `profile.bin` + `tokenizer`):

```fish
/home/dan/Strata/.venv/bin/python /home/dan/Strata/tools/iq_pack.py \
  --gguf /home/dan/strata-models/qwen38-ud-iq4-xs/UD-IQ4_XS/Qwen3.8-Flash-Next-UD-IQ4_XS-00001-of-00004.gguf \
  --out /mnt/modele/qwen38-iq4xs-pack
```

---

## 5. Server Configuration (`~/strata-models/strata-qwen38-radeon7.json`)

> **128 GB RAM Tip:** With 128 GB system RAM installed, you can keep the balanced 64K settings below or increase `--max-context` to `131072` (128K) and `--conversation-cache-mib` to `16384`.

```fish
mkdir -p ~/strata-models

echo '{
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
    "HSA_ENABLE_SDMA": "0",
    "STRATA_HIP_PROMPT_F16": "1"
  }
}' > ~/strata-models/strata-qwen38-radeon7.json
```

---

## 6. User `systemd` Service (`~/.config/systemd/user/strata.service`)

```fish
mkdir -p ~/.config/systemd/user

echo '[Unit]
Description=Strata Local AI Server (Dual Radeon VII gfx906)
After=network.target

[Service]
Type=simple
WorkingDirectory=/home/dan/Strata
ExecStart=/home/dan/Strata/.venv/bin/python /home/dan/Strata/terminal/strata.py serve --config /home/dan/strata-models/strata-qwen38-radeon7.json
Restart=on-failure
RestartSec=5

[Install]
WantedBy=default.target' > ~/.config/systemd/user/strata.service

systemctl --user daemon-reload
systemctl --user enable --now strata.service
```

---

## 7. Hardware, BIOS & Portability Requirements

1. **Mandatory BIOS Settings:**
   * **Above 4G Decoding:** `Enabled` *(required to address 32 GB VRAM across two GPUs)*
   * **Resizable BAR / Smart Access Memory:** `Enabled` *(improves CPU ↔ GPU transfer bandwidth)*
   * **PCIe Link Speed:** `Gen 3 (x16 + x16)` with aggressive PCIe **ASPM** power-saving disabled.
2. **Minimum Hardware Sizing for `Qwen3.8-Flash-Next` (`--layer-split 27 --kv-resident 20480`):**
   * **VRAM:** 32 GB total (2 × 16 GB). On single 16 GB or 24 GB GPUs, lower `--layer-split` (e.g., `12–18`) and `--kv-resident`.
   * **System RAM:** Minimum 64 GB (128 GB Quad-Channel recommended for unrestricted 65K–128K context).
   * **Storage:** PCIe 3.0/4.0 x4 NVMe SSD (~62 GB for the packed model + ~100 GB for source GGUF shards).
3. **Custom User Paths:** Replace `/home/dan/...` and `/mnt/modele/...` with your own `$HOME` and NVMe mount points.
