#!/usr/bin/env bash
# Package the A70 Image.gz-dtb and optional modules as an AnyKernel3 ZIP.
set -euo pipefail

KERNEL_DIR="${1:-$(pwd)/kernel}"
OUT_DIR="${2:-$(pwd)/out}"
OUTPUT_ZIP_DIR="${3:-$(pwd)/releases}"
KERNEL_DIR="$(cd "${KERNEL_DIR}" && pwd)"
OUT_DIR="$(cd "${OUT_DIR}" && pwd)"
mkdir -p "${OUTPUT_ZIP_DIR}"
OUTPUT_ZIP_DIR="$(cd "${OUTPUT_ZIP_DIR}" && pwd)"

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
AK3_TEMPLATE_DIR="${SCRIPT_DIR}/../anykernel3"
AK3_REPO="${AK3_REPO:-https://github.com/osm0sis/AnyKernel3.git}"
AK3_REF="${AK3_REF:-master}"
# Reviewed AK3 core: uppercase variables, split_boot/flash_boot and dtbo
# handling match the installer in this repository.
AK3_COMMIT="${AK3_COMMIT:-41f04bdb4ee30a44e429c2c1131d5e8bb32b15f1}"
AK3_WORK_DIR="$(mktemp -d -t ak3_a705fn_XXXXXX)"
TS="$(date +'%Y%m%d_%H%M')"
ZIP_NAME="NetHunter-Kernel-A705FN-${TS}.zip"
ZIP_PATH="${OUTPUT_ZIP_DIR}/${ZIP_NAME}"
MAGISK_ZIP_PATH="${OUTPUT_ZIP_DIR}/Magisk-Kernel-A705FN-${TS}.zip"
MAGISK_TEMPLATE_DIR="${SCRIPT_DIR}/../magisk-module"
MAGISK_STAGE_DIR=""
FW_STAGE_DIR=""
cleanup() {
    rm -rf "${AK3_WORK_DIR}"
    if [ -n "${MAGISK_STAGE_DIR:-}" ]; then
        rm -rf "${MAGISK_STAGE_DIR}"
    fi
    if [ -n "${FW_STAGE_DIR:-}" ]; then
        rm -rf "${FW_STAGE_DIR}"
    fi
    true
}
trap cleanup EXIT

echo "[-] Fetching AnyKernel3 template (${AK3_COMMIT:-${AK3_REF}})"
git clone --depth=1 --branch "${AK3_REF}" "${AK3_REPO}" "${AK3_WORK_DIR}" >/dev/null 2>&1
if [ -n "${AK3_COMMIT}" ]; then
    if ! git -C "${AK3_WORK_DIR}" cat-file -e "${AK3_COMMIT}^{commit}" 2>/dev/null; then
        git -C "${AK3_WORK_DIR}" fetch --depth=1 origin "${AK3_COMMIT}" >/dev/null 2>&1
    fi
    git -C "${AK3_WORK_DIR}" checkout --detach "${AK3_COMMIT}" >/dev/null 2>&1
fi
cp "${AK3_TEMPLATE_DIR}/anykernel.sh" "${AK3_WORK_DIR}/anykernel.sh"
# The committed template targets Android 13 (los20).  Stamp the staged copy
# with the profile's Android version so AnyKernel3 accepts the package on
# the intended ROM (15 for the los22.2 profile; see scripts/build.sh).
TARGET_ANDROID_VERSION="${TARGET_ANDROID_VERSION:-13}"
sed -i "s/^supported\.versions=.*/supported.versions=${TARGET_ANDROID_VERSION}/" \
    "${AK3_WORK_DIR}/anykernel.sh"
if ! grep -q "^supported.versions=${TARGET_ANDROID_VERSION}$" "${AK3_WORK_DIR}/anykernel.sh"; then
    echo "[!] Failed to stamp supported.versions=${TARGET_ANDROID_VERSION} into anykernel.sh" >&2
    exit 1
fi
echo "[+] Target Android version: ${TARGET_ANDROID_VERSION}"

# The A70 defconfig appends the DTB to the compressed kernel.  Preserve the
# exact output name: AK3 gives Image.gz precedence over Image.gz-dtb when
# both are present, and renaming would discard the appended DTB.
if [ -f "${OUT_DIR}/.config" ] && \
   grep -q '^CONFIG_BUILD_ARM64_APPENDED_DTB_IMAGE=y' "${OUT_DIR}/.config"; then
    IMAGE_NAME=Image.gz-dtb
elif [ -s "${OUT_DIR}/arch/arm64/boot/Image.gz-dtb" ]; then
    IMAGE_NAME=Image.gz-dtb
else
    IMAGE_NAME=Image.gz
fi
IMAGE="${OUT_DIR}/arch/arm64/boot/${IMAGE_NAME}"
if [ ! -s "${IMAGE}" ]; then
    echo "[!] Kernel image not found: ${IMAGE}" >&2
    exit 1
fi
cp "${IMAGE}" "${AK3_WORK_DIR}/${IMAGE_NAME}"
echo "[+] Kernel image: ${IMAGE_NAME}"

KVER=""
# vmlinux is the most reliable source for the full /proc/version string.
# Fall back to the image for prebuilt/synthetic outputs without vmlinux.
if [ -s "${OUT_DIR}/vmlinux" ]; then
    KVER="$(strings "${OUT_DIR}/vmlinux" 2>/dev/null | grep -m1 -E '^Linux version [0-9]' || true)"
fi
if [ -z "${KVER}" ]; then
    KVER="$(strings "${IMAGE}" 2>/dev/null | grep -m1 -E '^Linux version [0-9]' || true)"
fi
if [ -z "${KVER}" ] && [[ "${IMAGE_NAME}" == *gz* ]]; then
    KVER="$(gzip -dc "${IMAGE}" 2>/dev/null | strings 2>/dev/null | grep -m1 -E '^Linux version [0-9]' || true)"
fi
if [ -n "${KVER}" ]; then
    echo "[+] Kernel version: ${KVER}"
else
    echo "[!] Could not read Linux version; a module helper will not be shipped" >&2
fi

# Most critical A70 drivers are built in.  Package modules only when the
# build actually produced them; an empty modules/ directory is not useful.
MODULE_ROOT="${OUT_DIR}/modules_install/lib/modules"
PACKAGE_MODULES="${PACKAGE_MODULES:-auto}"
HAS_MODULES=false
if [ "${PACKAGE_MODULES}" != "0" ] && [ -d "${MODULE_ROOT}" ] && \
   find "${MODULE_ROOT}" -name '*.ko' -print -quit 2>/dev/null | grep -q .; then
    HAS_MODULES=true
    if ! find "${MODULE_ROOT}" -name modules.dep -print -quit 2>/dev/null | grep -q .; then
        echo "[!] Installed modules have no modules.dep; refusing an incomplete ZIP" >&2
        exit 1
    fi
    if [ -z "${KVER}" ]; then
        echo "[!] Could not determine the running kernel version for the module helper" >&2
        exit 1
    fi
    mkdir -p "${AK3_WORK_DIR}/modules/system/lib/modules"
    for release_path in "${MODULE_ROOT}"/*; do
        [ -d "${release_path}" ] || continue
        release_name="${release_path##*/}"
        # Preserve <kernel-release>/ for modprobe, but never copy the
        # build-host source/build symlinks into the flashable archive.
        (cd "${MODULE_ROOT}" && tar \
            --exclude="${release_name}/build" \
            --exclude="${release_name}/source" \
            -cf - "${release_name}") | \
            tar -C "${AK3_WORK_DIR}/modules/system/lib/modules" -xf -
    done
    find "${AK3_WORK_DIR}/modules" -type l -delete
    rm -f "${AK3_WORK_DIR}/modules/system/lib/modules/placeholder"

    # Keep the full Linux version in modules/version for the /proc/version
    # self-check, but use the conventional short kernel version in
    # module.prop (Magisk/AK3 display it as a module version).
    KERNEL_VERSION_SHORT="$(printf '%s\n' "${KVER}" | awk '{print $3}')"
    KERNEL_VERSION_TAG="$(printf '%s\n' "${KVER}" | grep -oE '#[0-9]+' | head -1 || true)"
    MODULE_VERSION="${KERNEL_VERSION_SHORT}"
    if [ -n "${KERNEL_VERSION_TAG}" ]; then
        MODULE_VERSION="${MODULE_VERSION} ${KERNEL_VERSION_TAG}"
    fi
    cat > "${AK3_WORK_DIR}/modules/module.prop" <<EOF
id=ak3-helper
name=NHaghbayan NetHunter Kernel Modules (A70)
version=${MODULE_VERSION}
versionCode=1
author=NHaghbayan
description=Additional kernel modules for Kali NetHunter on SM-A705FN - by NHaghbayan
EOF
    cat > "${AK3_WORK_DIR}/modules/post-fs-data.sh" <<'EOF'
#!/system/bin/sh
MODDIR=${0%/*}
# Never leave modules from a different kernel installed.
if [ ! -f "$MODDIR/version" ] || [ "$(cat /proc/version)" != "$(cat "$MODDIR/version")" ]; then
  rm -rf "$MODDIR"
  exit 0
fi
rm -f "$MODDIR/update"
EOF
    printf '%s\n' "${KVER}" > "${AK3_WORK_DIR}/modules/version"
    chmod 755 "${AK3_WORK_DIR}/modules/post-fs-data.sh"
    touch "${AK3_WORK_DIR}/modules/update"
    echo "[+] Staged $(find "${AK3_WORK_DIR}/modules" -name '*.ko' | wc -l) modules with depmod metadata"
else
    rm -rf "${AK3_WORK_DIR}/modules"
    if [ "${PACKAGE_MODULES}" = "1" ]; then
        echo "[!] PACKAGE_MODULES=1 but no installed .ko files were found" >&2
        exit 1
    fi
    echo "[-] No .ko payload; using the drivers built into Image.gz-dtb"
fi

cd "${AK3_WORK_DIR}"
ZIP_ENTRIES=(anykernel.sh "${IMAGE_NAME}" tools LICENSE META-INF)
if [ "${HAS_MODULES}" = true ]; then
    ZIP_ENTRIES+=(modules)
fi
for required in anykernel.sh "${IMAGE_NAME}" tools/ak3-core.sh LICENSE META-INF/com/google/android/update-binary; do
    if [ ! -e "${required}" ]; then
        echo "[!] AnyKernel3 template is missing ${required}" >&2
        exit 1
    fi
done
rm -f "${ZIP_PATH}"

create_zip() {
    if command -v zip >/dev/null 2>&1; then
        if zip -r9y "${ZIP_PATH}" "${ZIP_ENTRIES[@]}" \
            -x '.git/*' '*/.git/*' '*placeholder*' >/dev/null; then
            return 0
        fi
    fi
    # Python fallback also avoids following module build/source symlinks.
    python3 - "${ZIP_PATH}" "${ZIP_ENTRIES[@]}" <<'PY'
import os
import sys
import zipfile

out = sys.argv[1]
entries = sys.argv[2:]
with zipfile.ZipFile(out, "w", zipfile.ZIP_DEFLATED, compresslevel=9) as zf:
    for entry in entries:
        if os.path.isfile(entry):
            zf.write(entry, entry)
            continue
        if not os.path.isdir(entry):
            continue
        for root, dirs, files in os.walk(entry):
            dirs[:] = sorted(
                d for d in dirs
                if not os.path.islink(os.path.join(root, d))
                and d != ".git"
            )
            for name in sorted(files):
                path = os.path.join(root, name)
                if (os.path.islink(path) or name == ".git"
                        or "placeholder" in name):
                    continue
                zf.write(path, os.path.relpath(path, "."))
PY
}

if ! create_zip; then
    echo "[!] Error creating ${ZIP_NAME}" >&2
    rm -f "${ZIP_PATH}"
    exit 1
fi

python3 - "${ZIP_PATH}" "${IMAGE_NAME}" <<'PY'
import sys
import zipfile

path, image = sys.argv[1:]
with zipfile.ZipFile(path) as zf:
    bad = zf.testzip()
    if bad:
        raise SystemExit("corrupt ZIP entry: " + bad)
    names = set(zf.namelist())
    required = {"anykernel.sh", image, "tools/ak3-core.sh", "LICENSE"}
    missing = required - names
    if missing:
        raise SystemExit("missing ZIP entries: " + ", ".join(sorted(missing)))
    modules = sum(name.endswith(".ko") for name in names)
    print("[+] Verified ZIP: %s, %d .ko files, %d bytes" %
          (image, modules, __import__("os").path.getsize(path)))
PY

# Also package the same kernel image as a Magisk module, so it can be
# flashed from Android (Magisk app) without booting recovery: the module
# repacks the current (Magisk-patched) boot image with magiskboot and
# replaces only its kernel, preserving the Magisk patch.  The workflow
# uploads releases/*.zip, so this file ships next to the AnyKernel3 ZIP.
echo "[-] Packaging Magisk module ZIP"
AK3_ZIP_PATH="${ZIP_PATH}"
MAGISK_STAGE_DIR="$(mktemp -d -t magisk_a705fn_XXXXXX)"
cp -r "${MAGISK_TEMPLATE_DIR}/." "${MAGISK_STAGE_DIR}/"
cp "${IMAGE}" "${MAGISK_STAGE_DIR}/Image.gz-dtb"
chmod 755 "${MAGISK_STAGE_DIR}/customize.sh" \
    "${MAGISK_STAGE_DIR}/META-INF/com/google/android/update-binary"
bash -n "${MAGISK_STAGE_DIR}/customize.sh"
MAGISK_VERSION="$(date +'%Y%m%d.%H%M')"
MAGISK_VERSIONCODE="$(date +%s)"
sed -i "s/^version=.*/version=${MAGISK_VERSION}/; s/^versionCode=.*/versionCode=${MAGISK_VERSIONCODE}/" \
    "${MAGISK_STAGE_DIR}/module.prop"
grep -q "^version=${MAGISK_VERSION}$" "${MAGISK_STAGE_DIR}/module.prop"
grep -q "^versionCode=${MAGISK_VERSIONCODE}$" "${MAGISK_STAGE_DIR}/module.prop"
ZIP_PATH="${MAGISK_ZIP_PATH}"
ZIP_ENTRIES=(module.prop customize.sh Image.gz-dtb META-INF skip_mount)
cd "${MAGISK_STAGE_DIR}"
rm -f "${ZIP_PATH}"
if ! create_zip; then
    echo "[!] Error creating Magisk module ZIP" >&2
    rm -f "${ZIP_PATH}"
    exit 1
fi
python3 - "${ZIP_PATH}" <<'PY'
import sys
import zipfile

path = sys.argv[1]
with zipfile.ZipFile(path) as zf:
    bad = zf.testzip()
    if bad:
        raise SystemExit("corrupt ZIP entry: " + bad)
    names = set(zf.namelist())
    required = {
        "module.prop",
        "customize.sh",
        "Image.gz-dtb",
        "META-INF/com/google/android/update-binary",
        "META-INF/com/google/android/updater-script",
        "skip_mount",
    }
    missing = required - names
    if missing:
        raise SystemExit("missing ZIP entries: " + ", ".join(sorted(missing)))
    print("[+] Verified Magisk module ZIP: %d bytes" %
          __import__("os").path.getsize(path))
PY
echo "[+] Magisk module ZIP: ${MAGISK_ZIP_PATH}"

# Also package the RTL8188EU firmware as a standalone Magisk overlay
# module: the staging r8188eu driver request_firmware()s
# rtlwifi/rtl8188eufw.bin at probe time and stock LOS vendor firmware
# does not ship it (probe created wlan1 but failed to load firmware,
# leaving a dead interface).  Overlaying the file fixes the probe.
echo "[-] Packaging RTL8188EU firmware module ZIP"
FW_STAGE_DIR="$(mktemp -d -t fw_a705fn_XXXXXX)"
cp -r "${SCRIPT_DIR}/../magisk-rtl8188eu-firmware/." "${FW_STAGE_DIR}/"
cd "${FW_STAGE_DIR}"
FW_ZIP_PATH="${OUTPUT_ZIP_DIR}/Magisk-RTL8188EU-Firmware-A705FN-${TS}.zip"
ZIP_PATH="${FW_ZIP_PATH}"
ZIP_ENTRIES=(module.prop vendor system META-INF)
rm -f "${ZIP_PATH}"
if ! create_zip; then
    echo "[!] Error creating RTL8188EU firmware module ZIP" >&2
    rm -f "${ZIP_PATH}"
    exit 1
fi
python3 - "${ZIP_PATH}" <<'PY'
import sys
import zipfile

path = sys.argv[1]
with zipfile.ZipFile(path) as zf:
    bad = zf.testzip()
    if bad:
        raise SystemExit("corrupt ZIP entry: " + bad)
    names = set(zf.namelist())
    required = {
        "module.prop",
        "vendor/firmware/rtlwifi/rtl8188eufw.bin",
        "system/vendor/firmware/rtlwifi/rtl8188eufw.bin",
        "META-INF/com/google/android/update-binary",
        "META-INF/com/google/android/updater-script",
    }
    missing = required - names
    if missing:
        raise SystemExit("missing ZIP entries: " + ", ".join(sorted(missing)))
    print("[+] Verified RTL8188EU firmware module ZIP: %d bytes" %
          __import__("os").path.getsize(path))
PY
echo "[+] RTL8188EU firmware module ZIP: ${FW_ZIP_PATH}"

echo "[+] Flashable ZIP: ${AK3_ZIP_PATH}"
