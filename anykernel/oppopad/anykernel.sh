#!/sbin/sh
# AnyKernel3 configuration for OPPO Pad (OPD2101, kona / SM8250-AC).
#
# OPPO Pad is an A/B-style Qualcomm device. Use AnyKernel3's auto detection
# for both the block partition and the active slot; the workflow is intended
# only for this tablet, so device-name matching is disabled (some ColorOS
# builds do not expose the model name in ro.product.device).
properties() { '
kernel.string=@KERNEL_STRING@
do.devicecheck=0
do.modules=0
do.systemless=0
do.cleanup=1
do.cleanuponabort=1
device.name1=OPD2101
device.name2=OPPO Pad
supported.versions=
supported.patchlevels=
supported.vendorpatchlevels=
'; }

BLOCK=auto;
IS_SLOT_DEVICE=auto;
RAMDISK_COMPRESSION=auto;
PATCH_VBMETA_FLAG=auto;

. tools/ak3-core.sh;

# Replace the kernel while retaining the installed ramdisk and any DTB
# section already present in the boot image.
split_boot;
flash_boot;
