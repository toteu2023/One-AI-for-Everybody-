# Stație AI locală cu două AMD Radeon VII (`gfx906`) — ghid ROCm 7.2/10.1, `llama.cpp` și Strata

![Platform](https://img.shields.io/badge/platform-CachyOS%20%2F%20Arch-blue)
![ROCm](https://img.shields.io/badge/ROCm-7.2%2B%20%2F%2010.1.0%20(gfx906)-green)
![Kernel](https://img.shields.io/badge/kernel-7.3.6--3--cachyos-orange)
![Licență](https://img.shields.io/badge/license-MIT-lightgrey)
![v2](https://img.shields.io/badge/v2-ROCm%2010.1.0%20%C2%B7%20Strata%200.1.75.2-brightgreen)

*Citește această pagină în altă limbă: [🇬🇧 English](README.md)*

> 🆕 **Actualizare v2 (decembrie 2026):** noul stack testat — **CachyOS `7.3.6-3` + ROCm 10.1.0 + LLVM 23.1.5 + Strata Engine & Control 0.1.75.2** → **~36 tok/s** pe `Qwen3.8-Flash-Next-UD-IQ4_XS` la context de **131.072 tokeni** (KV cache `--kv k8v4`, 20.480 tokeni rezidenți). **Patch-ul CMake este obligatoriu** pentru Strata 0.1.75.1+ pe `gfx906` (Radeon VII / AMD Instinct MI50) — vezi **[ghidul v2](docs/04-v2-rocm10-strata-0175.ro.md)**. Stack-ul v1 (ROCm 7.2+ / Strata 0.1.74) rămâne documentat complet, end-to-end, in **[ghidul v1](docs/03-strata-maya-guide.md)**.

> **Notă de compatibilitate:** Acest ghid vizează întreaga familie **`gfx906`** — **AMD Radeon VII**, **AMD Instinct MI50** (16 GB sau 32 GB HBM2) și **Radeon Pro Vega II** (16 GB sau 32 GB HBM2). Patch-urile Tensile / LLVM `v_dot4_i32_i8`, patch-ul CMake „CUDA gate" pentru Strata 0.1.75.1+ și blocarea HBM2 la 1000 MHz se aplică identic pe toate aceste plăci. Utilizatorii de MI50 și Vega II pot fi nevoiți să ajusteze `HIP_VISIBLE_DEVICES`, limitele de putere și profilele de răcire — vezi `docs/01-rocm-gfx906-build.md` și `docs/02-llamacpp-tuning-guide.md`.

## 📂 Structura Repository-ului & Scripturi

* 🆕 [`docs/04-v2-rocm10-strata-0175.ro.md`](docs/04-v2-rocm10-strata-0175.ro.md) ([English](docs/04-v2-rocm10-strata-0175.md)) — **ghid v2 complet (standalone, end-to-end):** OS gol -> ROCm 10.1.0 -> `rocBLAS 5.2`/`hipBLAS 3.2` custom -> Strata 0.1.75.2 cu patch-ul obligatoriu „CUDA gate" pentru `gfx906` -> model packed -> serviciu `systemd`; benchmark ~36 tok/s @ 131K.
* [`docs/01-rocm-gfx906-build.md`](docs/01-rocm-gfx906-build.md) — Ghid pentru patch-uri Tensile, compilare custom și `gfx906`.
* [`docs/02-llamacpp-tuning-guide.md`](docs/02-llamacpp-tuning-guide.md) — Optimizări A/B pentru `llama.cpp` și P2P.
* [`docs/03-strata-maya-guide.md`](docs/03-strata-maya-guide.md) — **ghid v1 complet (end-to-end):** OS gol -> ROCm 7.2+ -> `rocBLAS 5.2`/`hipBLAS 3.2` custom -> build Strata -> pack GGUF -> config de lansare -> serviciu `systemd` cu interfata web + API compatibil OpenAI pe portul 8080. Reteta fixata a comunitatii.
* [`scripts/`](scripts/) — Scripturi shell pentru Qwen și Gemma pe Dual Radeon VII.
* [`docs/patches/v2-gfx906-inkling2-cuda-gate.patch`](docs/patches/v2-gfx906-inkling2-cuda-gate.patch) — patch CMake gata făcut, obligatoriu pentru Strata 0.1.75.1+ pe `gfx906`.

> **O poveste despre cum două plăci Radeon VII (arhitectură `gfx906` / Vega 20, lansate în 2019 cu 16 GB HBM2 și ~1 TB/s lățime de bandă) au fost readuse la viață pentru a rula modele AI locale de până la 98 GB la ~36 tok/s pe o stație HP Z440 cu CachyOS.**

---

## 📖 Începutul poveștii și rezumatul configurației

Deși suportul oficial ROCm pentru FP16/BF16 pe `gfx906` a fost oprit, un efort susținut de o lună — incluzând patch-uri în codul Tensile (`v_dot4_i32_i8`), build-uri custom de `rocBLAS 5.2` și `hipBLAS 3.2`, precum și ajustări de BIOS (`Above 4G Decoding`) — a permis obținerea unor performanțe validate în producție:

* **Hardware stație:** HP Z440 Workstation (BIOS `M60 v02.54`, 06/12/2020 — blocat, **nu actualiza**, vezi notele de mai jos), procesor Intel Xeon E5-2690 v4 (14C/28T @ 2.60 GHz, 135W TDP), 128 GB RAM DDR4-2400 ECC, sursă 1000W ATX Full-Bridge.
* **Configurație GPU:** 2× AMD Radeon VII 16 GB HBM2 (`gfx906`, `HIP_VISIBLE_DEVICES=0,1`) + 1× NVIDIA GeForce GT 730 dedicată exclusiv pentru interfața grafică XFCE4/X11 (eliberând 100% din VRAM-ul HBM2).
* **Stocare și OS:** CachyOS (kernel `7.3.6-3-cachyos`, shell `fish`) cu sistemul pe SSD SATA (`btrfs`) și greutăți MoE pe NVMe PCIe 3.0 x4 (`/mnt/modele`, `ext4`), plus swap în RAM comprimat `zram0` de 125,7 GiB (implicit CachyOS) și ceasuri HBM2 fixate la `1000 MHz` prin LACT.

### 📊 Benchmark-uri reale

* 🆕 **v2 — Strata 0.1.75.2:** `Qwen3.8-Flash-Next-UD-IQ4_XS` la context **131.072** tokeni, KV cache `--kv k8v4` → **~36 tok/s** (`--layer-split 27`, MTP spec `4`).
* **Strata (`flash_next`):** `Qwen3.8-Flash-Next` (`UD-IQ4_XS`) la context 65K → **~34.0 tok/s** (`--layer-split 27`).
* **llama.cpp (HIP):** `Qwen3.6-27B-MTP` (`Q6_K`) la context 45K → **30.22 tok/s** (prefill `164.97 tok/s`, `P2P=0`, `SDMA=0`).
* **llama.cpp (HIP):** `Qwen3.8-27B-UD` (`Q6_K`) la context 45K → **28.21 – 29.16 tok/s** (`-fa on`, KV cache `Q8_0`).
* **llama.cpp (HIP):** `Gemma 4 31B` (`Q4_0`) + draft `E2B` + Vision la context 32K → **17.03 – 24.15 tok/s** (`P2P=1`, `SDMA=1`).

---

## ⚡ Pornire rapidă & rețeta de compilare Strata (`gfx906`)

> **Rețetele complete end-to-end** (OS gol -> serviciu functionel, copy-paste) sunt [**ghidul v1**](docs/03-strata-maya-guide.md) și [**ghidul v2**](docs/04-v2-rocm10-strata-0175.ro.md); snippet-ul de mai jos e doar scurtura.

1. **Instalare pachete de bază (CachyOS / Arch):**
   ```bash
   sudo pacman -S rocm-hip-sdk rocm-llvm hipblas rocblas cmake ninja git msgpack-cxx lact python
   sudo usermod -a -G render,video "$USER"
   ```

2. **Compilare Strata cu suport nativ `gfx906`:**
   ```bash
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

> ⚠️ **Notă privind serviciul:** înainte de a recompila (`ninja -C build-906 strata`), oprește serviciul cu `systemctl --user stop strata.service` ca să nu fie blocat executabilul, apoi repornește-l cu `systemctl --user start strata.service`.

---

## 🆕 v2 — ROCm 10.1.0 + Strata Engine/Control 0.1.75.2 (decembrie 2026)

| Componentă | v1 | v2 |
|---|---|---|
| ROCm | 7.2+ (branch custom `rocm-7.2.0`) | **10.1.0** (`pacman`) |
| LLVM | branch `rocm-7.2.0` | **23.1.5** |
| Strata Engine + Control | 0.1.74 | **0.1.75.2** |
| `Qwen3.8-Flash-Next-UD-IQ4_XS` | ~34 tok/s @ 65K ctx | **~36 tok/s @ 131K ctx**, KV `--kv k8v4` (rezident 20.480) |

**Patch obligatoriu — Strata 0.1.75.1+ pe `gfx906` (Radeon VII / AMD Instinct MI50):** începând cu engine 0.1.75.1, `engine/src/inkling2/CMakeLists.txt` conectează automat plug-inurile CUDA ori de câte ori `STRATA_ENABLE_CUDA` este activ, ceea ce face ca CMake să țintească componente NVIDIA și **să blocheze compilarea HIP** pe `gfx906`. Poarta ambele condiții `STRATA_ENABLE_CUDA` (liniile ~195 și ~239) cu `AND NOT STRATA_HIP_GFX906`:

```diff
-if(STRATA_ENABLE_CUDA)
+if(STRATA_ENABLE_CUDA AND NOT STRATA_HIP_GFX906)
...
-if(EXISTS "${CMAKE_CURRENT_SOURCE_DIR}/cuda/CMakeLists.txt" AND STRATA_ENABLE_CUDA)
+if(EXISTS "${CMAKE_CURRENT_SOURCE_DIR}/cuda/CMakeLists.txt" AND STRATA_ENABLE_CUDA AND NOT STRATA_HIP_GFX906)
```

Aplică patch-ul gata făcut din [`docs/patches/v2-gfx906-inkling2-cuda-gate.patch`](docs/patches/v2-gfx906-inkling2-cuda-gate.patch), apoi recompilează cu rețeta v1 neschimbată (aceleași flaguri `-DGPU_TARGETS="gfx906;gfx906" -DSTRATA_HIP_GFX906=ON`) — patch-urile Tensile, preload-ul custom `rocBLAS 5.2`/`hipBLAS 3.2` și blocarea HBM2 la 1000 MHz rămân la fel ca în v1. Upstream a preluat aceeași poartă din Strata v0.2.39 (engine 0.1.91, commit `5dae1c838`), deci rețetele pentru engine 0.1.91+ sar patch-ul. Detalii complete: **[ghidul v2](docs/04-v2-rocm10-strata-0175.ro.md)**.

**Update 24 dec 2026 — `STRATA_HIP_PROMPT_F16=1` scos din toate mediile de rulare documentate:** un raport al comunității (comentariu de follow-up din 23 dec 2026 pe [Niko1221/Strata#10697](https://github.com/Niko1221/Strata/issues/10697#issuecomment-8008493658) — issue-ul cu acest număr urmărește de fapt un alt defect `gfx906`) arată că flag-ul strică sigur textul generat pe alte configurări `gfx906` cu ROCm 10.2 / engine 0.1.92. La noi a mers curat cu liburile custom, dar fără un beneficiu măsurat vreodată, deci a fost scos din blocurile de config din [`docs/03`](docs/03-strata-maya-guide.md) și [ghidul v2](docs/04-v2-rocm10-strata-0175.ro.md) (EN + RO). O configurare nouă nu trebuie să-l adauge; o stație care deja rulează curat cu el (ca stația originală de test, unde rămâne activ) nu are motiv să atingă un motor funcțional — vezi nota din ghidul v2.

> **Update 25 dec 2026 — cititorul de imagini (vision) pentru Qwen:** din Strata v0.2.37, cititorul de imagini al rutei principale pornește implicit pe **CPU (0 VRAM) pe plăcile sub 23 GB** — inclusiv Radeon VII și MI50 — deci nu ai nimic de schimbat prin mediu; dacă vrei oricum pe GPU, forțează cu `--vision gpu`. Iar un benchmark al comunității promite ~27% prompt processing mai rapid pe MI50 ([Niko1221/Strata#4159](https://github.com/Niko1221/Strata/issues/4159)): cifrele sunt măsurate pe alt stack — upstream menține `STRATA_HIP_PROMPT_F16` opt-in pe `gfx906` exact din motivul de corectitudine de mai sus, deci și acest ghid lasă flag-ul oprit.

### 🌐 Endpointuri, interfață de browser & workflow agentic (Hermes Agent / OpenClaw)

Deoarece build-ul custom `gfx906` rulează `strata` ca serviciu `systemd` headless (`strata.service`) și nu ca pachetul desktop standard, accesul este separat pe endpointuri locale:

* **Interfață de browser (`http://localhost:8080`):** deschide interfața web Strata și tab-ul **Monitor** (telemetrie live: load GPU, KV cache, tok/s) pentru chat direct, fără sandbox-uri desktop.
* **API compatibil OpenAI (`http://localhost:8080/v1`):** expune un endpoint API local standard pentru clienți externi — fără wrapere Docker.
* **Tool-calling agentic prin Hermes Agent / OpenClaw:** conectarea directă a **Hermes Agent** și **OpenClaw** la `http://localhost:8080/v1` oferă execuție nativă de shell, gestionare de fișiere și diagnostice de sistem pe fereastra completă de context de **131K**.
* **Integrare cu aplicația desktop Strata (`Models -> Connect an API Model`):** poți păstra aplicația desktop oficială fără să-i lași motorul sub gestiunea ei — o indrești spre serviciul care rulează, introducând `http://127.0.0.1:8080/v1` la **Models -> Connect an API Model**, iar interfața desktop conversează prin build-ul tău custom `gfx906` (fără descărcare de motor, fără update care să-ți suprascrie binarul). Descoperit pe teren de David de la **Country Boy Computers** pe un rig 2 × MI50 + VII (decembrie 2026). La versiunea 0.2.28 a aplicației, conexiunile API routează chatul (inclusiv instrucțiunile de skill active); tunarea motorului local și execuția locală de tool-uri rămân separate.
* **Notă de buget VRAM (32 GB vs. MTP):** pe plăcile 2 × 16 GB (32 GB VRAM), prioritizarea unui **context de 131.072 de tokeni** (`--kv k8v4`, `--kv-resident 20480`) nu lasă VRAM rezidual pentru un model draft MTP de ~5,2 GB; configurațiile de 64 GB+ (de ex. 2 × MI50 32 GB) pot ține simultan atât MTP-ul cât și experții packed, pe VRAM.
* **MoE cu VRAM strâmt: se sacrifică contextul, nu experții de limbă (măsurat, decembrie 2026):** `Qwen3.8-Flash-Next` e antrenat nativ pe 262.144 de tokeni (HF `max_position_embeddings=262144`; YaRN doar peste acest prag), dar forțarea unei ferestre mai mari pe 2 × 16 GB scoate experții MoE packed din VRAM — și calitatea textului plătește. O sondă fixă de limbă română din 12 probe (acordul adjectivului la feminin plural, ortografia cuvintelor reale, zero litere căzute) trece **12/12 la context 131K cu experții rezidenți in VRAM, chiar și cu ~101K tokeni efectiv in KV**, dar se degradează vizibil la 256K: adjective nevariabile, cuvinte inventate, litere omise. Telemetria cache-ului de experți arată presiunea: **rată de hit 92,6% la o conversație scurtă, coborând la 84,6% la 101K** — marjă sănătoasă la 131K — iar miss-urile reziduale (0,1–0,2% din experții rutați) par să se recarce peste PCIe. De ce anume cedează gramatica fix la 256K e explicat doar parțial (interacțiunea KV–experți e principalul suspect; mecanismul fizic exact nu l-am prins), dar regula practică pe 32 GB e simplă: **reduce contextul inainte de a reduce rezidența experților.**

---

## 🛠️ Sinteza lecțiilor de depanare

Principalele probleme întâmpinate și remediile validate sunt:
* **Limitare de putere & revizie placă de bază (Dell 5820 → HP Z440):** reviziile mai vechi ale plăcii de bază Dell Precision 5820 au un plafon de 120W TDP (nu pornesc cu Xeon W-2235 sau procesoare mai mari). Migrarea pe **HP Z440** (Xeon E5-2690 v4 @ 135W TDP, 128 GB ECC, sursă 1000W) a eliminat complet această limitare.
* **Versiune strictă de BIOS și mapare BAR/MMIO:** pe Dell 5820 a funcționat doar **BIOS 2.41.0** (upgrade-ul la **2.50.2** a blocat boot-ul cu 3 GPU din cauza setărilor ascunse de MMIO / Above 4G Decoding), iar pe HP Z440 trebuie păstrat strict **BIOS M60 v02.54 (06/12/2020)** cu *Above 4G Decoding* activ.
* **Erori de assembler LLVM (`v_dot4_i32_i8`):** aplicare de patch-uri `sed` pe scripturile `Tensile/Components/MAC_I8X4.py` și `Tensile/Code.py` (din `--branch rocm-7.2.0`) înainte de build.
* **Librării lipsă (`libhipblas.so.3` după `sudo`):** înregistrarea căilor custom în `/etc/ld.so.conf.d/rocm-community.conf` și rulat `sudo ldconfig`.
* **Stabilitate HBM2:** fixarea manuală a frecvențelor HBM2 la `1000 MHz` în LACT și profil agresiv de ventilatoare pentru a preveni căderile de tensiune.
* **Sincronizare multi-GPU pe PCIe 3.0:** `P2P=0, SDMA=0` pentru Qwen MTP nativ vs. `P2P=1, SDMA=1` pentru tandemul Gemma 4 31B + E2B.
* **Placă de afișaj dedicată (`GT 730 2GB` vs. `Radeon Pro WX 2100`):** folosirea unei a treia plăci AMD (`Radeon Pro WX 2100`) alături de cele două Radeon VII blochează pornirea sistemului (conflict Option ROM / driver `amdgpu`). Soluția stabilă este **NVIDIA GT 730 2GB (GK208B)** cu driverul `nvidia-470xx-dkms` în sesiune **X11**. Pe acest rig, POST-ul fiabil a cerut și tastatură **PS/2** plus monitor **HD mic** (experiență măsurată pe această configurație, nu cerință universală).

> 💡 *Pentru ghidurile detaliate pas cu pas și scripturile de lansare, consultați directoarele [`docs/`](docs/) ([`01-rocm-gfx906-build.md`](docs/01-rocm-gfx906-build.md), [`02-llamacpp-tuning-guide.md`](docs/02-llamacpp-tuning-guide.md), [`03-strata-maya-guide.md`](docs/03-strata-maya-guide.md)) și [`scripts/`](scripts/).*

---

## ⚠️ Note importante de hardware & portabilitate

1. **Setări BIOS obligatorii (3 GPU / 32 GB VRAM):** folosește strict BIOS `M60 v02.54` (06/12/2020) — versiunile mai noi au cauzat probleme de boot cu 3 GPU-uri. Activează **Above 4G Decoding**, setează sloturile pe **PCIe Gen 3 (x16 + x16)** și dezactivează ASPM.
2. **ROCm standard vs. `rocBLAS` custom:**
   * **Doar `llama.cpp`:** poate rula direct cu pachetele standard `rocm-hip-sdk`, `hipblas` și `rocblas` din `pacman` (`-DGGML_HIP=ON -DAMDGPU_TARGETS=gfx906`).
   * **Strata (`flash_next`) & viteză maximă la prefill:** necesită build-ul custom `rocBLAS 5.2` + `hipBLAS 3.2` din branch-ul `rocm-7.2.0` cu patch-ul `v_dot4_i32_i8`.
3. **Căi locale:** scripturile și ghidurile folosesc căile de test (`/home/dan/rocblas-custom/lib` pentru Strata, `/mnt/Stocare/rocm/lib` pentru `llama.cpp` și `/mnt/modele` pentru greutățile de pe NVMe). Adaptează aceste căi la sistemul tău înainte de rulare.

---

## 🙏 Mulțumiri & recunoștință

* **[Country Boy Computers](https://countryboycomputersbg.com)** — provocarea [„Budget AI-Build Challenge"](https://countryboycomputersbg.com/budget-ai-build-challenge/) și [inspirația stației HP Z440](https://www.youtube.com/@CountryBoyComputers).
* **[Digital Spaceport](https://www.youtube.com/@DigitalSpaceport)** — teste și benchmark-uri cu [`Strata` și `Qwen 3.8 Flash Next`](https://www.youtube.com/@DigitalSpaceport).
* **David ([Country Boy Computers](https://www.youtube.com/@CountryBoyComputers))** — showcase din comunitate: acest ghid testat pe **2 × AMD Instinct MI50 + 1 × Radeon VII** (80 GB VRAM total): [Unsupported Mi50 + Radeon VII run Strata: Qwen-Flash-Next](https://www.youtube.com/watch?v=VMdOqIZJRok). Mulțumiri și pentru raportul riguros de repro `STRATA_HIP_PROMPT_F16` ([Niko1221/Strata#10697](https://github.com/Niko1221/Strata/issues/10697#issuecomment-8008493658)), care a dus la scoaterea flag-ului din acest ghid.
* **[Niko1221/Strata](https://github.com/Niko1221/Strata)** & **[ggml-org/llama.cpp](https://github.com/ggml-org/llama.cpp)** — motoarele de inferență open-source. Mulțumiri echipei Strata pentru că a preluat poarta CMake `gfx906` a acestui ghid in v0.2.39 ([#10697](https://github.com/Niko1221/Strata/issues/10697)).
* **Comunitatea ROCm / `gfx906`** — patch-urile Tensile `v_dot4_i32_i8` și optimizările pentru Vega 20.
