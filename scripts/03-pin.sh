#!/usr/bin/env bash
# 03-pin.sh - freeze the AI stack in /etc/pacman.conf (IgnorePkg).
# Extracted from docs/04 section 11 (60 packages, live-verified on the rig).
# Canonical source of truth: docs/04-v2-rocm10-strata-0175.md
#
# Order note: this script MUST run AFTER 01-base-rocm-system.sh because the
# pinned list is generated from INSTALLED packages (pacman -Qq). On a fresh
# machine the correct sequence is 00 -> 01 -> 03 with no system update in
# between; the IgnorePkg list then blocks every future ROCm/LLVM/kernel bump.
set -euo pipefail

CONF=/etc/pacman.conf

echo "== 03-pin: freeze kernel / ROCm / LLVM / firmware in pacman =="

# Idempotency: an installed, pinned rig has rocblas on an active IgnorePkg line.
# This branch is read-only (no sudo needed).
if grep -q '^IgnorePkg' "$CONF" && grep '^IgnorePkg' "$CONF" | grep -qw rocblas; then
  N=$(grep '^IgnorePkg' "$CONF" | wc -w)
  echo "OK   pacman.conf already pins the AI stack ($N words on the IgnorePkg line) - nothing to do"
  exit 0
fi

# From here on the script modifies files: sudo is required.
sudo -v

EXTRA=$(pacman -Qq | grep -E '^(linux-firmware|amdsmi|comgr|miopen|rccl|roc[a-z]+)' | tr '\n' ' ')
if [ -z "$EXTRA" ]; then
  echo "FAIL no installed packages match the AI-stack pattern. Run 01-base-rocm-system.sh first;"
  echo "     refusing to write an empty pin."
  exit 1
fi

BACKUP="/etc/pacman.conf.bak-gfx906-installer-$(date +%Y%m%d-%H%M%S)"
sudo cp -a "$CONF" "$BACKUP"
echo "OK   backup: $BACKUP"

if grep -q '^IgnorePkg' "$CONF"; then
  # Active line exists (our rig): append, same operation as docs/04 section 11.
  sudo sed -i "/^IgnorePkg/ s/ *$/ $EXTRA/" "$CONF"
else
  # No active line: pacman.conf accepts a fresh IgnorePkg line at EOF.
  printf 'IgnorePkg = %s\n' "$EXTRA" | sudo tee -a "$CONF" >/dev/null
fi

N=$(grep '^IgnorePkg' "$CONF" | wc -w)
if [ "$N" -lt 2 ]; then
  echo "FAIL IgnorePkg line still looks empty after edit - restore $BACKUP and edit manually"
  exit 1
fi
echo "OK   IgnorePkg now covers $N words - verify with: checkupdates | grep -iE 'rocm|hip|llvm|rccl|linux-firmware'"
