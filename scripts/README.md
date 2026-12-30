# scripts/ - gfx906 (Radeon VII / MI50) ROCm base installer

Machine-executable version of [docs/04](../docs/04-v2-rocm10-strata-0175.md).
**The guide is the source of truth**; when the two disagree, the guide wins and
this directory is buggy - open an issue.

Scope (decided 2026-12-31): ROCm base + custom rocBLAS/hipBLAS + pacman pin +
runtime env. The Strata engine, model pack and service setup stay in the guide.

## Use

```bash
bash 00-preflight.sh      # measurable checks + BIOS checklist (human)
bash 01-base-rocm-system.sh
bash 03-pin.sh            # right after 01, before any other pacman -Syu
# 02-build-rocblas-gfx906.sh is a stub: build per docs/04 section 4
bash install-all.sh       # runs 00 -> 01 -> 03 in order
```

Scripts are bash; they run fine from fish/zsh. Set `YES=1` for
non-interactive pacman. All paths inside are LITERAL (no shell variables).

## Honest status (measured 2026-12-31, source rig)

- `00-preflight.sh`: executed on the source rig - all hardware checks pass
  (Vega 20 x2, RAM, disks); the FAIL on a non-interactive run is `sudo` asking
  for a password, which is correct behaviour (run it in a real terminal).
- `03-pin.sh`: executed on the source rig - hits the idempotent
  "already pinned" path (62 words), zero changes, exit 0 without sudo.
- `01-base-rocm-system.sh`: extracted verbatim from docs/04 section 3;
  syntax-checked only, NOT re-run (it reinstalls the whole stack).
- `02-build-rocblas-gfx906.sh`: deliberate stub.
- `env/rocm-gfx906.env`: values mirror the live service; paths replaced with
  `/home/USER` placeholders on purpose - systemd env files are literal.
- `run_*.sh`: pre-existing station launchers (kept as-is, not part of the
  installer flow).


## Why the order is 01 -> 03 (not 03 -> 01)

The pinned list is generated from **installed** packages (`pacman -Qq`), so on
a fresh machine it can only run after 01. The protection window that matters
is "after install, forever after", which this order guarantees as long as no
other system update runs in between (install-all.sh prints the warning).
