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
  CROSS_COMPILE_ARM32=arm-linux-gnueabi- HOSTCC=gcc HOSTCXX=g++
  'HOSTCFLAGS=-O2 -Wall -std=gnu89 -fcommon' PYTHON=python3
  'KCFLAGS=-Wno-error -Wno-error=strict-prototypes' DTC_EXT=/usr/bin/dtc
  LOCALVERSION=
)
make -C "$kernel" "${make_args[@]}" vendor/kona-perf_defconfig > /tmp/diag-configure.log 2>&1
make -C "$kernel" "${make_args[@]}" olddefconfig >> /tmp/diag-configure.log 2>&1
# Keep the genksyms .ver output for inspection.
sed -i 's/rm -f \$(@D)\/\.tmp_\$(@F) \$(@D)\/\.tmp_\$(@F:.o=.ver);/true;/' "$kernel/scripts/Makefile.build"
grep -n 'true;' "$kernel/scripts/Makefile.build" | head -3
set +e
make -C "$kernel" "${make_args[@]}" V=1 -j"$(nproc)" drivers/platform/msm/gsi/gsi.o > /tmp/diag-gsi.log 2>&1
rc=$?
set -e
echo "make rc=$rc"
echo "=== genksyms-ish stderr ==="
grep -nE 'undefined symbol|expand undefined|modversion|syntax error|parse error|genksyms' /tmp/diag-gsi.log | head -40 || true
echo "=== files ==="
ls -la "$out/drivers/platform/msm/gsi/" | head -30
ver="$out/drivers/platform/msm/gsi/.tmp_gsi.o.ver"
if [[ -f "$ver" ]]; then
  echo "=== .ver lines: $(wc -l < "$ver") ==="
  grep -n 'gsi_write_channel_scratch' "$ver" || echo "MISSING gsi_write_channel_scratch in .ver"
  head -5 "$ver"
else
  echo "no .ver at $ver"
fi
echo "=== nm .tmp_gsi.o crc symbols ==="
obj="$out/drivers/platform/msm/gsi/.tmp_gsi.o"
if [[ -f "$obj" ]]; then
  aarch64-linux-gnu-nm "$obj" | grep -E '__crc_gsi_write_channel_scratch|__ksymtab_gsi_write_channel_scratch' || true
fi
echo "=== preprocessed export lines around symbol ==="
cmdline=$(grep -n 'CC      drivers/platform/msm/gsi/gsi.o' /tmp/diag-gsi.log | head -1 || true)
echo "cmdline marker: $cmdline"
grep -n 'gsi_write_channel_scratch' /tmp/diag-gsi.log | head -20 || true
