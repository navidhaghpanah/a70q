#!/usr/bin/env bash
# Generate a real .config from the upstream A70 NetHunter defconfig.
set -euo pipefail

KERNEL_DIR="${1:-$(pwd)/kernel}"
DEFCONFIG_NAME="${2:-a70q_nethunter_v8_defconfig}"
OUT_DIR="${3:-$(pwd)/out}"
KERNEL_DIR="$(cd "${KERNEL_DIR}" && pwd)"
mkdir -p "${OUT_DIR}"
OUT_DIR="$(cd "${OUT_DIR}" && pwd)"
DEFCONFIG="${KERNEL_DIR}/arch/arm64/configs/${DEFCONFIG_NAME}"

if [ ! -f "${DEFCONFIG}" ]; then
    echo "[!] Defconfig not found: ${DEFCONFIG}" >&2
    exit 1
fi

echo "[-] Configuring ${DEFCONFIG_NAME} in ${OUT_DIR}"
make -C "${KERNEL_DIR}" O="${OUT_DIR}" ARCH=arm64 "${DEFCONFIG_NAME}"
make -C "${KERNEL_DIR}" O="${OUT_DIR}" ARCH=arm64 olddefconfig

CONFIG_FILE="${OUT_DIR}/.config"
if [ ! -f "${CONFIG_FILE}" ]; then
    echo "[!] kernel did not produce ${CONFIG_FILE}" >&2
    exit 1
fi

for symbol in CFG80211 MAC80211 ATH9K_HTC BT_RFCOMM USB_CONFIGFS_F_HID TUN; do
    if ! grep -Eq "^CONFIG_${symbol}=[ym]" "${CONFIG_FILE}"; then
        echo "[!] CONFIG_${symbol} was dropped while resolving Kconfig" >&2
        exit 1
    fi
done

if ! grep -q '^CONFIG_BUILD_ARM64_APPENDED_DTB_IMAGE=y' "${CONFIG_FILE}"; then
    echo "[!] Appended-DTB support was dropped; refusing to package the wrong image" >&2
    exit 1
fi

echo "[+] Configuration ready: ${CONFIG_FILE}"
echo "    Kernel image: Image.gz-dtb"
