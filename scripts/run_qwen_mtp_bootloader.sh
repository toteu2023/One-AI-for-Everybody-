#!/usr/bin/env bash
set -euo pipefail

# ==============================================================================
# Qwen3.6-27B-MTP Production Bootloader Script (6-Stage Core-Pinned Stack)
# Validated on: HP Z440 Workstation | Xeon E5-2690 v4 (14C/28T) | 128 GB RAM
# GPUs: 2 x AMD Radeon VII 16GB HBM2 (gfx906) + 1 x NVIDIA GT 730 (Display)
# Target OS: CachyOS / Arch Linux + Custom ROCm 7.2+ Build
#
# NOTE: Update /home/dan/... and /mnt/Stocare/... paths to match your system!
# ==============================================================================

# [STAGE 1: INIT] Wipe stale root server runtimes
echo "[STAGE 1: INIT] Killing stale server runtimes..."
sudo killall -9 llama-server 2>/dev/null || true
sleep 1

# [STAGE 2: VENDOR] Map logical binary and driver paths
cd /home/dan/llama.cpp || exit 1
mkdir -p logs
export LD_LIBRARY_PATH="/home/dan/llama.cpp/build/bin:/mnt/Stocare/rocm/lib:${LD_LIBRARY_PATH:-}"

# [STAGE 3: HAL] Initialize gfx906 driver variables
export HSA_OVERRIDE_GFX_VERSION=9.0.6
export HIP_VISIBLE_DEVICES=0,1

# Strict synchronous mode for PCIe 3.0 cluster stability
export GGML_REALLOC=1
export HIP_ALLOCATION_CACHE=1
export GGML_HIP_P2P=0
unset AMD_SERIAL_CONCURRENT || true

export HSA_FORCE_FINE_GRAIN_PCIE=1
export HSA_ENABLE_SDMA=0                 # Prevents PCIe buffer saturation
export HSA_XNACK=0

# hipBLASLt adjustments for maximum Pre-fill matrix throughput
export LLAMA_ENABLE_MTP_OPT=1
export GGML_HIP_FORCE_BLAS=1
export ROCBLAS_USE_HIPBLASLT=1
export ROCBLAS_TENSILE_LIBPATH=""        # Kept empty to bypass JIT Illegal Seek crashes
export ROCBLAS_JIT_CACHE_DISABLE=0
export DRI_PRIME=0

# [STAGE 4: KERNEL] Low-latency system memory tuning
sudo sysctl -w vm.swappiness=10 >/dev/null 2>&1 || true
sudo sysctl -w vm.max_map_count=262144 >/dev/null 2>&1 || true
sync && echo 3 | sudo tee /proc/sys/vm/drop_caches >/dev/null 2>&1 || true

# [STAGE 5: GUARD] Lock HBM2 clocks to 1000 MHz to prevent Hynix voltage-drop crashes
echo "[STAGE 5: GUARD] Locking HBM2 clocks to 1000 MHz via sysfs..."
for GPU in /sys/class/drm/card*/device; do
    echo "manual" | sudo tee "$GPU/power_dpm_force_performance_level" >/dev/null 2>&1 || true
    if [ -e "$GPU/hbm2_clock_table" ]; then
        echo "1000" | sudo tee "$GPU/hbm2_clock_table" >/dev/null 2>&1 || true
    fi
    echo "1" | sudo tee "$GPU/pp_od_clk_voltage" >/dev/null 2>&1 || true
done

# [STAGE 6: SYSTEM EXEC] Target symmetric context window via Core Pinning
PORT="9931"
MODEL="/mnt/Stocare/lmstudio_models/models/lmstudio-community/Qwen3.6-27B-GGUF/Qwen3.6-27B-Q6_K.gguf"
LOG_FILE="/home/dan/llama.cpp/logs/server-v9.2-STABLE.log"

if [ ! -f "$MODEL" ]; then
    echo "Error: Model file missing at $MODEL"
    exit 1
fi

echo "=========================================================================="
echo "  Endpoint : http://127.0.0.1:$PORT"
echo "  Context  : 45056 | MTP Enabled (draft-mtp)"
echo "=========================================================================="

# Taskset locks the process to physical cores 0,1,2, leaving remaining cores open for OS I/O
exec sudo nice -n -20 taskset -c 0,1,2 ./build/bin/llama-server \
  -m "$MODEL" \
  --host 127.0.0.1 \
  --port "$PORT" \
  --n-gpu-layers 99 \
  -fa on \
  -sm layer \
  --load-mode mmap \
  -b 512 \
  -ub 256 \
  -c 45056 \
  -n -1 \
  --cache-type-k q8_0 \
  --cache-type-v q8_0 \
  --parallel 1 \
  --threads 3 \
  --threads-batch 3 \
  --cont-batching \
  --cors-origins localhost \
  -lm none \
  --log-file "$LOG_FILE" \
  --spec-type draft-mtp \
  --spec-draft-n-max 2
