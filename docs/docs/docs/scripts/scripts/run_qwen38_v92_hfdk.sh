#!/usr/bin/env bash
set -euo pipefail

# ==============================================================================
# Qwen3.8-27B - v9.2-HFDK-OPT (45K Context | HBM2 1000 MHz Stability Lock)
# Validated on: HP Z440 / Dell Precision 5820 | 2 x AMD Radeon VII 16GB (gfx906)
# Target OS: CachyOS / Arch Linux + Custom ROCm 7.2+ Build
#
# NOTE: Update /home/dan/... and /mnt/Stocare/... paths to match your system!
# ==============================================================================

# 1) Stop stale llama-server instances
killall -9 llama-server 2>/dev/null || true
sleep 1

# 2) Working directory
cd /home/dan/llama.cpp || exit 1
mkdir -p logs

# 3) ROCm custom path
export LD_LIBRARY_PATH="/mnt/Stocare/rocm/lib:${LD_LIBRARY_PATH:-}"

# 4) Radeon VII / gfx906 selection
export HSA_OVERRIDE_GFX_VERSION=9.0.6
export HIP_VISIBLE_DEVICES=0,1

# 5) GGML / HIP optimizations
export GGML_REALLOC=1
export HIP_ALLOCATION_CACHE=1
export GGML_HIP_P2P=0

# 6) Variables that reduce throughput (disabled)
unset AMD_SERIAL_CONCURRENT

# 7) HSA / ROCm runtime tuning
export HSA_FORCE_FINE_GRAIN_PCIE=1
export HSA_ENABLE_SDMA=0
export HSA_XNACK=0

# 8) BLAS / MTP / rocBLAS tuning
export LLAMA_ENABLE_MTP_OPT=1
export GGML_HIP_FORCE_BLAS=1
export ROCBLAS_USE_HIPBLASLT=1
export ROCBLAS_TENSILE_LIBPATH=""
export ROCBLAS_JIT_CACHE_DISABLE=0

# 9) Mesa GPU selection
export DRI_PRIME=0

# 9.1) HBM2 Stability Fix – Radeon VII (Hynix 1000 MHz lock)
for GPU in /sys/class/drm/card*/device; do
    echo "manual" | sudo tee "$GPU/power_dpm_force_performance_level" >/dev/null 2>&1 || true
    if [ -e "$GPU/hbm2_clock_table" ]; then
        echo "1000" | sudo tee "$GPU/hbm2_clock_table" >/dev/null 2>&1 || true
    fi
    echo "1" | sudo tee "$GPU/pp_od_clk_voltage" >/dev/null 2>&1 || true
done

# 10) System memory tuning
sudo sysctl -w vm.swappiness=10 >/dev/null
sudo sysctl -w vm.max_map_count=262144 >/dev/null
sync && echo 3 | sudo tee /proc/sys/vm/drop_caches >/dev/null

MODEL="/mnt/Stocare/llm rezerva/Qwen3.8-27B-UD-Q6_K.gguf"
LOG="/home/dan/llama.cpp/logs/server-v9.2-HFDK-OPT.log"

if [ ! -f "$MODEL" ]; then
    echo "Error: Model missing at $MODEL"
    exit 1
fi

echo "=========================================================================="
echo "Starting Qwen3.8-27B v9.2-HFDK-OPT"
echo "Endpoint : http://127.0.0.1:9931 | Context: 45056 | KV: Q8_0 | MTP: ON"
echo "=========================================================================="

./build/bin/llama-server \
  -m "$MODEL" \
  --n-gpu-layers 99 \
  -fa on \
  -sm layer \
  --load-mode mmap \
  -b 2048 \
  -ub 512 \
  -c 45056 \
  -n -1 \
  --cache-type-k q8_0 \
  --cache-type-v q8_0 \
  --parallel 1 \
  --threads 4 \
  --threads-batch 4 \
  --cont-batching \
  --cors-origins localhost \
  --no-reasoning-preserve \
  -lm none \
  --spec-type draft-mtp \
  --spec-draft-n-max 2 \
  --log-file "$LOG" \
  --host 127.0.0.1 \
  --port 9931
