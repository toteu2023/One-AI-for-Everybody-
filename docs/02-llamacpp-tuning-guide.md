# 02 — Building & Tuning `llama.cpp` for Dual AMD Radeon VII (`gfx906`)

This guide covers compiling `llama.cpp` with the HIP backend for `gfx906` and outlines the empirical A/B findings between **Qwen3.6 / Qwen3.8 MTP** models and **Gemma 4 Speculative Tandem (31B + E2B + Vision)**.

---

## 1. Building `llama.cpp` for `gfx906`

```bash
git clone https://github.com
cd llama.cpp && mkdir build && cd build

cmake .. \
  -DGGML_HIP=ON \
  -DAMDGPU_TARGETS=gfx906 \
  -DCMAKE_BUILD_TYPE=Release

cmake --build . --config Release --target llama-server -j 14
```

---

## 2. Empirical A/B Findings: Qwen MTP vs. Gemma 4 Tandem

Controlled A/B testing on dual Radeon VII cards (32 GB total HBM2 across two independent GPUs) revealed that optimal HIP/ROCm runtime flags differ significantly depending on the model's speculative decoding mechanism:

| Setting / Variable | Qwen3.6 / Qwen3.8 (`draft-mtp`) | Gemma 4 Duo (`31B + E2B + Vision`) | Technical Reason |
| :--- | :--- | :--- | :--- |
| `GGML_HIP_P2P` | **`0`** (Disabled) | **`1`** (Enabled) | Native MTP parallel head sampling suffers micro-second synchronization desyncs over PCIe 3.0 if P2P is active; external draft models (`Gemma 31B + E2B`) gain ~3 tok/s from direct inter-GPU transfers. |
| `HSA_ENABLE_SDMA` | **`0`** (Disabled) | **`1`** (Enabled) | Prevents PCIe buffer saturation during dense native MTP sampling, while accelerating external draft model transfers. |
| `ROCBLAS_TENSILE_LIBPATH` | **`""`** (Empty) | **`/path/to/rocblas/library`** | Empty string bypasses JIT `Illegal Seek` crashes on Qwen MTP; explicit library path avoids `TensileLibrary.dat` read errors on Gemma 4. |
| `LLAMA_ENABLE_MTP_OPT` | **`1`** | **`0`** | Enabled only for models with built-in Multi-Token Prediction heads (`Qwen3.6-27B-MTP` / `Qwen3.8-27B`). |
| `ROCBLAS_USE_HIPBLASLT` | **`1`** | **`1`** | Selects hipBLASLt GEMM kernels with Tensile fallback; disabling causes a major throughput drop on `gfx906`. |
| `ROCBLAS_JIT_CACHE_DISABLE` | **`0`** | **`0`** | Keeps compiled kernel cache active across restarts for higher sustained speed. |

---

## 3. Long-Run Sustained Stability Benchmarks (`Qwen3.8-27B-UD-Q6_K`)

Measured using the final `eval time` metric from `llama-server` (`45,056` context, `Q8_0` KV cache, `-fa on`, `--spec-type draft-mtp --spec-draft-n-max 2`):

| Run Type | Total Generated Tokens | Sustained Throughput | Draft Acceptance / Mean Len |
| :--- | :---: | :---: | :---: |
| **Medium Run** | 17,232 tokens | **29.16 tok/s** | ~85% / ~2.7 tokens |
| **Long Run** | 20,261 tokens | **28.72 tok/s** | ~85% / ~2.7 tokens |
| **Very Long Run** | 25,769 tokens | **28.21 tok/s** | ~85% / ~2.7 tokens |
| **Core-Pinned Bootloader (`Qwen3.6-27B-MTP`)** | 11,200+ tokens | **30.22 tok/s** (`164.97 tok/s` pre-fill) | 80.8% / 2.62 tokens |

### Gemma 4 Duo (`31B Q4_0` + `E2B Q4_K_M` + `BF16 Vision`) Benchmarks (`32K` Context)
* **Standard Long-Text Tasks:** **17.03 tok/s** sustained (`49.5%` draft acceptance)
* **Structured Romanian / Translation Tasks:** **19.17 tok/s** sustained
* **Peak Translation Bursts:** **24.15 tok/s** (`66.4%` draft acceptance, `2.99` mean accepted length)

---

## 4. Thermal & Memory Stability Best Practices

* **Cooling (`LACT`):** Always run **LACT** with an aggressive fan profile and monitor **Junction temperature** continuously. HBM2 memory on Vega 20 throttles or crashes if Junction temperatures spike during long 45K context runs.
* **Static HBM2 Clock (`1000 MHz`):** Locking `power_dpm_force_performance_level` to `manual` and `hbm2_clock_table` to `1000` prevents dynamic memory voltage drops on Hynix HBM2 modules.
* **Display Isolation:** Use a dedicated low-end GPU (e.g., NVIDIA GT 730) for the Linux desktop environment so all 32 GB of HBM2 remains isolated for compute.
