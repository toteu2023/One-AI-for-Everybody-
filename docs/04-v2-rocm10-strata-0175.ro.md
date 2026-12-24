# v2 — Stack ROCm 10.1.0 + Strata Engine/Control 0.1.75.2 pe `gfx906` (decembrie 2026)

*Read this in other languages: [English](04-v2-rocm10-strata-0175.md)*

> **Placi acoperite:** AMD Radeon VII și AMD Instinct MI50 — ambele `gfx906` / Vega 20.
> Documentatia **v1** (ROCm 7.2+ / Strata 0.1.74) ramane intacta in `docs/01`–`docs/03` pentru compatibilitate; acest ghid e **adaugativ**.

---

## 1. Ce este v2 si ce ramane la fel

| Componenta | v1 | v2 |
|---|---|---|
| Distro / kernel | CachyOS `7.3.6-3-cachyos` | CachyOS `7.3.6-3-cachyos` (neschimbat) |
| ROCm | 7.2+ (custom, branch `rocm-7.2.0`) | **10.1.0** (`pacman`: `rocm-core 10.1.0`, `hipblas 10.1`, `rocblas 10.1`) |
| LLVM | ROCm-llvm din branch-ul `rocm-7.2.0` | **23.1.5** |
| Strata Engine + Control | 0.1.74 | **0.1.75.2** |
| `llama.cpp` (HIP) | commit din 2026-11 | commit `918fe468d` (2026-11-28) |
| Hardware | HP Z440, 2x Radeon VII 16 GB HBM2 | **neschimbat** |

Hardware-ul, setarile BIOS, patch-urile Tensile `v_dot4_i32_i8`, build-urile custom `rocBLAS 5.2` + `hipBLAS 3.2` (preload `LD_PRELOAD` la rulare), fixarea HBM2 la 1000 MHz si izolarea VRAM prin GT 730 raman **exact ca in v1** — vezi `docs/01-rocm-gfx906-build.md`.

---

## 2. PATCH OBLIGATORIU: CUDA gate pentru Strata 0.1.75.1+ pe `gfx906`

**Problema:** incepand cu Strata Engine **0.1.75.1**, subdirectorul `engine/src/inkling2/` contine plug-inuri CUDA care sunt conectate **automat** cand `STRATA_ENABLE_CUDA` este activat. In configuratiile HIP pure de pe `gfx906` (Radeon VII / Instinct MI50) acest lucru face ca CMake sa incerce compilearea tintelor CUDA/NVIDIA si **build-ul pica** inainte sa apuce HIP/ROCm.

**Remediul (obligatoriu):** in `engine/src/inkling2/CMakeLists.txt` se adauga `AND NOT STRATA_HIP_GFX906` la conditiile `STRATA_ENABLE_CUDA`, ca poarta de auto-activare CUDA sa fie dezactivata pentru tintele comunitare `gfx906`.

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

Sau manual, cu `sed` (identic ca efect, ambele locuri):

```fish
sed -i 's/^if(STRATA_ENABLE_CUDA)$/if(STRATA_ENABLE_CUDA AND NOT STRATA_HIP_GFX906)/' engine/src/inkling2/CMakeLists.txt
sed -i 's/AND STRATA_ENABLE_CUDA)$/AND STRATA_ENABLE_CUDA AND NOT STRATA_HIP_GFX906)/' engine/src/inkling2/CMakeLists.txt
```

> Nota: patch-ul e necesar **doar** la recompilare. Instantele `strata` 0.1.75.2 deja compilate functioneaza normal.

---

## 3. Build v2 (recompilare engine 0.1.75.2)

```fish
cd ~/Strata
# 1. aplica patch-ul de mai sus (obligatoriu la 0.1.75.1+)
# 2. opreste serviciul ca sa nu fie blocat executabilul
systemctl --user stop strata.service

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

# 3. repornire
systemctl --user start strata.service
```

Verificare: `~/Strata/build-906/strata --version` → `strata 0.1.75.2`.

---

## 4. Benchmark v2 masurat

* **Strata 0.1.75.2 (HIP, dual Radeon VII 32 GB HBM2):** `Qwen3.8-Flash-Next-UD-IQ4_XS` la context **131.072** tokeni, KV cache **`--kv k8v4`** cu `--kv-resident 20480`, `--layer-split 27`, MTP spec `4` → **~36 tok/s** (vs. ~34 tok/s @ 65K in v1 — engine nou + 2x context, KV `k8v4`, cu castig net de ~6%).

Configurare de rulare reala (din `~/strata-models/strata-qwen38-radeon7-128k.json`, calea de test):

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

Mediu rula (acestasi ca v1, mai putin un flag): `LD_PRELOAD` pe `libhipblas.so.3.2` + `librocblas.so.5.2` custom, `HSA_OVERRIDE_GFX_VERSION=9.0.6`, `HIP_VISIBLE_DEVICES=0,1`, `HSA_ENABLE_SDMA=0`.

**Nu adauga** `STRATA_HIP_PROMPT_F16=1` pe `gfx906`. Un raport al comunitatii (Niko1221/Strata issue 10697, 4x `gfx906`, ROCm 10.2, engine 0.1.92) arata ca strica sigur textul generat acolo (tururi haotice, bucle de repetitie, continut gol, toate dispar cand flag-ul e scos), iar banner-ul engine-ului avertizeaza ca flag-ul e calibrat doar pentru `gfx103x` si nu e identic bit cu bit cu default-ul. La noi a mers curat pe stack-ul exact (2x Radeon VII, ROCm 10.1, engine 0.1.75.2, liburile custom de mai sus), de aceea nu e un default sigur pentru alte configuratii. Un benchmark al comunității (Niko1221/Strata issue 4159) a măsurat ~27% prefill mai rapid cu flag-ul pe MI50 / ROCm 10.1, pe alt model și alt stack; noi n-am măsurat niciun beneficiu pe al nostru, iar upstream menține flag-ul opt-in pe gfx906 (pornit automat doar pe gfx103x și Radeon 780M) — pentru poziția de corectitudine recomandată aici, răspunsul e același: lasă-l oprit.

---

## 5. Portabilitate MI50 / Radeon VII

* **AMD Instinct MI50** este tot `gfx906` (Vega 20, 16/32 GB HBM2): patch-ul de mai sus si flagurile de build se aplica identic. Fara GT 730, MI50 are nevoie de un server headless sau de `HSA_OVERRIDE_GFX_VERSION=9.0.6` ramand activ.
* Pe placi cu 32 GB HBM2 (MI50 32 GB) se poate creste `--kv-resident` si `--max-context` peste 131K.

---

## 6. Stabilitatea sistemului: blocarea pachetelor critice (CachyOS / Arch)

Fiind distributie rolling-release, un simplu `sudo pacman -Syu` poate urca kernel-ul, ROCm, LLVM sau microcodul GPU si poate strica build-urile custom (`v_dot4_i32_i8`), construirile CMake `inkling2` sau stabilitatea P2P pe `gfx906`.

### 1. Ingheata kernelul, ROCm, LLVM, driverul video si microcodul

Linia `IgnorePkg` din `/etc/pacman.conf` blocheaza stack-ul AI fara sa impiedice instalarea de utilitoare zilnice (pacman afiseaza doar `warning: ... ignoring package upgrade` pentru pachetele blocate):

```fish
# verifica intai sa nu existe deja, ca sa nu dublezi la rulare repetata:
grep linux-firmware /etc/pacman.conf

set EXTRA (pacman -Qq | grep -E '^(linux-firmware|amdsmi|comgr|miopen|rccl|roc[a-z]+)' | tr '\n' ' ' | string join ' ')
sudo sed -i "/^IgnorePkg/ s/ *$/ $EXTRA/" /etc/pacman.conf
grep "^IgnorePkg" /etc/pacman.conf | wc -w   # total pachete blocate
```

Atentie: sed-ul de mai sus **adauga** la linia `IgnorePkg` existenta. Varianta `s|^#IgnorePkg.*|...|` din ghidurile generate automat nu functioneaza aici, pentru ca linia este deja activa (nu comentata).

Pe statia testata (2x Radeon VII, ROCm 10.1) linia acopera **60 de pachete**: stack-ul ROCm/HIP/LLVM + `linux-cachyos*` + `nvidia-470xx*` + toate cele 14 module `linux-firmware*` (inclusiv `linux-firmware-amdgpu`, care contine microcodul `vega20_*.bin`) + dependinte critice (`rccl`, `comgr`, `miopen-hip`, `rocfft`, `rocsparse`, `rocprim` etc.) + `lib32-llvm-libs` (simetrie cu `llvm-libs` blocat; util mai ales daca rulezi Steam/Wine).

### 2. Reguli de intretinere

* **Nu sterge agresiv cache-ul pacman:** pastreaza arhivele `.pkg.tar.zst` din `/var/cache/pacman/pkg/` pentru downgrade local instant (`sudo pacman -U <fisier>`). Evita `sudo pacman -Scc`; pentru spatiu foloseste `sudo paccache -k3`.
* **Fa backup la `/etc/pacman.conf`:** la o reinstalare, restaureaza copia **inainte** de primul `pacman -Syu` complet, altfel risti versiuni ROCm/LLVM noi, incompatibile cu binarele din `~/Strata/build-906`. Pe aceasta statia backup-ul traieste in `~/backup/` impreuna cu lista versionata a pachetelor instalate (`pachete-AAAA-LL-ZZ.txt`).
* **Atentie la microcodul `vega20`:** chiar cu `linux-cachyos` blocat, un update la `linux-firmware-amdgpu` poate schimba comportamentul lui `/lib/firmware/amdgpu/vega20_*.bin`. Daca alegi sa nu blochezi firmware-ul, verifica `dmesg | grep -i amdgpu` si P2P dupa fiecare update de sistem.
* **Verifica blocajul dupa orice interventie:** `checkupdates | grep -iE 'rocm|hip|llvm|rccl|linux-firmware'` trebuie sa nu returneze nimic (eventual doar `amdgpu_top`, un simplu monitor de GPU care nu afecteaza stack-ul).

---

*Legaturi: [README (EN)](../README.md) · [README (RO)](../README.ro.md) · [patch aplicabil](patches/v2-gfx906-inkling2-cuda-gate.patch) · ghiduri v1: [`01-rocm-gfx906-build.md`](01-rocm-gfx906-build.md), [`02-llamacpp-tuning-guide.md`](02-llamacpp-tuning-guide.md), [`03-strata-maya-guide.md`](03-strata-maya-guide.md)*
