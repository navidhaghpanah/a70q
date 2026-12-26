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
AK3_WORK_DIR="$(mktemp -d -t ak3_a705fn_XXXXXX)"
ZIP_NAME="NetHunter-Kernel-A705FN-$(date +'%Y%m%d_%H%M').zip"
ZIP_PATH="${OUTPUT_ZIP_DIR}/${ZIP_NAME}"
cleanup() { rm -rf "${AK3_WORK_DIR}"; }
trap cleanup EXIT

echo "[-] Fetching AnyKernel3 template"
git clone --depth=1 https://github.com/osm0sis/AnyKernel3.git "${AK3_WORK_DIR}" >/dev/null 2>&1
cp "${AK3_TEMPLATE_DIR}/anykernel.sh" "${AK3_WORK_DIR}/anykernel.sh"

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

KVER="$(strings "${IMAGE}" 2>/dev/null | grep -m1 -E '^Linux version [0-9]' || true)"
if [ -z "${KVER}" ] && [[ "${IMAGE_NAME}" == *gz* ]]; then
    KVER="$(gzip -dc "${IMAGE}" 2>/dev/null | strings 2>/dev/null | grep -m1 -E '^Linux version [0-9]' || true)"
fi
if [ -n "${KVER}" ]; then
    echo "[+] Kernel version: ${KVER}"
else
    echo "[!] Could not read Linux version; helper module will self-remove if shipped" >&2
fi

# Most critical A70 drivers are built in.  Package modules only when the
# build actually produced them; an empty modules/ directory is not useful.
MODULE_ROOT="${OUT_DIR}/modules_install/lib/modules"
PACKAGE_MODULES="${PACKAGE_MODULES:-auto}"
HAS_MODULES=false
if [ "${PACKAGE_MODULES}" != "0" ] && [ -d "${MODULE_ROOT}" ] && \
   find "${MODULE_ROOT}" -name '*.ko' -print -quit 2>/dev/null | grep -q .; then
    HAS_MODULES=true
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

    cat > "${AK3_WORK_DIR}/modules/module.prop" <<EOF
id=ak3-helper
name=NHaghbayan NetHunter Kernel Modules (A70)
version=${KVER#Linux version }
versionCode=1
author=NHaghbayan
description=External Wi-Fi/BT/Ethernet drivers for Kali NetHunter on SM-A705FN - by NHaghbayan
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

echo "[+] Flashable ZIP: ${ZIP_PATH}"
