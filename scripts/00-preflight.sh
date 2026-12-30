#!/usr/bin/env bash
# 00-preflight.sh - check what CAN be measured for the gfx906 ROCm install.
# BIOS/POST failures cannot be scripted: the checklist at the end needs human eyes.
# Checks extracted from docs/04 sections 2 and 3 (measured on the HP Z440 + 2x Radeon VII rig).
# Canonical source of truth: docs/04-v2-rocm10-strata-0175.md
set -euo pipefail

FAILED=0
ok()   { echo "OK   $*"; }
warn() { echo "WARN $*"; }
fail() { echo "FAIL $*"; FAILED=1; }

echo "== 00-preflight: gfx906 ROCm installer =="

# Distro / package manager
command -v pacman >/dev/null 2>&1 || fail "pacman not found: this installer targets Arch/CachyOS only"
if [ -r /etc/os-release ]; then
  . /etc/os-release
  case "${ID:-}" in
    cachyos|arch) ok "distro: ${PRETTY_NAME:-$ID}" ;;
    *) warn "distro '$ID' not tested; guide assumes CachyOS/Arch package set" ;;
  esac
fi

# Vega 20 (gfx906) PCI devices - 66af measured live on this rig's Radeon VII;
# 66a0-66a7 are the other Vega 20 IDs (MI50 family).
if command -v lspci >/dev/null 2>&1; then
  VEGA=$(lspci -nn | grep -cE '\[1002:(66a[0-7]|66af)\]' || true)
  if [ "${VEGA:-0}" -gt 0 ]; then
    ok "Vega 20 / gfx906 functions found: $VEGA"
  else
    fail "no Vega 20 (Radeon VII / MI50, 1002:66a*) device found - wrong hardware for this installer"
  fi
else
  warn "lspci not found (pciutils); cannot verify GPU presence"
fi

# Host RAM (docs/04 section 2: 64 GB thrashes, 128 GB measured clean;
# threshold in GiB - the advertised 128 GB shows as 125 GiB under Linux)
RAM_GB=$(awk '/MemTotal/ {printf "%d", $2/1048576}' /proc/meminfo)
if [ "$RAM_GB" -ge 120 ]; then ok "RAM: ${RAM_GB} GiB"; elif [ "$RAM_GB" -ge 60 ]; then warn "RAM: ${RAM_GB} GiB - minimum sizing; expect page-cache thrash with the 128K pack (docs/04 section 2)"; else fail "RAM: ${RAM_GB} GiB - below the 64 GB minimum for this pack"; fi

# Disk space: sources + builds on / ; pack on a second disk (docs/04 section 7, ~61.5 GB)
ROOT_GB=$(df -BG --output=avail / | tail -1 | tr -dc '0-9')
[ "$ROOT_GB" -ge 100 ] && ok "free on /: ${ROOT_GB} GB" || fail "free on /: ${ROOT_GB} GB - need >= 100 GB for ROCm + rocBLAS/hipBLAS + Strata builds"
if [ -d /mnt/modele ]; then
  if [ -f /mnt/modele/qwen38-iq4xs-pack/experts.bin ]; then
    ok "/mnt/modele: pack already present"
  else
    NV_GB=$(df -BG --output=avail /mnt/modele | tail -1 | tr -dc '0-9')
    [ "$NV_GB" -ge 80 ] && ok "free on /mnt/modele: ${NV_GB} GB" || warn "/mnt/modele has ${NV_GB} GB free and no pack yet - pack needs ~62 GB (docs/04 section 7)"
  fi
else
  warn "/mnt/modele not mounted - plan a disk with >= 80 GB for the packed model before section 7"
fi

# sudo must work for the next scripts
sudo -v || fail "sudo not available"

# BIOS checklist - NOT scriptable (docs/04 section 2, measured failures):
cat <<'CHK'
== BIOS checklist (human verification required) ==
  [ ] Above 4G Decoding = Enabled
  [ ] PCIe Link Speed = Gen 3 (x16 + x16)
  [ ] ASPM power saving = Disabled
  [ ] BIOS version is a known-working one (NEVER update to fix GPU issues:
      newer revisions broke boot with 3 GPUs on both tested platforms)
  [ ] Safe POST: PS/2 keyboard, low resolution, no third AMD board installed
CHK
if [ -t 0 ]; then
  REPLY=""
  read -r -p "Confirm you verified every box above [y/N] " REPLY || true
  case "$REPLY" in
    y|Y) ok "BIOS checklist confirmed by operator" ;;
    *) fail "BIOS checklist not confirmed - fix the BIOS before running the installer" ;;
  esac
else
  warn "non-interactive run: skipping BIOS confirmation - verify it yourself, this is the #1 failure cause"
fi

echo
if [ "$FAILED" -eq 0 ]; then
  ok "preflight passed"
else
  fail "preflight found problems (see FAIL lines above) - fix them before continuing"
  exit 1
fi
