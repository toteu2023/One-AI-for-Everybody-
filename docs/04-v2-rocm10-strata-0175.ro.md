# GHID V2 COMPLET — Stack ROCm 10.1.0 + Strata Engine/Control 0.1.75.2 pe `gfx906`, end-to-end (decembrie 2026)

*Citeste aceasta versiune si in engleza: [English](04-v2-rocm10-strata-0175.md)*

> **Placi acoperite:** AMD Radeon VII si AMD Instinct MI50 — ambele `gfx906` / Vega 20.

Acest ghid este **standalone si end-to-end**: OS gol -> ROCm 10.1.0 -> `rocBLAS 5.2`/`hipBLAS 3.2` custom -> Strata 0.1.75.2 (cu patch-ul obligatoriu „CUDA gate" pentru `gfx906`) -> model packed -> serviciu `systemd` cu interfata web + API compatibil OpenAI pe portul 8080. Documentatia v1 (ROCm 7.2+ / Strata 0.1.74) ramane disponibila ca [ghid v1 complet (docs/03)](03-strata-maya-guide.md); ce se schimba la v2 este versiunea stack-ului si fereastra de context — **~36 tok/s la context de 131.072 de tokeni**.

---

## 1. Ce este v2 si ce ramane la fel

| Componenta | v1 | v2 |
|---|---|---|
| Distro / kernel | CachyOS `7.3.6-3-cachyos` | CachyOS `7.3.6-3-cachyos` (neschimbat) |
| ROCm | 7.2+ (custom, branch `rocm-7.2.0`) | **10.1.0** (`pacman`: `rocm-core 10.1.0`, `hipblas 10.1`, `rocblas 10.1`) |
| LLVM | ROCm-llvm din branch-ul `rocm-7.2.0` | **23.1.5** |
| Strata Engine + Control | 0.1.74 | **0.1.75.2** |
| `llama.cpp` (HIP) | commit din 2026-11 | commit `918fe468d` (2026-11-28) |
| Context / KV | 65K, `--kv int8` | **131.072, `--kv k8v4`** |
| Hardware | HP Z440, 2x Radeon VII 16 GB HBM2 | **neschimbat** |

Neschimbate fata de v1 si **incluse inline mai jos** ca sa functioneze acest fisier singur: build-urile custom `rocBLAS 5.2` + `hipBLAS 3.2` (preincarcat la runtime prin `LD_PRELOAD`, care suprascrie simbolurile rocBLAS/hipBLAS de sistem la nivelul intregului proces — tine-l limitat la mediul serviciului din exemplele de mai jos), patch-urile Tensile `v_dot4_i32_i8`, blocarea de performanta `udev`, blocarea HBM2 la 1000 MHz si izolarea VRAM prin GT 730.

---

## 2. Hardware, BIOS si mediul de sistem

* **Statie de lucru:** HP Z440 Workstation, BIOS **M60 v02.54** (pinat, **nu actualiza**; versiunile mai noi blocheaza boot-ul cu 3 GPU-uri), Intel Xeon E5-2690 v4 (14C/28T, AVX2), 128 GB (8 x 16 GB DDR4-2400 ECC dual-rank RDIMM, toate cele 8 sloturi populare), sursa 1000W. Placa 212B are 4 canale x 2 sloturi; si la 2 DIMM pe canal ruleaza quad-channel la 2400 MT/s (whitepaper HP: doar RDIMM, max 128 GB pe Z440, fara LRDIMM).
* **Dimensionarea RAM gasda (masurat 2026-12-27):** motorul mapheaza expertii prin mmap, deci RAM-ul gazda e restrictie la fel ca VRAM. Amprenta rezidenta masurata ca `VmRSS` al procesului `strata --serve`: ~88 GiB cu acest pack. Cu doar 64 GB RAM total, aceeasi configuratie bate page cache-ul si reciteste NVMe continuu (inference sacadat); cu 128 GB discul e citit o singura data la incarcare (~94 GB cumulat) si tace complet in timpul inferentei.

  Ce am rulat pe statia noastra: am inregistrat `read_bytes` din `/proc/<pid>/io` inainte, am trimis o cerere de 461 tokeni pe `/v1/chat/completions` (`reasoning_effort: none`, prefill 125.5 tok/s), am esantionat `vmstat 1` pe toata rulara, apoi am recitit aceleasi contoare. Rezultat: delta `read_bytes` fix 0, `vmstat` `bi` = 0, `si`/`so` = 0, RSS si page cache plate.

  Cum recunosti problema la tine (simptomele arata a GPU incet, dar nu GPU-ul e):
  - inference sacadeaza, viteza de prompt scade sau are creste bruste desi modelul "s-a incarcat normal"
  - NVMe e ocupat *in timpul* generarii (`iotop` creste, led-ul discului clipeste) — un motor sanatos atinge discul doar la incarcare
  - `top` arata `%wa` (iowait) vizibil cat motorul ruleaza
  - `grep VmRSS /proc/$(pgrep -f 'strata --serve')/status` e mai mare decat RAM-ul total: thrashing garantat, nici nu mai trebuie masurat
  - `read_bytes` din `/proc/<pid>/io` creste intre doua cereri identice — la un setup sanatos delta e 0
* **GPU-uri si topologie PCIe:**
  - GPU 0 si GPU 1 (`HIP_VISIBLE_DEVICES=0,1`): 2x AMD Radeon VII 16 GB HBM2 (32 GB VRAM total, `gfx906`) pe PCIe 3.0 x16 (~12.9 GB/s efectivi per slot)
  - GPU 2 (iesire video izolata): NVIDIA GeForce GT 730 care piloteaza XFCE4/X11 (~0.3 GB VRAM), eliberand 100% din HBM2 pentru greutati si KV cache
* **Stocare:**
  - `/` (btrfs, SSD SATA): OS, sursa `~/Strata`, librarii `~/rocblas-custom` si shard-urile GGUF sursa (`~/strata-models/qwen38-ud-iq4-xs/`)
  - `/mnt/modele` (ext4, NVMe pe adaptor PCIe 3.0 x4): pack-ul Strata (`/mnt/modele/qwen38-iq4xs-pack/` — 60 GB `experts.bin` + 1.5 GB `dense.bin` + `profile.bin` + tokenizer)
* **OS si shell:** CachyOS x86_64 (Arch Linux rolling, kernel 7.3.x), shell `fish`
* **Setari BIOS obligatorii:** Above 4G Decoding = Enabled, PCIe Link Speed = Gen 3 (x16 + x16), economie de energie ASPM = Disabled

---

## 3. Baza OS + pachete ROCm 10.1.0 + blocari de performanta

```bash
# Instalare ROCm SDK (10.1.0 pe CachyOS), LLVM si unelte de compilare:
sudo pacman -Syu
sudo pacman -S rocm-hip-sdk rocm-llvm hipblas rocblas cmake ninja git msgpack-cxx python python-pip
sudo usermod -a -G render,video $USER

# Regula udev permanenta: forteaza nivelul DPM "high" pe ambele Radeon VII la boot
# (previne panica de cadere de tensiune HBM2 Hynix):
echo 'SUBSYSTEM=="drm", KERNEL=="card[0-9]*", ATTR{device/vendor}=="0x1002", ATTR{device/power_dpm_force_performance_level}="high"' | sudo tee /etc/udev/rules.d/30-amdgpu-high-perf.rules
sudo udevadm control --reload-rules && sudo udevadm trigger

# Tuning memorie pentru fisierele expertilor mapate masiv prin mmap:
sudo sysctl -w vm.swappiness=10
sudo sysctl -w vm.max_map_count=262144
# (pentru persistenta, pune cele doua valori intr-un fisier /etc/sysctl.d/99-strata.conf)
```

Chiar si pe ROCm 10.1, Strata ruleaza in continuare impotriva **prefixului custom `rocBLAS 5.2` + `hipBLAS 3.2` construit din branch-ul `rocm-7.2.0`** (sectiunea urmatoarea) — aceleasi librarii preincarcate ca in v1. Blocheaza ceasul HBM2 la **1000 MHz** in LACT, la fel ca in v1.

---

## 4. Build custom rocBLAS 5.2 si hipBLAS 3.2 cu patch Tensile gfx906

(ROCm a renuntat la tabelele Tensile pentru `gfx906`, iar LLVM respinge modifierii `op_sel:[0,0] op_sel_hi:[1,1]` generati pentru instructiunea `v_dot4_i32_i8` de pe Vega 20. Un prefix custom rezolva curat amandoua. Detaliu extins: [docs/01](01-rocm-gfx906-build.md).)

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

# Patch pentru Tensile: modifieri v_dot4_i32_i8 pentru gfx906
TENSILE_DIR=$(find build/virtualenv -type d -name "Tensile" | head -n 1)
sed -i 's/[[:space:]]*op_sel:\[[^]]*\][[:space:]]*op_sel_hi:\[[^]]*\]//g' "$TENSILE_DIR/Components/MAC_I8X4.py"
sed -i 's/ op_sel:\[0,0\] op_sel_hi:\[1,1\]//' "$TENSILE_DIR/Code.py"
ninja -C build -j 14 install

# Build hipblas-common si hipBLAS impotriva rocBLAS custom:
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

## 5. PATCH OBLIGATORIU: CUDA gate pentru Strata 0.1.75.1+ pe `gfx906`

**Problema:** incepand cu Strata Engine **0.1.75.1**, subdirectorul `engine/src/inkling2/` contine plug-inuri CUDA care sunt cuplate **automat** ori de cate ori `STRATA_ENABLE_CUDA` este activat. Pe configuratii pure-HIP pe `gfx906` (Radeon VII / Instinct MI50) asta face ca CMake sa incerce tinta NVIDIA si **build-ul pica** inainte sa apuce HIP/ROCm.

**Remedierea (obligatorie):** in `engine/src/inkling2/CMakeLists.txt`, adauga `AND NOT STRATA_HIP_GFX906` la conditiile `STRATA_ENABLE_CUDA`, ca poarta CUDA sa fie dezactivata pentru tintele comunitatii `gfx906`.

### Diff-ul real aplicat (linii 195 si 239, engine 0.1.75.2)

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

### Aplicare rapida

```fish
cd ~/Strata
git apply ~/One-AI-for-Everybody-/docs/patches/v2-gfx906-inkling2-cuda-gate.patch
```

Sau manual cu `sed` (acelasi efect, ambele locuri):

```fish
sed -i 's/^if(STRATA_ENABLE_CUDA)$/if(STRATA_ENABLE_CUDA AND NOT STRATA_HIP_GFX906)/' engine/src/inkling2/CMakeLists.txt
sed -i 's/AND STRATA_ENABLE_CUDA)$/AND STRATA_ENABLE_CUDA AND NOT STRATA_HIP_GFX906)/' engine/src/inkling2/CMakeLists.txt
```

> Nota: patch-ul e necesar **doar** la recompilare. Instantele `strata` 0.1.75.2 deja compilate continua sa functioneze normal. Upstream a preluat aceeasi poarta in `5dae1c838` (prima versiune care o contine: Strata v0.2.39, engine 0.1.91) — la compilarea unui engine 0.1.91+ conditiile `AND NOT STRATA_HIP_GFX906` exista deja in `CMakeLists.txt` si patch-ul se sare (`git apply` ar esua pe el).

---

## 6. Build v2 (engine 0.1.75.2, de la zero sau recompilare)

```bash
cd ~ && git clone https://github.com/Niko1221/Strata.git && cd ~/Strata
python -m venv .venv
.venv/bin/pip install --upgrade pip && .venv/bin/pip install -r terminal/requirements.txt

cd ~/Strata
# 1. aplica patch-ul CUDA gate de mai sus (obligatoriu la 0.1.75.1+)
# 2. daca serviciul ruleaza, opreste-l ca sa nu fie blocat executabilul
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

Verificare: `~/Strata/build-906/strata --version` -> `strata 0.1.75.2`.

---

## 7. Pack-ul GGUF pe NVMe (`/mnt/modele`)

Aceealasi tool ca in v1 (~61.5 GB total: `experts.bin` 60 GB + `dense.bin` 1.5 GB + `profile.bin` + `tokenizer`):

```bash
~/Strata/.venv/bin/python ~/Strata/tools/iq_pack.py \
  --gguf ~/strata-models/qwen38-ud-iq4-xs/UD-IQ4_XS/Qwen3.8-Flash-Next-UD-IQ4_XS-00001-of-00004.gguf \
  --out /mnt/modele/qwen38-iq4xs-pack
```

> **Important:** Strata citeste activ shard-urile `00001` si `00004` si la runtime (prin `--native` si `--ple-gguf`), deci **pastreaza folderul GGUF sursa intact** — pack-ul nu il inlocuieste complet.

---

## 8. Configul v2 verificat (`~/strata-models/strata-qwen38-radeon7.json`) + serviciul

Config real de runtime, capturat din fisierele serviciului activ (26 dec 2026). Difera de v1 in trei locuri: `--kv k8v4` + `--max-context 131072`, `--ple-io ram` si `--conversation-cache-mib 8192`:

> **Nota:** caile de tip `/home/dan/...` si `/mnt/modele/...` de mai jos sunt cele reale de pe acest rig — inlocuieste-le cu ale tale, ca text literal. Blocurile folosesc heredoc cu ghilimele (`cat << 'EOF'`), deci un `$HOME` aruncat acolo **nu** se expandeaza.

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

> **Nota pe statia originala de test:** fisierul ei de config activ inca pastreaza `STRATA_HIP_PROMPT_F16=1` in mediu — la noi a mers curat pe acest stack exact, cu lib-urile custom, si nu exista un motiv verificat sa atingi un motor functionabil. Flag-ul **nu** a fost copiat intentionat in blocul de mai sus: configurarile noi nu trebuie sa-l adauge, pentru ca pe alte rig-uri `gfx906` comunitatea a raportat text corupt reproductibil cu el (sectiunea 9).

### Serviciu `systemd` de utilizator (port 8080: interfata web + API compatibil OpenAI)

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

Verificare:

```bash
systemctl --user status strata.service
curl -s http://127.0.0.1:8080/v1/models   # lista modelelor prin API-ul compatibil OpenAI
```

* **Interfata de browser:** `http://localhost:8080` (chat + tab-ul **Monitor** cu telemetrie GPU/KV/tok-s in timp real)
* **API compatibil OpenAI:** `http://localhost:8080/v1` pentru clienti externi — sau indreapta aplicatia desktop oficiala spre el prin `Models -> Connect an API Model` (fara descarcare de motor, fara update care sa-ti suprascrie binarul).

### Verificare de sanatate a outputului (10 secunde)

`/v1/models` demonstreaza ca modelul s-a incarcat. Ca sa demonstrezi ca **genereaza text curat**, trimite o singura cerere determinista si citeste raspunsul:

```bash
curl -s http://127.0.0.1:8080/v1/chat/completions \
  -H "Content-Type: application/json" \
  -d '{
    "model": "Qwen3.8-Flash-Next-UD-IQ4_XS",
    "temperature": 0.0,
    "max_tokens": 120,
    "reasoning_effort": "none",
    "messages": [
      {"role": "user", "content": "Enumera primele 10 numere prime separate prin virgula, apoi scrie o singura propozitie scurta care explica de ce numarul 2 este unic printre ele."}
    ]
  }'
```

Foloseste id-ul modelului afisat de `/v1/models` mai sus (al nostru e `Qwen3.8-Flash-Next-UD-IQ4_XS`; `"model": "local"` nu e un id valid). `reasoning_effort: "none"` este obligatoriu pentru acest test: `Qwen3.8-Flash-Next` gândește implicit, iar un bloc de reasoning singur poate manca tot bugetul de 120 de tokeni si poate intoarce `content: ""` cu `finish_reason: "length"` — o instalare sanatoasa ar parea stricata. Este un test de text care acopera impreuna procesarea promptului si generarea, nu o sondă separata de prefill.

Rezultat asteptat: `2, 3, 5, 7, 11, 13, 17, 19, 23, 29` urmat de o singura propozitie coerenta, `finish_reason: "stop"` (masurat pe statia originala de test, 2.4 s la rece). Daca primesti caractere corupte, bucle de repetitie sau continut gol **cu** `reasoning_effort: "none"` setat, verifica daca `STRATA_HIP_PROMPT_F16=1` s-a strecurat in mediul serviciului si scoate-l (sectiunea 9). Testul verifica comportamentul, nu flag-ul: statia originala de test pastreaza flag-ul si trece acelasi test curat (sectiunea 8).

---

## 9. Benchmark v2 masurat

* **Strata 0.1.75.2 (HIP, dual Radeon VII 32 GB HBM2):** `Qwen3.8-Flash-Next-UD-IQ4_XS` la context **131.072** tokeni, KV cache **`--kv k8v4`** cu `--kv-resident 20480`, `--layer-split 27`, MTP spec `4` -> **~36 tok/s** (vs. ~34 tok/s @ 65K in v1 — engine nou + context de 2x, KV `k8v4`, pentru un castig net de ~6%).

Snapshot de argumente de la benchmark (din `~/strata-models/strata-qwen38-radeon7-128k.json`, fisierul cu care s-a masurat benchmark-ul din decembrie; configul activ din sectiunea 8 a evoluat usor dupa aceea):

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

**Nu adauga** `STRATA_HIP_PROMPT_F16=1` pe `gfx906`. Un repro al comunitatii (comentariile de follow-up din 23-24 dec 2026 de pe Niko1221/Strata issue 10697, care urmareste el insa un alt bug `gfx906` — 4x `gfx906`, ROCm 10.2, engine 0.1.92) arata ca flag-ul strica sigur textul generat acolo (tururi haotice, bucle de repetitie, continut gol, toate disparand cand flag-ul e scos), iar banner-ul engine-ului avertizeaza ca flag-ul e calibrat doar pentru `gfx103x` si nu este identic bit cu bit cu implicitul. La noi a mers curat pe stack-ul exact (2x Radeon VII, ROCm 10.1, engine 0.1.75.2, lib-urile custom de mai sus), ceea ce e tocmai motivul pentru care nu e o implicita sigura pe alte configuratii. Un benchmark al comunitatii (Niko1221/Strata issue 4159) a masurat ~27% prefill mai rapid cu flag-ul pe MI50 / ROCm 10.1 pe alt model si alt stack; noi nu am masurat niciun beneficiu pe al nostru, iar upstream pastreaza flag-ul opt-in pe gfx906 (auto-on doar pe gfx103x si Radeon 780M) — pentru pozitia de corectitudine a acestui ghid, raspunsul e acelasi: lasa-l oprit. Daca un config activ are deja flag-ul si are record curat pe acest stack exact — cum e statia originala de test, unde ramane activ — nu e nevoie sa atingi un motor care functioneaza; dar configurarile noi nu trebuie sa-l adauge, iar aici flag-ul ramane nedocumentat si nesustinut.

**Ce NU face flag-ul** (o greșeală repetată des online, și care strică diagnoza când te lovești de ea): dacă lași `STRATA_HIP_PROMPT_F16` nedefinit, Strata nu cade pe o rută FP32 la prompt. Verificat direct in sursa engine 0.1.75 (`engine/src/prefill/gemm.cu`, iar `prompt_f16()` declarata in `include/strata/prefill/gemm.hpp`): ruta implicita ruleaza deja GEMM-uri de prompt pe 16 biți — activările BF16 sunt convertite intr-o imagine FP16 (`bf16_to_f16_rows`) iar GEMM-urile acumulează in FP32 (`HIPBLAS_COMPUTE_32F`) — exact pentru ca gfx906 are hardware FP16 rapid dar nu are BF16. Cu `=1` se rotejește *și* ieșirea fiecărui GEMM pe 16 biți la FP16, de aceea nu e identic bit cu bit cu implicitul și de aceea unele setup-uri `gfx906` raportează text corupt cu el pornit. Aceeași familie de neintelegeri inconjoara patch-ul `v_dot4_i32_i8` din inceputul ghidului: `v_dot4_i32_i8` este siliciu nativ pe Vega 20 (instrucțiunea AMD de produs scalar pe int8, echivalentul lui `dp4a` de la NVIDIA), patch-ul repară generarea de cod pe care LLVM-ul o respingea, nu emulează nimic.

---

## 10. Portabilitate MI50 / Radeon VII

* **AMD Instinct MI50** este tot `gfx906` (Vega 20, 16/32 GB HBM2): patch-ul si flagurile de build se aplica identic. Fara un GT 730, MI50 are nevoie de server headless sau de `HSA_OVERRIDE_GFX_VERSION=9.0.6` mentinut activ.
* Pe placi cu 32 GB HBM2 (MI50 32 GB) poti urca `--kv-resident` si `--max-context` peste 131K.
* **Atentie:** pe 2 × 16 GB, **se sacrifica contextul, nu expertii de limba** — fortarea la 256K scoate expertii packed din VRAM si calitatea textului se degradeaza vizibil (12/12 -> esecuri pe o sonda fixa de limba romana; hit rate pe cache-ul de experti 92,6% -> 84,6%). Detalii in README.

---

## 11. Stabilitatea sistemului: blocarea pachetelor critice (CachyOS / Arch)

Fiind o distributie rolling-release, un simplu `sudo pacman -Syu` poate urca kernelul, ROCm, LLVM sau microcodul GPU si poate strica build-urile custom (`v_dot4_i32_i8`), build-urile CMake `inkling2` sau stabilitatea P2P pe `gfx906`.

### 1. Ingheata kernelul, ROCm, LLVM, driverul video si microcodul

Linia `IgnorePkg` din `/etc/pacman.conf` blocheaza stack-ul AI fara sa incurce instalarea de utilitare de zi cu zi (pacman afiseaza doar `warning: ... ignoring package upgrade` pentru pachetele blocate):

```fish
# verifica intai sa nu existe deja, ca sa nu dublezi la rulare repetata:
grep linux-firmware /etc/pacman.conf

set EXTRA (pacman -Qq | grep -E '^(linux-firmware|amdsmi|comgr|miopen|rccl|roc[a-z]+)' | tr '\n' ' ' | string join ' ')
sudo sed -i "/^IgnorePkg/ s/ *$/ $EXTRA/" /etc/pacman.conf
grep "^IgnorePkg" /etc/pacman.conf | wc -w   # total pachete blocate
```

Acest bloc este **fish-only**: `set EXTRA (...)` substitutie de comanda si `string join` sunt sintaxa fish si pica in bash/zsh. Echivalent bash pentru linia `EXTRA`:

```bash
EXTRA=$(pacman -Qq | grep -E '^(linux-firmware|amdsmi|comgr|miopen|rccl|roc[a-z]+)' | tr '\n' ' ')
```

Atentie: `sed`-ul de mai sus **adauga la coada** liniei `IgnorePkg` existente. Varianta `s|^#IgnorePkg.*|...|` intalnita in ghiduri generate automat nu functioneaza aici, pentru ca linia este deja activa (nu commentata).

Pe statia testata (2× Radeon VII, ROCm 10.1) linia acopera **60 de pachete**: stack-ul ROCm/HIP/LLVM + `linux-cachyos*` + `nvidia-470xx*` + toate cele 14 module `linux-firmware*` (inclusiv `linux-firmware-amdgpu`, care aduce microcodul `vega20_*.bin`) + dependinte critice (`rccl`, `comgr`, `miopen-hip`, `rocfft`, `rocsparse`, `rocprim` etc.) + `lib32-llvm-libs` (simetrie cu `llvm-libs` blocate; utila mai ales daca rulezi Steam/Wine).

### 2. Reguli de intretinere

* **Nu goli agresiv cache-ul pacman:** pastreaza arhivele `.pkg.tar.zst` din `/var/cache/pacman/pkg/` pentru downgrade local instant (`sudo pacman -U <fisier>`). Evita `sudo pacman -Scc`; pentru spatiu foloseste `sudo paccache -k3`.
* **Fa backup la `/etc/pacman.conf`:** la o reinstalare, restaureaza copia **inainte** de primul `pacman -Syu` complet, altfel risti versiuni noi ROCm/LLVM incompatibile cu binarele din `~/Strata/build-906`. Pe aceasta statie backup-ul traieste in `~/backup/` impreuna cu lista versionata a pachetelor instalate (`pachete-AAAA-LL-ZZ.txt`).
* **Urmareste microcodul `vega20`:** chiar cu `linux-cachyos` blocat, un update `linux-firmware-amdgpu` poate schimba comportamentul lui `/lib/firmware/amdgpu/vega20_*.bin`. Daca alegi sa nu blochezi firmware-ul, verifica `dmesg | grep -i amdgpu` si P2P dupa fiecare update de sistem.
* **Verifica blocarea dupa orice interventie:** `checkupdates | grep -iE 'rocm|hip|llvm|rccl|linux-firmware'` trebuie sa nu returneze nimic (eventual doar `amdgpu_top`, un simplu monitor GPU care nu afecteaza stack-ul).

---

*Link-uri: [README (EN)](../README.md) [README (RO)](../README.ro.md) [v1 — ghid complet end-to-end (docs/03)](03-strata-maya-guide.md) [Version in engleza a acestui ghid](04-v2-rocm10-strata-0175.md) [patch aplicabil](patches/v2-gfx906-inkling2-cuda-gate.patch) [01 — build ROCm/Tensile](01-rocm-gfx906-build.md) [02 — tuning llama.cpp](02-llamacpp-tuning-guide.md)*
