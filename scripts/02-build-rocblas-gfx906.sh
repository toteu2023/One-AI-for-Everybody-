#!/usr/bin/env bash
# 02-build-rocblas-gfx906.sh - STUB, intentionally not automated yet.
# The custom rocBLAS 5.2 + hipBLAS 3.2 build takes hours and its failure
# modes need human reading of Tensile/ninja output. It will be automated
# only after the recipe below is run once from a script on a real rig.
# Canonical recipe: docs/04-v2-rocm10-strata-0175.md section 4.
set -euo pipefail
cat <<'MSG'
NOT IMPLEMENTED (by design).

Build the custom rocBLAS/hipBLAS prefix manually from docs/04 section 4:
  - clone rocm-libraries at branch rocm-7.2.0 (sparse: rocblas, tensile, hipblas)
  - cmake with -DGPU_TARGETS=gfx906 -DCMAKE_INSTALL_PREFIX=$HOME/rocblas-custom
  - apply the two Tensile v_dot4_i32_i8 sed patches (MAC_I8X4.py, Code.py)
  - ninja -j 14 install, then hipblas-common, then hipblas against the prefix

Result check (from docs/04): ~/rocblas-custom/lib/librocblas.so.5.2 and
libhipblas.so.3.2 must exist; they are preloaded by scripts/env/rocm-gfx906.env.
MSG
exit 1
