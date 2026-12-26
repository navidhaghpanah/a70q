### AnyKernel3 Configuration for Samsung Galaxy A70 (SM-A705FN / a70q)
### Kali NetHunter Kernel Edition
###
### This package targets the LineageOS 20 / Android 13 a70q tree.  The
### boot partition is expected to be non-A/B, but this must be verified on
### the exact firmware.  Use the UPPERCASE AK3 variables below; lowercase
### legacy names are ignored by
### current AnyKernel3 releases.

properties() { '
kernel.string=Kali NetHunter Kernel for Samsung Galaxy A70 (SM-A705FN / a70q)
do.devicecheck=1
do.modules=0
do.systemless=0
do.cleanup=1
do.cleanuponabort=0
device.name1=a70q
device.name2=a705f
device.name3=a705fn
device.name4=SM-A705F
device.name5=SM-A705FN
supported.versions=13
supported.patchlevels=
supported.vendorpatchlevels=
'; }

## AnyKernel install
## boot files attributes
boot_attributes() {
# This zip ships no /ramdisk files.  setup_ak may already have removed the
# empty placeholder tree, so do not try to chmod a missing directory.
[ -d "$RAMDISK" ] || return 0;
set_perm_recursive 0 0 755 644 $RAMDISK/*;
set_perm_recursive 0 0 750 750 $RAMDISK/init* $RAMDISK/sbin;
} # end attributes

## boot shell variables
# Expected A70 layout: /dev/block/by-name/boot (non-A/B). Verify this on the
# exact firmware before flashing; do not assume every A70 variant is identical.
BLOCK=/dev/block/by-name/boot;
IS_SLOT_DEVICE=0;
RAMDISK_COMPRESSION=auto;
PATCH_VBMETA_FLAG=auto;

# Fallback probe for Qualcomm/Samsung recovery layouts where the canonical
# by-name symlink is not exposed.  Do not add _a/_b here: this package is
# intentionally for the non-A/B boot layout.
if [ ! -e "$BLOCK" ]; then
  for cand in /dev/block/bootdevice/by-name/boot \
              /dev/block/platform/*/by-name/boot \
              /dev/block/platform/*/*/by-name/boot \
              /dev/block/soc/*/by-name/boot \
              /dev/block/*/by-name/boot; do
    for c in $cand; do
      [ -e "$c" ] && { BLOCK="$c"; break 2; }
    done
  done
fi

## import patching functions/variables and setup patching - see for reference
. tools/ak3-core.sh;

## --------------------------------------------------------
## install_modules (optional payload)
##
## The A70 defconfig builds the critical Wi-Fi/BT drivers into the kernel.
## If a build also produces .ko files, package_anykernel.sh stages them as
## an ak3-helper module instead of relying on AK3's manager-specific gate.
## The module keeps <kernel-release>/ below system/lib/modules so modprobe
## can find modules.dep, and removes itself when the running kernel changes.
## With no .ko payload this function is a no-op.
## --------------------------------------------------------
install_modules() {
  local moddir=/data/adb/modules/ak3-helper

  if [ ! -d "$AKHOME/modules" ] || [ -z "$(find "$AKHOME/modules" -name '*.ko' 2>/dev/null)" ]; then
    ui_print "[-] No kernel modules in this package";
    return 0;
  fi

  # This kernel does not add KernelSU support.  Do not create a module store
  # on a stock device or install a manager binary from an APK; only augment an
  # existing Magisk/KernelSU installation when one is already present.
  if [ ! -d /data/adb/modules ] && [ ! -d /data/adb/magisk ] && [ ! -d /data/adb/ksu ]; then
    ui_print "[-] No existing Magisk/KernelSU module store found; modules NOT installed";
    return 0;
  fi;

  ui_print " ";
  ui_print " Installing kernel modules...";

  # TWRP leaves /data unmounted when it cannot decrypt it. mkdir -p would
  # then silently succeed on the recovery ramdisk, every file copied below
  # would vanish on reboot, and the flash would still look successful.
  # Verify /data is a real mounted filesystem before writing anything.
  if ! mount | grep -q ' /data '; then
    mount /data 2>/dev/null;
  fi;
  if ! mount | grep -q ' /data '; then
    ui_print "[-] /data is not mounted - modules NOT installed";
    ui_print "[-] In TWRP: Settings > Decrypt Data, then reflash this zip";
    return 0;
  fi;

  # KernelSU keeps modules on its own image; mount it writable so the
  # files land in the real module store instead of a lost /data/adb.
  local umountksu="";
  if [ -d /data/adb/ksu ]; then
    [ -f /data/adb/ksu/modules.img ] && cp -f /data/adb/ksu/modules.img /data/adb/ksu/modules_update.img;
    if [ ! -f /data/adb/ksu/modules_update.img ]; then
      /system/bin/make_ext4fs -b 1024 -l 256M /data/adb/ksu/modules_update.img 2>/dev/null \
        || /system/bin/mke2fs -b 1024 -t ext4 /data/adb/ksu/modules_update.img 256M 2>/dev/null;
    fi
    if [ -f /data/adb/ksu/modules_update.img ]; then
      mkdir -p /data/adb/modules_update 2>/dev/null;
      mount -t ext4 -o rw /data/adb/ksu/modules_update.img /data/adb/modules_update 2>/dev/null \
        && umountksu=1;
      [ "$umountksu" ] && moddir=/data/adb/modules_update/ak3-helper;
      touch /data/adb/ksu/update 2>/dev/null;
    fi;
  fi;

  # Stage and validate the module before replacing any working copy.
  # Keep the stage/backup beside moddir so renames stay on one filesystem.
  local stagedir="${moddir}.tmp";
  local backupdir="${moddir}.old";
  local expected_modules actual_modules;
  rm -rf "$stagedir" 2>/dev/null;
  if [ ! -e "$moddir" ] && [ -e "$backupdir" ]; then
    mv "$backupdir" "$moddir" 2>/dev/null || {
      ui_print "[-] Could not restore the previous module install";
      [ "$umountksu" ] && umount /data/adb/modules_update 2>/dev/null;
      return 1;
    };
  elif [ -e "$moddir" ] && [ -e "$backupdir" ]; then
    rm -rf "$backupdir" 2>/dev/null;
  fi;
  mkdir -p "$stagedir" 2>/dev/null || {
    ui_print "[-] Could not create a staging directory for kernel modules";
    [ "$umountksu" ] && umount /data/adb/modules_update 2>/dev/null;
    return 1;
  };

  # Copy the helper module tree. -L because the payload must be real
  # files: a symlink would break once the update image is unmounted.
  if ! cp -rfL "$AKHOME/modules/." "$stagedir/" 2>/dev/null; then
    ui_print "[-] Could not copy kernel modules; existing install was kept";
    rm -rf "$stagedir" 2>/dev/null;
    [ "$umountksu" ] && umount /data/adb/modules_update 2>/dev/null;
    return 1;
  fi;

  expected_modules="$(find "$AKHOME/modules" -name '*.ko' 2>/dev/null | wc -l)";
  actual_modules="$(find "$stagedir" -name '*.ko' 2>/dev/null | wc -l)";
  if [ "$actual_modules" -ne "$expected_modules" ] || [ ! -f "$stagedir/post-fs-data.sh" ] || [ ! -f "$stagedir/module.prop" ]; then
    ui_print "[-] Staged kernel modules are incomplete; existing install was kept";
    rm -rf "$stagedir" 2>/dev/null;
    [ "$umountksu" ] && umount /data/adb/modules_update 2>/dev/null;
    return 1;
  fi;

  chmod 755 "$stagedir/post-fs-data.sh" 2>/dev/null || {
    ui_print "[-] Could not set module hook permissions; existing install was kept";
    rm -rf "$stagedir" 2>/dev/null;
    [ "$umountksu" ] && umount /data/adb/modules_update 2>/dev/null;
    return 1;
  };
  touch "$stagedir/update" 2>/dev/null || {
    ui_print "[-] Could not mark the module for update; existing install was kept";
    rm -rf "$stagedir" 2>/dev/null;
    [ "$umountksu" ] && umount /data/adb/modules_update 2>/dev/null;
    return 1;
  };

  if [ -e "$moddir" ] && ! mv "$moddir" "$backupdir" 2>/dev/null; then
    ui_print "[-] Could not preserve the existing module install";
    rm -rf "$stagedir" 2>/dev/null;
    [ "$umountksu" ] && umount /data/adb/modules_update 2>/dev/null;
    return 1;
  fi;
  if ! mv "$stagedir" "$moddir" 2>/dev/null; then
    ui_print "[-] Could not activate staged modules; restoring the previous install";
    [ -e "$backupdir" ] && mv "$backupdir" "$moddir" 2>/dev/null;
    rm -rf "$stagedir" 2>/dev/null;
    [ "$umountksu" ] && umount /data/adb/modules_update 2>/dev/null;
    return 1;
  fi;
  rm -rf "$backupdir" 2>/dev/null;

  ui_print "    $(find "$moddir" -name '*.ko' 2>/dev/null | wc -l) modules -> $moddir";
  ui_print "    Magisk > Modules will show: $(grep '^name=' "$moddir/module.prop" 2>/dev/null | cut -d= -f2-)";
  ui_print "    (activates after the next reboot)";

  [ "$umountksu" ] && umount /data/adb/modules_update 2>/dev/null;
  return 0;
}

## AnyKernel install
ui_print " ";
ui_print "==========================================";
ui_print "    Kali NetHunter Kernel for Galaxy A70  ";
ui_print "    Model: SM-A705FN / a70q / SM6150      ";
ui_print "==========================================";
ui_print " ";

# Sanity-check that BLOCK resolved to a real node; otherwise AK3 would abort
# with "Unable to determine partition".
if [ ! -e "$BLOCK" ]; then
  ui_print "[-] Could not locate the boot partition automatically.";
  ui_print "[-] Please report: ls -l /dev/block/by-name/ | grep boot";
  abort;
fi

# Kernel-only install via the split path (no ramdisk changes in this zip):
# split_boot dumps and unpacks the original boot.img; flash_boot then
# repacks it with the new kernel while retaining the original ramdisk and
# boot header.  This order is mandatory with current AK3.
#
# The A70 defconfig enables CONFIG_BUILD_ARM64_APPENDED_DTB_IMAGE and names
# the output Image.gz-dtb.  Keep that filename in the ZIP: AK3 uses the
# *-dtb suffix to replace the old kernel_dtb with the appended DTB.  Do not
# rename it to Image.gz, which would silently discard the new DTB.
split_boot;
flash_boot;

install_modules || abort;

ui_print " ";
ui_print "[-] Flashing finished successfully!";
ui_print "[-] Reboot and enjoy Kali NetHunter on A70!";
