#!/usr/bin/env bash
set -euo pipefail

# ==============================================================================
# GEMMA 4 DUO - Dual AMD Radeon VII Speculative Tandem Boot Script (v1.5-P2P)
# Profile: Gemma 4 31B Q4_0 (Target) + Gemma 4 E2B Q4_K_M (Draft) + BF16 Vision
# Hardware: 2 x AMD Radeon VII 16GB HBM2 (gfx906) + 1 x NVIDIA GT 730 (Display)
#
# NOTE: Update /home/dan/... and /mnt/Stocare/... paths to match your system!
# ==============================================================================

echo "Cleaning up stale llama-server instances..."
killall -9 llama-server 2>/dev/null || true
sleep 1

cd /home/dan/llama.cpp || exit 1
mkdir -p logs

EXPORT_ROCM_LIB="/mnt/Stocare/rocm/lib"

# --- 1. HBM2 MEMORY CONTROLLER LOCK (1000 MHz STABILITY FIX) ---
echo "HBM2: Applying stability fix for Hynix VRAM (Locking at 1000 MHz)..."
for GPU in /sys/class/drm/card*/device; do
    if [ -e "$GPU/power_dpm_force_performance_level" ]; then
        echo "manual" | sudo tee "$GPU/power_dpm_force_performance_level" >/dev/null 2>&1 || true
    fi
    if [ -e "$GPU/hbm2_clock_table" ]; then
        echo "1000" | sudo tee "$GPU/hbm2_clock_table" >/dev/null 2>&1 || true
    fi
    if [ -e "$GPU/pp_od_clk_voltage" ]; then
        echo "1" | sudo tee "$GPU/pp_od_clk_voltage" >/dev/null 2>&1 || true
    fi
done

# --- 2. LINUX KERNEL & VIRTUAL MEMORY TUNING ---
sudo sysctl -w vm.swappiness=10 >/dev/null
sudo sysctl -w vm.max_map_count=262144 >/dev/null
sync && echo 3 | sudo tee /proc/sys/vm/drop_caches >/dev/null

# --- 3. ROCm / HIP RUNTIME ENVIRONMENT VARIABLES (P2P & SDMA ON) ---
export LD_LIBRARY_PATH="$EXPORT_ROCM_LIB:${LD_LIBRARY_PATH:-}"
export HSA_OVERRIDE_GFX_VERSION=9.0.6
export HIP_VISIBLE_DEVICES=0,1

unset AMD_SERIAL_CONCURRENT

export GGML_REALLOC=1
export HIP_ALLOCATION_CACHE=1

# Direct inter-GPU P2P & SDMA enabled for external draft model tandem
export GGML_HIP_P2P=1
export HSA_ENABLE_SDMA=1

export HSA_FORCE_FINE_GRAIN_PCIE=1
export HSA_ENABLE_INTERRUPT=0
export HSA_XNACK=0

# --- 4. MATHEMATICAL ENGINES & EXPLICIT TENSILE PATH ---
export LLAMA_ENABLE_MTP_OPT=0
export GGML_HIP_FORCE_BLAS=1
export ROCBLAS_USE_HIPBLASLT=1
export ROCBLAS_TENSILE_LIBPATH="/mnt/Stocare/rocm/lib/rocblas/library"
export ROCBLAS_JIT_CACHE_DISABLE=0
export DRI_PRIME=0

# --- 5. MODEL PATH ASSIGNMENTS ---
MODEL_BIG="/mnt/Stocare/llm rezerva/lmstudio-community/gemma-4-31B-it-QAT-GGUF/gemma-4-31B-it-QAT-Q4_0.gguf"
MODEL_DRAFT="/mnt/Stocare/llm rezerva/lmstudio-community/gemma-4-E2B-it-GGUF/gemma-4-E2B-it-Q4_K_M.gguf"
MMPROJ="/mnt/Stocare/llm rezerva/lmstudio-community/gemma-4-31B-it-QAT-GGUF/mmproj-gemma-4-31B-it-QAT-BF16.gguf"
LOG_FILE="/home/dan/llama.cpp/logs/server-gemma4-duo.log"

if [ ! -f "$MODEL_BIG" ] || [ ! -f "$MODEL_DRAFT" ]; then
    echo "Error: One or more GGUF model files are missing!"
    exit 1
fi

echo "=========================================================================="
echo "RUNNING IN OPTIMIZED TANDEM (P2P & SDMA ON): Gemma 4 31B + Gemma 4 E2B"
echo "Dedicated Port: 9932 | Engine: draft-simple | Context: 32768"
echo "=========================================================================="

./build/bin/llama-server \
  -m "$MODEL_BIG" \
  -md "$MODEL_DRAFT" \
  ${MMPROJ:+"--mmproj" "$MMPROJ"} \
  --n-gpu-layers 99 \
  --gpu-layers-draft 99 \
  -fa on \
  -sm layer \
  --load-mode mmap \
  -b 512 \
  -ub 256 \
  -c 32768 \
  -n -1 \
  --cache-type-k q8_0 \
  --cache-type-v q8_0 \
  --parallel 1 \
  --threads 4 \
  --threads-batch 4 \
  --cont-batching \
  --cors-origins localhost \
  -lm none \
  --spec-type draft-simple \
  --spec-draft-n-max 3 \
  --log-file "$LOG_FILE" \
  --host 127.0.0.1 \
  --port 9932
