# 01 — Building Custom ROCm 7.2+ (`rocBLAS 5.2` & `hipBLAS 3.2`) for AMD Radeon VII (`gfx906`)

Starting with ROCm 7.2+, AMD removed precompiled Tensile tables for Vega 20 (`gfx906`), and the bundled LLVM assembler rejects the `op_sel:[0,0] op_sel_hi:[1,1]` modifiers generated for the `v_dot4_i32_i8` instruction on `gfx906`.

This guide documents how to patch Tensile and compile a working `rocBLAS 5.2` and `hipBLAS 3.2` userspace on **CachyOS / Arch Linux**.

---

## 1. Base System & ROCm Packages (CachyOS / `fish` shell)

```bash
sudo pacman -Syu
sudo pacman -S rocm-hip-sdk rocm-llvm hipblas rocblas cmake ninja git msgpack-cxx

sudo usermod -a -G render,video "$USER"
fish_add_path /opt/rocm/bin /opt/rocm/llvm/bin
set -Ux ROCM_PATH /opt/rocm
set -Ux HIP_PATH /opt/rocm
set -Ux HSA_OVERRIDE_GFX_VERSION 9.0.6
set -Ux HIP_VISIBLE_DEVICES 0,1
```

### Permanent `udev` Rule for High Performance Mode
Forces all AMD compute GPUs (`0x1002`) into `high` DPM performance state at boot:

```bash
echo 'SUBSYSTEM=="drm", KERNEL=="card[0-9]*", ATTR{device/vendor}=="0x1002", ATTR{device/power_dpm_force_performance_level}="high"' | sudo tee /etc/udev/rules.d/30-amdgpu-high-perf.rules
sudo udevadm control --reload-rules && sudo udevadm trigger
```

*(Note: If you also use an AMD GPU for desktop display output, adjust the rule or `HIP_VISIBLE_DEVICES` accordingly after checking `rocminfo`.)*

---

## 2. Patching Tensile & Compiling `rocBLAS 5.2` + `hipBLAS 3.2`

### Step 1: Sparse-clone `rocm-libraries` (`rocm-7.2.0`)
```bash
mkdir -p ~/rocblas-build && cd ~/rocblas-build
git clone --depth 1 --branch rocm-7.2.0 --filter=blob:none --sparse https://github.com
cd rocm-libraries
git sparse-checkout set projects/rocblas shared/tensile projects/hipblas projects/hipblas-common
```

### Step 2: Configure `rocBLAS` for `gfx906`
```bash
cd ~/rocblas-build/rocm-libraries/projects/rocblas
env HIP_PATH=/opt/rocm ROCM_PATH=/opt/rocm \
    CXX=/opt/rocm/llvm/bin/clang++ CC=/opt/rocm/llvm/bin/clang \
cmake -S . -B build -G Ninja \
  -DCMAKE_BUILD_TYPE=Release \
  -DCMAKE_INSTALL_PREFIX=\$HOME/rocblas-custom \
  -DGPU_TARGETS=gfx906 \
  -DBUILD_CLIENTS_SAMPLES=OFF \
  -DBUILD_CLIENTS_TESTS=OFF \
  -DBUILD_CLIENTS_BENCHMARKS=OFF \
  -DTensile_CODE_OBJECT_VERSION=default \
  -DTensile_LOGIC=asm_full \
  -DTensile_SEPARATE_ARCHITECTURES=ON \
  -DTensile_LAZY_LIBRARY_LOADING=ON \
  -DTensile_TEST_LOCAL_PATH=\$HOME/rocblas-build/rocm-libraries/shared/tensile
```

### Step 3: Patch Tensile (`MAC_I8X4.py` & `Code.py`) for `v_dot4_i32_i8`
```bash
set TENSILE_DIR (find build/virtualenv -type d -name "Tensile" | head -n 1)
sed -i 's/[[:space:]]*op_sel:\[[^]]*\][[:space:]]*op_sel_hi:\[[^]]*\]//g' "\$TENSILE_DIR/Components/MAC_I8X4.py"
sed -i 's/ op_sel:\[0,0\] op_sel_hi:\[1,1\]//' "\$TENSILE_DIR/Code.py"
```

### Step 4: Build & Install `rocBLAS`
```bash
ninja -C build -j 14 install
```

### Step 5: Build & Install `hipblas-common` and `hipBLAS`
```bash
cd ~/rocblas-build/rocm-libraries/projects/hipblas-common
cmake -S . -B build -G Ninja -DCMAKE_INSTALL_PREFIX=\$HOME/rocblas-custom
ninja -C build install

cd ~/rocblas-build/rocm-libraries/projects/hipblas
env HIP_PATH=/opt/rocm ROCM_PATH=/opt/rocm \
    CXX=/opt/rocm/llvm/bin/clang++ CC=/opt/rocm/llvm/bin/clang \
cmake -S . -B build -G Ninja \
  -DCMAKE_BUILD_TYPE=Release \
  -DCMAKE_INSTALL_PREFIX=\$HOME/rocblas-custom \
  -DCMAKE_PREFIX_PATH="\$HOME/rocblas-custom;/opt/rocm" \
  -DGPU_TARGETS=gfx906 \
  -DBUILD_CLIENTS_SAMPLES=OFF \
  -DBUILD_CLIENTS_TESTS=OFF \
  -DBUILD_CLIENTS_BENCHMARKS=OFF
ninja -C build -j 14 install
```

*(You can safely delete `~/rocblas-build` afterward to reclaim SSD space.)*

---

## 3. Register Custom Libraries System-Wide (`ldconfig`)

When running `llama-server` with `sudo` (for `nice -n -20` or sysfs clock locks), `sudo` strips `LD_LIBRARY_PATH`. Register your custom library path permanently so `libhipblas.so.3` and `librocblas.so.5` are always found:

```bash
sudo sh -c 'echo "/home/dan/rocblas-custom/lib" > /etc/ld.so.conf.d/rocm-community.conf'
sudo ldconfig
```
*(Adjust `/home/dan/rocblas-custom/lib` or `/mnt/Storage/rocm/lib` to match your actual path.)*

---

## 4. Hynix HBM2 Stability & Thermal Protection

* **LACT Cooling Control:** Use **LACT** with an aggressive fan curve and continuously monitor **Junction temperature** to prevent HBM2 overheating and thermal throttling under sustained 45K–65K context loads.
* **1000 MHz MCLK Lock:** Locking `power_dpm_force_performance_level` to `manual` and `hbm2_clock_table` to `1000` stops dynamic clock shifts that cause voltage-drop panics on sensitive Hynix HBM2 controllers.

---

## 5. Platform Migration Notes — Dell Precision 5820 → HP Z440

This stack was originally validated on a Dell Precision 5820 before moving to the HP Z440. The hardware findings that drove the migration:

* **Motherboard revision TDP cap (120 W):** older Dell Precision 5820 motherboard revisions refuse CPUs above 120 W TDP (no boot with Xeon W-2235 or higher). The HP Z440 accepts the 135 W Xeon E5-2690 v4 with 128 GB ECC and a 1000 W PSU, removing the ceiling entirely.
* **BIOS BAR/MMIO mapping breakage:** the Dell 5820 only booted reliably on BIOS **2.41.0** — the **2.50.2** update bricked boot with 3 GPUs. Newer workstation BIOS revisions (Dell 5820 / HP Z440) silently change the default PCIe memory-space mapping (Above 4G Decoding MMIO window, an option hidden from the standard BIOS menus). With 2 × 16 GB HBM2 cards (32 GB total VRAM), the addressing window exceeds the default mapping and POST hangs. Keep the Dell on 2.41.0 and the HP Z440 strictly on **M60 v02.54 (2020-06-12)** with *Above 4G Decoding* enabled — always record the last-known-good BIOS version per setup.
* **Mixed AMD display-card conflict (Option ROM):** mixing three AMD GPUs from different generations/architectures (2 × Vega 20 + 1 × Polaris `Radeon Pro WX 2100`) creates Option ROM / `amdgpu` initialization conflicts at boot. An old NVIDIA display card (GT 730, GK208B, `nvidia-470xx-dkms` driver, X11 session) cleanly separates the display stack from the ROCm/HIP stack. For reliable POST with 32 GB of mapped HBM2, use a PS/2 keyboard and a low-resolution HD monitor on the GT 730 (what worked on this rig; not verified as a universal requirement).
