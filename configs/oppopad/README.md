# OPPO Pad (OPD2101 / kona SM8250) build configuration

OPPO Pad first generation is **OPD2101**, using the Qualcomm **kona**
platform (SM8250-AC, Snapdragon 870). The official source repository is
`oppo-source/android_kernel_oppo_sm8250`; the matching modules/devicetree
repository is `oppo-source/android_kernel_modules_and_devicetree_oppo_sm8250`.
Use the same branch in both repositories:

- `oppo/sm8250_t_13.0.0_oppopad` — OPPO PAD OS13.0.0 (Android 13), Linux 4.19.157
- `oppo/sm8250_11.0_oppo_pad` — OPPO Pad OS11.0 (Android 11), Linux 4.19.157

The OPPO Pad branch is an Android 13 kernel tree whose `kona-perf_defconfig`
already contains the OPPO Pad configuration. The source repository's
`build.config.common` pins the AOSP prebuilt `clang-r399163b`
(`prebuilts-master/clang/host/linux-x86/clang-r399163b/bin`, androidx
`android-4.19-stable`, `LLVM=1`, `KMI_GENERATION=0`); the workflow fetches
that exact prebuilt from commit `ee49fa39ce9be1c2a9d55bdc3a841e13e21af254`.

## Repository layout

The OPPO kernel tree is written for an Android source tree and contains many
symbolic links into `vendor/`, for example:

```text
arch/arm64/kernel/rootguard -> ../../../../../vendor/oplus/kernel/secureguard/rootguard
arch/arm64/boot/dts/vendor  -> ../../../../../../vendor/qcom/proprietary/devicetree-4.19
```

Therefore the workflow checks out the sources as:

```text
kernel/msm-4.19        # android_kernel_oppo_sm8250
oppo-modules/          # android_kernel_modules_and_devicetree_oppo_sm8250
vendor -> oppo-modules/vendor
```

and overlays `oppo-modules/kernel/msm-4.19/techpack/` into
`kernel/msm-4.19/techpack/`. The script creates these links and the overlay
before invoking kbuild. A flat checkout of only the main kernel repository
will fail to resolve OPPO/QCOM symlink targets and will not contain the real
`techpack/camera`, `techpack/display` and `techpack/video` sources.

## Anti-root removal

`oplus_native_features.mk` is the feature declaration file consumed by
`OplusKernelEnvConfig.mk`. Its lines 27–32 enable the OPPO secure-guard family:

```make
OPLUS_FEATURE_SECURE_GUARD=yes
OPLUS_FEATURE_SECURE_ROOTGUARD=yes
OPLUS_FEATURE_SECURE_MOUNTGUARD=yes
OPLUS_FEATURE_SECURE_EXECGUARD=yes
OPLUS_FEATURE_SECURE_KEVENTUPLOAD=yes
OPLUS_FEATURE_SECURE_KEYINTERFACESGUARD=yes
```

`patch/oppopad/disable-oplus-antiroot.patch` changes all six to `no`. This
is sufficient because `OplusKernelEnvConfig.mk` checks each variable with
`ifeq (...,yes)` and only then exports the corresponding `CONFIG_*` and
`-D` flags:

| Feature variable | CONFIG/-D switch | Effect disabled by the patch |
|---|---|---|
| `OPLUS_FEATURE_SECURE_GUARD` | `CONFIG_OPLUS_SECURE_GUARD` | Master gate for `arch/arm64/kernel/rootguard/` |
| `OPLUS_FEATURE_SECURE_ROOTGUARD` | `CONFIG_OPLUS_ROOT_CHECK` | Syscall wrapper that kills a process when uid/euid/fsuid decreases or `addr_limit` is raised |
| `OPLUS_FEATURE_SECURE_MOUNTGUARD` | `CONFIG_OPLUS_MOUNT_BLOCK` | Blocks read-write remount of `/system` and `/vendor`, optionally reporting it as a kernel event |
| `OPLUS_FEATURE_SECURE_EXECGUARD` | `CONFIG_OPLUS_EXECVE_BLOCK`, `CONFIG_OPLUS_EXECVE_REPORT` | Blocks exec under `/data` (outside `/data/local/tmp`) for root, and reports execve |
| `OPLUS_FEATURE_SECURE_KEVENTUPLOAD` | `CONFIG_OPLUS_KEVENT_UPLOAD` | Netlink `kernel_event` upload of `root_check`, `mount_report` and `execve_report` events |
| `OPLUS_FEATURE_SECURE_KEYINTERFACESGUARD` | `-DOPLUS_DISALLOW_KEY_INTERFACES` | Makes the real mount/exec blocking implementations compile; without it those functions are stubbed to return 0 |

With the six variables set to `no`, the guard objects are not built and the
source-level `#ifdef CONFIG_OPLUS_*` blocks in `fs/exec.c`, `fs/namespace.c`,
`arch/arm64/kernel/syscall.c`, `net/socket.c` and `arch/arm64/kernel/asm-offsets.c`
are compiled out. `CONFIG_OPLUS_SECURE`, `CONFIG_OPLUS_SECURE_QCOM` and
`CONFIG_OPLUS_SECURE_COMMON` in `kona-perf_defconfig` belong to the separate
`vendor/oplus/secure/common` secure-boot/fuse driver, not to the rootguard
implementation, and are left untouched.

The build script additionally verifies the result:

- all six `OPLUS_FEATURE_SECURE_*` variables are `no` in the patched source;
- none of the six guard `CONFIG_*` symbols is enabled in the final `.config`;
- the linked `vmlinux` contains none of the guard entry points
  (`oplus_root_check_succ`, `oplus_root_reboot`, `oplus_invoke_syscall`,
  `oplus_mount_block`, `oplus_exec_block`).

`OPLUS_FEATURE_SECURE_*` names remain in the generated
`OPLUS_NATIVE_FEATURE_SET`/`OPLUS_NATIVE_MACRO_FEATURES` list lines; those
lists are not used by `OplusKernelEnvConfig.mk` to decide whether to build
the guard. The per-feature assignments above are the decision points.

## Module signing

`vendor/kona-perf_defconfig` enables `CONFIG_MODULE_SIG=y`,
`CONFIG_MODULE_SIG_FORCE=y` and `CONFIG_MODULE_SIG_SHA512=y`. A custom build
generates its own signing key, so stock OPPO vendor modules will not be
trusted by the new kernel. The workflow therefore disables `MODULE_SIG` and
`MODULE_SIG_FORCE` by default (matching LineageOS's SM8250 kernel practice)
so that the Image can load the stock vendor modules. This can be turned off
with the `disable_module_sig` workflow input.

## Build and packaging

`scripts/build-oppopad-sm8250.sh`:

1. validates the `kernel/msm-4.19` and `oppo-modules` layout;
2. creates `vendor -> oppo-modules/vendor` and overlays techpack;
3. applies `patch/oppopad/disable-oplus-antiroot.patch`,
   `patch/oppopad/genksyms-strip-packed.patch` and
   `patch/oppopad/fix-rtic-bss-placement.patch`, and records the diff;
4. runs `make vendor/kona-perf_defconfig`;
5. disables module signature enforcement, runs `olddefconfig`;
6. builds `Image` with AOSP Clang r399163b and ld.lld 11 (`LLVM=1`);
7. verifies that the anti-root guard symbols are absent from `vmlinux`;
8. emits `Image`, `kernel.config`, `kernel.release`, `build_info.txt`,
   `kernel-source.patch` and `anti-root-verify.log`.

The r399163b toolchain needs four compatibility overrides.

1. `scripts/Makefile.build` pipes `$(OBJDUMP) -h` into `grep -q __ksymtab`;
   the old LLVM 11 `llvm-objdump` treats the resulting EPIPE as fatal, so the
   script selects GNU `aarch64-linux-gnu-objdump` for `OBJDUMP`. Everything
   else uses the AOSP prebuilt through `LLVM=1`, matching
   `build.config.common`.

2. OPPO's 4.19 tree carries legacy old-style function definitions while the
   top Makefile adds specific `-Werror=strict-prototypes`; a bare
   `-Wno-error` cannot override a more specific `-Werror=...`, so `KCFLAGS`
   adds `-Wno-error=strict-prototypes` (only that warning is overridden;
   clang 11 rejects some newer `-Werror=...` names).

3. `patch/oppopad/genksyms-strip-packed.patch` wraps the `__packed` macro in
   `include/linux/compiler_types.h` with `#ifdef __GENKSYMS__`. OPPO's headers
   put the attribute between keyword and tag
   (`struct __packed gsi_tre`, `union __packed gsi_channel_scratch`), which
   genksyms 4.19 rejects as a syntax error. Kbuild runs genksyms without
   `-w`, so the errors were silent: `gsi_write_channel_scratch` never got a
   CRC in `.tmp_gsi.ver` (45 of 46 exports present), the weak undefined
   `__crc_gsi_write_channel_scratch` stayed in `gsi.o`, and the `-shared`
   relocatable vmlinux link failed with `R_AARCH64_ABS32` against it.
   Attributes do not contribute to symbol CRCs, so hiding `__packed` from the
   `__GENKSYMS__` preprocessing pass only leaves the compiled kernel byte
   layout unchanged while letting genksyms parse every type and emit all 46
   CRCs. Both GNU ld 2.38 and ld.lld 11 also fail the `-shared` link on
   `selinux_state` in `.bss.rtic` until override 4 moves that section.

4. `patch/oppopad/fix-rtic-bss-placement.patch` fixes OPPO's custom
   `arch/arm64/kernel/vmlinux.lds.S`. OPPO puts `__rticdata`
   (`security/selinux/hooks.c: selinux_state`, section `.bss.rtic`) in a
   second `.bss : { RTIC_BSS }` output section after `STABS_DEBUG`.
   Those debug sections use address 0 and reset the location counter, so
   GNU ld 2.38 and ld.lld 11 place the section near address `0x30`; every
   `ADRP` from `.text` to `selinux_state` then fails with
   `R_AARCH64_ADR_PREL_PG_HI21 out of range`. The patch defines
   `BSS_FIRST_SECTIONS` to put `KEEP(*(.bss.rtic))` inside the main `.bss`
   and removes the trailing block, keeping `selinux_state` inside
   `__bss_start..__bss_stop` so `head.S` clears it.

`OplusKernelEnvConfig.mk` is included only by the top-level Makefile, so its
`OPLUS_FEATURE_*` values are not visible to Kbuild sub-makes unless exported or
passed on the command line. Several Makefiles branch on them with
`ifeq/ifneq`, for example:

- `mm/Makefile`: `ifeq ($(OPLUS_FEATURE_PROCESS_RECLAIM), yes)` selects
  `process_mm_reclaim.o` and `ifeq ($(OPLUS_FEATURE_MEMLEAK_DETECT), yes)`
  adds `mm/task_mem/` (`update_user_tasklist`);
- `drivers/scsi/ufs/Makefile`: `ifneq ($(OPLUS_FEATURE_UFSPLUS),)` adds
  `ufsfeature.o` and `ufstw.o`, `ifneq ($(OPLUS_FEATURE_PADL_STATISTICS),)`
  adds `ufs_signal_quality.o`, `ifneq ($(OPLUS_FEATURE_UFS_SHOW_LATENCY),)`
  adds `ufs_latency_hist.o`.

When those variables are missing in the sub-make, the C call sites still compile
with the `-DOPLUS_FEATURE_*` macros while the providers are replaced by weak
stubs or skipped, which surfaces as undefined symbols at the vmlinux link
(`update_user_tasklist`, `is_reclaim_should_cancel`, `ufsf_*`). The script
parses every single-token `NAME=VALUE` assignment from
`oplus_native_features.mk` (237 variables on the OPPO Pad OS13 branch) and
passes them on the make command line, so they propagate through `MAKEFLAGS` to
every sub-make exactly like the Android build's exported configuration.

The script passes `LOCALVERSION=` on the make command line. With
`CONFIG_LOCALVERSION="-perf"` this keeps the release string at
`4.19.157-perf` instead of adding `+` because the patched source is dirty;
matching the stock vermagic is required for the retained vendor modules.

The GitHub Actions workflow packages the `Image` into an AnyKernel3 ZIP with
`anykernel/oppopad/anykernel.sh`. AnyKernel3 uses `BLOCK=auto` and
`IS_SLOT_DEVICE=auto`, preserving the installed ramdisk and the boot image's
DTB section; the workflow is intentionally restricted to OPPO Pad and keeps
`do.devicecheck=0` because some ColorOS builds do not expose `OPD2101` in
`ro.product.device`.

In GitHub Actions select **OPPO Pad (OPD2101 / kona SM8250) Kernel Build
(anti-root disabled)**, then **Run workflow**. Leave the repository/ref
inputs empty to use the official branch. When overriding `kernel_ref` with a
commit SHA, set `modules_ref` explicitly to the matching modules branch; the
workflow otherwise follows `kernel_ref` for the modules repository. The
generated ZIP is attached to the workflow artifact (and optionally a GitHub
Release).

The workflow produces an `Image`, not `boot.img`; it is designed for
AnyKernel3 or manual kernel replacement, not for flashing a raw partition.
