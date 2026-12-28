# Flashes the bundled kernel image into the boot partition from Android.
# The current boot image (already Magisk-patched) is unpacked with
# magiskboot, only its kernel is replaced, and the image is repacked —
# so the existing Magisk patch in the ramdisk is preserved and root
# survives the reboot.  The previous boot image is backed up to
# /data/local/tmp for rollback via recovery/fastboot.

ui_print "- A70 SIP/NetHunter kernel (Magisk install)"
ui_print "  Replacing kernel in boot partition..."

DEVICE=$(getprop ro.product.device 2>/dev/null)
case "$DEVICE" in
  a70q) ;;
  *) abort "! Unsupported device: '${DEVICE:-unknown}' (expected a70q)" ;;
esac

BOOTDEV=$(find_block boot 2>/dev/null)
if [ -z "$BOOTDEV" ] || [ ! -b "$BOOTDEV" ]; then
  BOOTDEV=""
  for p in /dev/block/bootdevice/by-name/boot /dev/block/by-name/boot; do
    if [ -b "$p" ]; then BOOTDEV=$p; break; fi
  done
fi
if [ -z "$BOOTDEV" ] || [ ! -b "$BOOTDEV" ]; then
  abort "! boot partition not found"
fi
ui_print "  Boot partition: $BOOTDEV"

MB=""
for p in "$MAGISKBIN/magiskboot" /data/adb/magisk/magiskboot; do
  if [ -x "$p" ]; then MB=$p; break; fi
done
if [ -z "$MB" ]; then MB=$(command -v magiskboot 2>/dev/null); fi
if [ -z "$MB" ] || [ ! -x "$MB" ]; then
  abort "! magiskboot not found (install/update Magisk first)"
fi

IMG="$MODPATH/Image.gz-dtb"
if [ ! -s "$IMG" ]; then
  abort "! kernel image missing in module"
fi

WORK="$MODPATH/work"
mkdir -p "$WORK" || abort "! cannot create work directory"
cd "$WORK" || abort "! cannot enter work directory"

BKUP="/data/local/tmp/a70-boot-backup-$(date +%Y%m%d_%H%M%S 2>/dev/null || echo prev).img"
dd if="$BOOTDEV" of=boot.img bs=4096 2>/dev/null || abort "! reading boot partition failed"
cp boot.img "$BKUP" 2>/dev/null || ui_print "  ! warning: could not save backup image"
ui_print "  Previous boot image backed up: $BKUP"

"$MB" unpack boot.img >/dev/null 2>&1 || abort "! magiskboot unpack failed"
if [ ! -f kernel ]; then
  abort "! no kernel found in current boot image"
fi

cp "$IMG" kernel || abort "! cannot stage new kernel image"
"$MB" repack boot.img new-boot.img >/dev/null 2>&1 || abort "! magiskboot repack failed"
if [ ! -s new-boot.img ]; then
  abort "! repacked boot image is empty"
fi

NEW_SIZE=$(wc -c < new-boot.img)
PART_SIZE=$(blockdev --getsize64 "$BOOTDEV" 2>/dev/null)
if [ -n "$PART_SIZE" ] && [ "$NEW_SIZE" -gt "$PART_SIZE" ] 2>/dev/null; then
  abort "! new boot image ($NEW_SIZE) larger than boot partition ($PART_SIZE)"
fi

ui_print "  Writing new boot image ($NEW_SIZE bytes)..."
dd if=new-boot.img of="$BOOTDEV" bs=4096 2>/dev/null || abort "! writing boot partition failed"
sync

cd / 2>/dev/null
rm -rf "$WORK" "$IMG"

ui_print "- Done. Reboot to use the new kernel (Magisk stays installed)."
ui_print "  Rollback backup: $BKUP"
