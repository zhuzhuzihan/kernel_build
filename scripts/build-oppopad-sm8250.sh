#!/usr/bin/env bash
set -euo pipefail

# OPPO Pad (OPD2101, kona / SM8250-AC, Snapdragon 870) kernel build.
#
# Source layout mirrors an Android tree:
#   kernel/msm-4.19   oppo-source/android_kernel_oppo_sm8250
#   oppo-modules      oppo-source/android_kernel_modules_and_devicetree_oppo_sm8250
#   vendor -> oppo-modules/vendor
#
# The kernel tree contains symlinks such as
#   arch/arm64/kernel/rootguard -> ../../../../../vendor/oplus/...
#   arch/arm64/boot/dts/vendor  -> ../../../../../../vendor/qcom/...
# so the vendor tree must be available at the workspace root in exactly this
# layout. The modules repository also supplies the real techpack/ content.
#
# Anti-root: patch oplus_native_features.mk so the OPPO secure guard feature
# switches resolve to "no" before OplusKernelEnvConfig.mk turns them into
# CONFIG_OPLUS_SECURE_GUARD / CONFIG_OPLUS_ROOT_CHECK / CONFIG_OPLUS_MOUNT_BLOCK
# / CONFIG_OPLUS_EXECVE_BLOCK / CONFIG_OPLUS_EXECVE_REPORT /
# CONFIG_OPLUS_KEVENT_UPLOAD and -DOPLUS_DISALLOW_KEY_INTERFACES.

workspace="${GITHUB_WORKSPACE:-$(pwd)}"
kernel="${KERNEL_DIR:-$workspace/kernel/msm-4.19}"
modules="${OPPO_MODULES_DIR:-$workspace/oppo-modules}"
out="${KERNEL_OUT:-$kernel/out}"
artifacts="$workspace/artifacts/oppopad"

source_repo="${KERNEL_REPOSITORY:-oppo-source/android_kernel_oppo_sm8250}"
source_ref="${KERNEL_REF:-oppo/sm8250_t_13.0.0_oppopad}"
modules_repo="${MODULES_REPOSITORY:-oppo-source/android_kernel_modules_and_devicetree_oppo_sm8250}"
modules_ref="${MODULES_REF:-oppo/sm8250_t_13.0.0_oppopad}"
defconfig="${KERNEL_DEFCONFIG:-vendor/kona-perf_defconfig}"
image_target="${KERNEL_IMAGE_TARGET:-Image}"
disable_antiroot="${DISABLE_ANTIROOT:-true}"
disable_module_sig="${DISABLE_MODULE_SIG:-true}"
patch="$workspace/patch/oppopad/disable-oplus-antiroot.patch"
genksyms_patch="$workspace/patch/oppopad/genksyms-strip-packed.patch"
lds_patch="$workspace/patch/oppopad/fix-rtic-bss-placement.patch"
mode="${1:-build}"

case "$mode" in
  build|--verify-source) ;;
  *)
    printf 'Usage: %s [--verify-source]\n' "$0" >&2
    exit 2
    ;;
esac

make_args=(
  "O=$out"
  ARCH=arm64
  SUBARCH=arm64
  'CC=ccache clang'
  REAL_CC=clang
  # OPPO's 4.19 tree pipes llvm-objdump into grep -q; the old LLVM 11
  # objdump treats the resulting EPIPE as a fatal error. Use GNU objdump.
  OBJDUMP=aarch64-linux-gnu-objdump
  CLANG_TRIPLE=aarch64-linux-gnu-
  CLANG_TRIPLE_ARM32=arm-linux-gnueabi-
  CROSS_COMPILE=aarch64-linux-gnu-
  CROSS_COMPILE_ARM32=arm-linux-gnueabi-
  # build.config.common uses LLVM=1: AOSP clang 11 and ld.lld 11 from the
  # same prebuilt. GNU ld 2.38 (Ubuntu 22.04) additionally fails the
  # -shared relocatable vmlinux link with R_AARCH64_ADR_PREL_PG_HI21
  # truncation against selinux_state in .bss.rtic, which ld.lld handles.
  LLVM=1
  HOSTCC=gcc
  HOSTCXX=g++
  'HOSTCFLAGS=-O2 -Wall -std=gnu89 -fcommon'
  PYTHON=python3
  # OPPO source has legacy old-style definitions. The top Makefile adds
  # -Werror=<specific> flags, which are more specific than a bare -Wno-error.
  'KCFLAGS=-Wno-error -Wno-error=strict-prototypes'
  DTC_EXT=/usr/bin/dtc
  # Suppress scripts/setlocalversion's "+"/-g<hash> suffix: the patched source
  # tree is dirty, and stock vendor modules expect 4.19.157-perf vermagic.
  LOCALVERSION=
)

verify_source() {
  git -C "$kernel" apply --reverse --check "$genksyms_patch"
  git -C "$kernel" apply --reverse --check "$lds_patch"
  if [[ "$disable_antiroot" == true ]]; then
    git -C "$kernel" apply --reverse --check "$patch"
  fi
  git -C "$kernel" diff --binary HEAD \
    | cmp - "$artifacts/kernel-source.patch"
  git -C "$kernel" diff --cached --exit-code
}

case "$mode" in
  build) ;;
  --verify-source)
    verify_source
    exit 0
    ;;
esac

test -f "$kernel/Makefile" || {
  printf 'Kernel source not found at %s\n' "$kernel" >&2
  exit 1
}
test -d "$modules/vendor/oplus" || {
  printf 'OPPO vendor tree not found at %s/vendor/oplus\n' "$modules" >&2
  exit 1
}
test -f "$kernel/oplus_native_features.mk" || {
  printf 'Missing %s/oplus_native_features.mk\n' "$kernel" >&2
  exit 1
}

mkdir -p "$out" "$artifacts"

# Provide the AOSP-style vendor/ and techpack/ roots expected by the symmetric
# symlinks in the OPPO kernel tree.
if [[ ! -e "$workspace/vendor" ]]; then
  ln -s "$modules/vendor" "$workspace/vendor"
fi
if [[ -d "$modules/kernel/msm-4.19/techpack" ]]; then
  mkdir -p "$kernel/techpack"
  rsync -a "$modules/kernel/msm-4.19/techpack/" "$kernel/techpack/"
fi

# Start from an unmodified source tree, then apply build patches.
#   fix-rtic-bss-placement.patch: move .bss.rtic (selinux_state) into the
#   main .bss output section; OPPO's trailing second .bss block lands at
#   address 0x30 after STABS_DEBUG resets the location counter, which makes
#   ADRP relocations from .text fail out of range in GNU ld and ld.lld 11.
#   genksyms-strip-packed.patch: hide __packed from the genksyms pass only.
#   genksyms 4.19 rejects "union __attribute__((packed)) tag" as a syntax
#   error, silently drops or fails type definitions and skips the CRC for
#   gsi_write_channel_scratch (and others using those types). The attribute
#   is not part of the CRC, so the patched header removes it only when
#   __GENKSYMS__ is defined; the compiled kernel keeps packed layout.
patches=("$genksyms_patch" "$lds_patch")
if [[ "$disable_antiroot" == true ]]; then
  patches+=("$patch")
else
  printf 'DISABLE_ANTIROOT=false: building with stock OPPO secure guard.\n'
fi
if git -C "$kernel" diff --exit-code HEAD >/dev/null 2>&1; then
  for p in "${patches[@]}"; do
    git -C "$kernel" apply --check "$p"
    git -C "$kernel" apply "$p"
    printf 'Applied kernel patch: %s\n' "${p#"$workspace"/}"
  done
else
  for p in "${patches[@]}"; do
    git -C "$kernel" apply --reverse --check "$p"
  done
  printf 'Kernel patches already applied.\n'
fi
git -C "$kernel" diff --binary HEAD > "$artifacts/kernel-source.patch"

# Kbuild sub-makes do not see variables that OplusKernelEnvConfig.mk only
# includes in the top-level make: mm/Makefile, drivers/scsi/ufs/Makefile,
# mm/task_mem and others test $(OPLUS_FEATURE_*) with ifeq/ifneq. Without
# them the build picks weak stubs or skips vendor objects while the C call
# sites are still compiled with -DOPLUS_FEATURE_*, producing undefined
# symbols at vmlinux link (update_user_tasklist, is_reclaim_should_cancel,
# ufsf_*). Pass every single-token assignment from oplus_native_features.mk
# on the make command line so it propagates through MAKEFLAGS to sub-makes.
base_make_arg_count="${#make_args[@]}"
feature_args=()
while IFS='=' read -r feature_name feature_value; do
  [[ "$feature_name" =~ ^[A-Za-z_][A-Za-z0-9_]*$ ]] || continue
  [[ -n "$feature_value" && "$feature_value" != *[[:space:]]* ]] || continue
  feature_args+=("$feature_name=$feature_value")
done < <(grep -E '^[A-Za-z_][A-Za-z0-9_]*=[^[:space:]]+$' \
  "$kernel/oplus_native_features.mk")
make_args+=("${feature_args[@]}")
printf 'OPPO feature variables passed to kbuild: %d\n' "${#feature_args[@]}"

{
  printf 'OPPO Pad (OPD2101) kona SM8250 kernel build\n'
  printf 'Source: https://github.com/%s\n' "$source_repo"
  printf 'Source ref: %s\n' "$source_ref"
  printf 'Source commit: %s\n' "$(git -C "$kernel" rev-parse HEAD)"
  printf 'Modules source: https://github.com/%s\n' "$modules_repo"
  printf 'Modules ref: %s\n' "$modules_ref"
  printf 'Modules commit: %s\n' "$(git -C "$modules" rev-parse HEAD)"
  printf 'Defconfig: %s\n' "$defconfig"
  printf 'Image target: %s\n' "$image_target"
  printf 'Anti-root patch: %s\n' "$disable_antiroot"
  if [[ "$disable_antiroot" == true ]]; then
    printf 'Disabled OPLUS features: OPLUS_FEATURE_SECURE_GUARD, OPLUS_FEATURE_SECURE_ROOTGUARD, OPLUS_FEATURE_SECURE_MOUNTGUARD, OPLUS_FEATURE_SECURE_EXECGUARD, OPLUS_FEATURE_SECURE_KEVENTUPLOAD, OPLUS_FEATURE_SECURE_KEYINTERFACESGUARD\n'
    printf 'Anti-root patch file: patch/oppopad/disable-oplus-antiroot.patch\n'
  else
    printf 'Source patches: none\n'
  fi
  printf 'Disable module signature enforcement: %s\n' "$disable_module_sig"
  printf 'Compiler: %s\n' "$(clang --version | head -n 1)"
  printf 'Linker: %s\n' "$(aarch64-linux-gnu-ld --version | head -n 1)"
  printf 'Date: %s\n' "$(date -u +%FT%TZ)"
  printf 'Oplus feature variables: %d (from oplus_native_features.mk)\n' \
    "${#feature_args[@]}"
  printf 'Make arguments:'
  printf ' %q' "${make_args[@]:0:base_make_arg_count}"
  printf '\n'
} > "$artifacts/build_info.txt"

make -C "$kernel" "${make_args[@]}" "$defconfig" \
  2>&1 | tee "$artifacts/configure.log"

# Rebuilt kernels are expected to run with the stock vendor modules; module
# signing keys are generated per build, so keep MODULE_SIG_FORCE disabled.
if [[ "$disable_module_sig" == true ]]; then
  "$kernel/scripts/config" --file "$out/.config" \
    --disable MODULE_SIG \
    --disable MODULE_SIG_FORCE
fi

make -C "$kernel" "${make_args[@]}" olddefconfig \
  2>&1 | tee -a "$artifacts/configure.log"
cp "$out/.config" "$artifacts/kernel.config"

if [[ "$disable_antiroot" == true ]]; then
  printf 'Anti-root configuration after olddefconfig:\n' \
    | tee "$artifacts/anti-root-config.log"
  for feature in SECURE_GUARD SECURE_ROOTGUARD SECURE_MOUNTGUARD \
    SECURE_EXECGUARD SECURE_KEVENTUPLOAD SECURE_KEYINTERFACESGUARD; do
    grep -Fxq "OPLUS_FEATURE_${feature}=no" \
      "$kernel/oplus_native_features.mk" || {
        printf 'Anti-root feature is not disabled: OPLUS_FEATURE_%s\n' "$feature" >&2
        exit 1
      }
    printf 'OPLUS_FEATURE_%s=no\n' "$feature" \
      | tee -a "$artifacts/anti-root-config.log"
  done
  for symbol in OPLUS_SECURE_GUARD OPLUS_ROOT_CHECK OPLUS_MOUNT_BLOCK \
    OPLUS_EXECVE_BLOCK OPLUS_EXECVE_REPORT OPLUS_KEVENT_UPLOAD; do
    if grep -Eq "^CONFIG_${symbol}=y$" "$out/.config"; then
      printf 'Anti-root symbol is still enabled: CONFIG_%s=y\n' "$symbol" >&2
      exit 1
    fi
  done
fi

make -C "$kernel" "${make_args[@]}" -j"$(nproc)" "$image_target" \
  2>&1 | tee "$artifacts/build.log"

if [[ "$disable_antiroot" == true ]]; then
  # The guard code is compiled only when its CONFIG_* symbols are exported by
  # OplusKernelEnvConfig.mk. A successful anti-root build must not link any of
  # the root/mount/exec guard entry points.
  if aarch64-linux-gnu-nm --defined-only "$out/vmlinux" \
    | grep -Eq '[[:space:]][Tt][[:space:]]+(oplus_root_check_succ|oplus_root_reboot|oplus_invoke_syscall|oplus_mount_block|oplus_exec_block)$'; then
    printf 'Anti-root guard symbols are still linked into vmlinux:\n' >&2
    aarch64-linux-gnu-nm --defined-only "$out/vmlinux" \
      | grep -E '[[:space:]][Tt][[:space:]]+(oplus_root_check_succ|oplus_root_reboot|oplus_invoke_syscall|oplus_mount_block|oplus_exec_block)$' >&2
    exit 1
  fi
  printf 'Anti-root guard symbols absent from vmlinux.\n' \
    | tee "$artifacts/anti-root-verify.log"
fi

cp "$out/arch/arm64/boot/$image_target" "$artifacts/$image_target"
cp "$out/include/config/kernel.release" "$artifacts/kernel.release"
kernel_release=$(< "$artifacts/kernel.release")
printf 'Kernel release: %s\n' "$kernel_release" >> "$artifacts/build_info.txt"
if [[ -n "${GITHUB_OUTPUT:-}" ]]; then
  printf 'kernel_release=%s\n' "$kernel_release" >> "$GITHUB_OUTPUT"
fi

verify_source
ccache --show-stats
