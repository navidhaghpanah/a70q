#!/usr/bin/env bash
# Fail early instead of silently building an A32 or unpatched kernel for A70.
set -euo pipefail

KERNEL_DIR="${1:-$(pwd)/kernel}"
DEFCONFIG_NAME="${2:-a70q_nethunter_v8_defconfig}"
DEFCONFIG="${KERNEL_DIR}/arch/arm64/configs/${DEFCONFIG_NAME}"

if [ ! -d "${KERNEL_DIR}" ]; then
    echo "[!] Kernel directory does not exist: ${KERNEL_DIR}" >&2
    exit 1
fi
if [ ! -f "${DEFCONFIG}" ]; then
    echo "[!] Missing A70 defconfig: ${DEFCONFIG}" >&2
    exit 1
fi

require_marker() {
    local file="$1"
    local marker="$2"
    if ! grep -q -- "${marker}" "${KERNEL_DIR}/${file}" 2>/dev/null; then
        echo "[!] Missing NetHunter marker '${marker}' in ${file}" >&2
        exit 1
    fi
}

require_config() {
    local symbol="$1"
    if ! grep -Eq "^CONFIG_${symbol}=[ym]" "${DEFCONFIG}"; then
        echo "[!] CONFIG_${symbol} is not enabled in ${DEFCONFIG}" >&2
        exit 1
    fi
}

# These markers are present in the reviewed A70 upstream tree.  In
# particular, do not apply the A32/MTK patch set to this Qualcomm tree.
require_marker net/mac80211/tx.c IEEE80211_TX_CTL_INJECTED
require_marker drivers/net/wireless/ath/ath9k/htc_hst.c ath9k_htc_hst_connect_service
require_marker drivers/bluetooth/btusb.c '0x2357, 0x0604'

# The los20 profile's defconfig already enables every NetHunter driver.
# The los22.2 profile's stock a70q_defconfig deliberately leaves mac80211
# and the USB adapters off (internal Wi-Fi is QCA CLD fullmac); those are
# enabled by configs/nethunter.conf and enforced on the resolved .config
# by scripts/configure_kernel.sh instead.  Either way, fail early on a
# wrong source tree rather than after a long compile.
KERNEL_PROFILE="${KERNEL_PROFILE:-los20}"
case "${KERNEL_PROFILE}" in
    los20)
        for symbol in CFG80211 MAC80211 ATH9K_HTC CARL9170 RTL8187 RTL8192CU \
                      MT7601U RT2800USB ZD1211RW BT_RFCOMM BT_HCIBTUSB \
                      USB_CONFIGFS_F_HID TUN QCA_CLD_WLAN; do
            require_config "${symbol}"
        done
        ;;
    los22.2)
        for symbol in CFG80211 USB_CONFIGFS_F_HID TUN QCA_CLD_WLAN; do
            require_config "${symbol}"
        done
        ;;
    *)
        echo "[!] KERNEL_PROFILE must be los20 or los22.2 (got '${KERNEL_PROFILE}')" >&2
        exit 1
        ;;
esac

# The package format is part of the device contract, not a cosmetic detail.
if ! grep -q '^CONFIG_BUILD_ARM64_APPENDED_DTB_IMAGE=y' "${DEFCONFIG}" || \
   ! grep -q '^CONFIG_BUILD_ARM64_APPENDED_KERNEL_IMAGE_NAME="Image.gz-dtb"' "${DEFCONFIG}"; then
    echo "[!] Expected the A70 appended-DTB Image.gz-dtb configuration" >&2
    exit 1
fi

echo "[+] Verified A70 NetHunter source and required driver configuration"
echo "    Profile: ${KERNEL_PROFILE}"
echo "    Defconfig: ${DEFCONFIG}"
echo "    No A32 patches were applied."
