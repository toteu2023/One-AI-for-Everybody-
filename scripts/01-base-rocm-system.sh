#!/usr/bin/env bash
# 01-base-rocm-system.sh - OS base + ROCm 10.1 packages + performance locks.
# Extracted verbatim from docs/04 section 3 (measured on the HP Z440 + 2x Radeon VII rig).
# Canonical source of truth: docs/04-v2-rocm10-strata-0175.md
#
# IMPORTANT: run 03-pin.sh immediately after this script finishes and BEFORE
# any further system update. Between the install here and the pin there is a
# window where a pacman -Syu could pull a ROCm/LLVM that breaks gfx906 builds.
set -euo pipefail

PKGN=""
[ "${YES:-0}" = "1" ] && PKGN="--noconfirm"

echo "== 01: system update + ROCm SDK =="
sudo pacman -Syu $PKGN
sudo pacman -S $PKGN rocm-hip-sdk rocm-llvm hipblas rocblas cmake ninja git msgpack-cxx python python-pip
sudo usermod -a -G render,video "$USER"
echo "OK   groups: render,video ($USER) - re-login required before running GPU workloads"

echo "== 02: udev rule - force DPM performance level 'high' on AMD GPUs =="
# Stops Hynix HBM2 voltage-drop panics on Radeon VII (docs/04 section 3).
echo 'SUBSYSTEM=="drm", KERNEL=="card[0-9]*", ATTR{device/vendor}=="0x1002", ATTR{device/power_dpm_force_performance_level}="high"' | sudo tee /etc/udev/rules.d/30-amdgpu-high-perf.rules >/dev/null
sudo udevadm control --reload-rules && sudo udevadm trigger
echo "OK   /etc/udev/rules.d/30-amdgpu-high-perf.rules written (overwrite with same content = idempotent)"

echo "== 03: kernel memory tuning for mmap'd expert files =="
echo -e "vm.swappiness=10\nvm.max_map_count=262144" | sudo tee /etc/sysctl.d/99-strata.conf >/dev/null
sudo sysctl --system >/dev/null
echo "OK   /etc/sysctl.d/99-strata.conf + sysctl --system"

echo
echo "REMINDERS (manual, not scriptable):"
echo "  - lock HBM2 clock to 1000 MHz in LACT (docs/04 section 3)"
echo "  - NOW run 03-pin.sh before any other pacman -Syu"
