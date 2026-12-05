# Dual AMD Radeon VII (`gfx906`) Local AI Workstation — ROCm 7.2+, `llama.cpp` & Strata Guide

> **O poveste despre cum două plăci Radeon VII (arhitectură `gfx906` / Vega 20, lansate în 2019 cu 16 GB HBM2 și ~1 TB/s lățime de bandă) au fost readuse la viață pentru a rula modele AI locale de până la 98 GB la 34 tok/s pe o stație HP Z440 cu CachyOS.**

---

## 📖 Începutul poveștii și rezumatul configurației

Deși suportul oficial ROCm pentru FP16/BF16 pe `gfx906` a fost oprit, un efort susținut de o lună — incluzând patch-uri în codul Tensile (`v_dot4_i32_i8`), build-uri custom de `rocBLAS 5.2` și `hipBLAS 3.2`, precum și ajustări de BIOS (`Above 4G Decoding`) — a permis obținerea unor performanțe validate în producție:

* **Hardware Stație:** HP Z440 Workstation (BIOS `M60 v02.54`), procesor Intel Xeon E5-2690 v4, 128 GB RAM DDR4-2400 ECC, sursă 1000W ATX.
* **Configurație GPU:** 2× AMD Radeon VII 16 GB HBM2 (`gfx906`, `HIP_VISIBLE_DEVICES=0,1`) + 1× NVIDIA GeForce GT 730 dedicată exclusiv pentru interfața grafică (pentru a elibera 100% din VRAM-ul HBM2).
* **Stocare și OS:** CachyOS (kernel `7.3.6-3-cachyos`) cu piese pe SSD SATA și greutăți MoE pe NVMe PCIe 3.0 x4 (`/mnt/modele`), plus ceasuri MCLK fixate la `1000 MHz` prin LACT.

### Benchmark-uri Reale
* **Strata (`flash_next`):** `Qwen3.8-Flash-Next` (`UD-IQ4_XS`) la context 65K -> **~34.0 tok/s**.
* **llama.cpp (HIP):** `Qwen3.6-27B-MTP` (`Q6_K`) la context 45K -> **30.22 tok/s** (prefill 164.97 tok/s).
* **llama.cpp (HIP):** `Gemma 4 31B` (`Q4_0`) + E2B Draft -> **17.03 – 24.15 tok/s**.

---

## ⚡ Quick Start & Rețeta de Build Strata (`gfx906`)

1. **Instalare pachete de bază (CachyOS / Arch):**
   ```fish
   sudo pacman -S rocm-hip-sdk rocm-llvm hipblas rocblas cmake ninja git msgpack-cxx lact python
   sudo usermod -a -G render,video \$USER
   ```
   2. **When to Build Custom `rocBLAS` vs. Stock `pacman` ROCm:**
   * **`llama.cpp` only:** Can run directly on stock Arch/CachyOS `rocblas` + `hipblas` packages (`sudo pacman -S rocm-hip-sdk hipblas rocblas`) compiled with `-DGGML_HIP=ON -DAMDGPU_TARGETS=gfx906`.
   * **Strata (`flash_next`) & Maximum Pre-fill Speed:** Requires building custom `rocBLAS 5.2` + `hipBLAS 3.2` from the `rocm-7.2.0` branch with the Tensile `v_dot4_i32_i8` patch applied.
3. **Custom Local Paths:** Scripts and docs reference two local ROCm library paths used during testing (`/home/dan/rocblas-custom/lib` for the custom Strata build and `/mnt/Stocare/rocm/lib` for `llama.cpp` launch scripts) alongside `/mnt/modele` for NVMe-packed weights. Update these paths to match your directory layout before running.

---

## 🙏 Credits & Acknowledgments

* **[Country Boy Computers](https://countryboycomputersbg.com)** — Budget AI-Build Challenge & HP Z440 workstation inspiration.
* **[Digital Spaceport](https://youtube.com)** — `Strata` & `Qwen 3.8 Flash Next` testing benchmarks.
* **[Niko1221/Strata](https://github.com)** & **[ggml-org/llama.cpp](https://github.com)** — High-throughput local inference engines.
* **ROCm / `gfx906` Community** — Tensile `v_dot4_i32_i8` patches and Vega 20 kernel workarounds.

2. **Compilare Strata cu suport nativ `gfx906`:**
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

---

## 🛠️ Sinteza lecțiilor de Troubleshooting

Principalele probleme întâmpinate și remediile validate sunt:
* **Limitare putere / Thermal Throttling:** Migrare de la Dell Precision 5820 (plafon VRM 120W) la HP Z440 (135W Xeon E5-2690 v4).
* **Adresare 3 GPU în BIOS:** Actualizare la BIOS `M60 v02.54` și activare *Above 4G Decoding*.
* **Erori Assembler LLVM (`v_dot4_i32_i8`):** Aplicare de patch-uri `sed` pe scripturile `Tensile/Components/MAC_I8X4.py` și `Tensile/Code.py` înainte de build.
* **Librării lipsă (`libhipblas.so.3`):** Înregistrarea căilor custom în `/etc/ld.so.conf.d/rocm-community.conf` și rularea `sudo ldconfig`.
* **Stabilitate HBM2:** Fixarea manuală a frecvențelor HBM2 la `1000 MHz` în LACT și profil agresiv de ventilatoare pentru a preveni căderile de tensiune.

> 💡 *Pentru codul sursă complet al celor 8 tabele detaliate de troubleshooting, scripturile de lansare din `scripts/` și ghidurile aprofundate pe module, consultați fișierele Markdown originale din directorul `docs/` al repository-ului.*

---

## 🙏 Credits & Note de portabilitate

* **Inspirație:** [Country Boy Computers](https://countryboycomputersbg.com) (build HP Z440), [Digital Spaceport](https://youtube.com) (teste Strata), comunitățile ROCm și Strata.
* **Notă:** Asigurați-vă că adaptați căile locale din scripturi (`/home/dan/rocblas-custom` sau `/mnt/Stocare/rocm`) la propriul sistem de fișiere înainte de execuție.
