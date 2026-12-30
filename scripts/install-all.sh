#!/usr/bin/env bash
# install-all.sh - orchestrator for the gfx906 (Radeon VII / MI50) ROCm base.
# Scope: ROCm base + custom rocBLAS/hipBLAS + pacman pin + runtime env.
# The Strata engine build and the model pack stay in the guide (docs/04) -
# upstream moves too fast to freeze in a script.
#
# Real execution order: 00 -> 01 -> 03 (the pin lists INSTALLED packages, so
# it must come right after 01 and before any other system update). 02 stays a
# manual step for now (see its header).
set -euo pipefail
cd "$(dirname "$0")"

echo "### 00-preflight"
bash 00-preflight.sh

echo; echo "### 01-base-rocm-system (full system update inside - do NOT run another -Syu before 03-pin finishes)"
bash 01-base-rocm-system.sh

echo; echo "### 03-pin"
bash 03-pin.sh

echo; echo "### STOP HERE - remaining steps are documented, not scripted:"
echo "  02  custom rocBLAS 5.2 + hipBLAS 3.2 prefix  -> docs/04 section 4"
echo "  Strata build + CUDA-gate patch               -> docs/04 sections 5-6"
echo "  model pack                                   -> docs/04 section 7"
echo "  service + env (use scripts/env/rocm-gfx906.env with EnvironmentFile=, never source it)"
