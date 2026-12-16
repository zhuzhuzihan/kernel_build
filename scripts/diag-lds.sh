#!/usr/bin/env bash
set -euo pipefail
workspace="${GITHUB_WORKSPACE:-$(pwd)}"
kernel="$workspace/kernel/msm-4.19"
modules="$workspace/oppo-modules"
out="$kernel/out"
if [[ ! -e "$workspace/vendor" ]]; then ln -s "$modules/vendor" "$workspace/vendor"; fi
if [[ -d "$modules/kernel/msm-4.19/techpack" ]]; then
  mkdir -p "$kernel/techpack"
  rsync -a "$modules/kernel/msm-4.19/techpack/" "$kernel/techpack/"
fi
make_args=(
  "O=$out" ARCH=arm64 SUBARCH=arm64 'CC=ccache clang' REAL_CC=clang
  OBJDUMP=aarch64-linux-gnu-objdump CLANG_TRIPLE=aarch64-linux-gnu-
  CLANG_TRIPLE_ARM32=arm-linux-gnueabi- CROSS_COMPILE=aarch64-linux-gnu-
  CROSS_COMPILE_ARM32=arm-linux-gnueabi-
  HOSTCC=gcc HOSTCXX=g++ 'HOSTCFLAGS=-O2 -Wall -std=gnu89 -fcommon'
  PYTHON=python3 'KCFLAGS=-Wno-error -Wno-error=strict-prototypes'
  DTC_EXT=/usr/bin/dtc LOCALVERSION=
)
make -C "$kernel" "${make_args[@]}" vendor/kona-perf_defconfig > /tmp/diag-lds-cfg.log 2>&1
make -C "$kernel" "${make_args[@]}" olddefconfig >> /tmp/diag-lds-cfg.log 2>&1
timeout 420 make -C "$kernel" "${make_args[@]}" -j"$(nproc)" arch/arm64/kernel/vmlinux.lds > /tmp/diag-lds.log 2>&1 || { echo 'lds make failed'; tail -30 /tmp/diag-lds.log; }
lds="$out/arch/arm64/kernel/vmlinux.lds"
ls -la "$lds"
echo "=== bss/rtic grep ==="
grep -n -B6 -A14 'bss.rtic\|RTIC' "$lds" || echo "no rtic in generated lds"
echo "=== tail 120 lines ==="
tail -120 "$lds"
