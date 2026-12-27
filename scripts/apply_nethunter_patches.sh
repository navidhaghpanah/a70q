#!/usr/bin/env bash
# Port the NetHunter patches from the pinned Thullalong69 tree into the
# LineageOS 22.2 sm6150 tree (KERNEL_PROFILE=los22.2).
#
# The 22.2 tree already contains most of the Lineage changes; the NetHunter
# delta is small and was verified file-by-file against the pinned sources:
#   - net/mac80211/tx.c      frame-injection handling (NO_ACK, QoS in monitor)
#   - net/mac80211/cfg.c     always allow monitor channel change
#   - net/wireless/chan.c    always allow monitor channel change
#   - ath9k HTC staging      htc_* -> ath9k_htc_hst_* renames (6 files)
#   - drivers/bluetooth/btusb.c  TP-Link 0x2357:0x0604 USB ID
#   - rtl8187 dev.c          don't set MOREFRAG in monitor mode
#   - rtl8xxxu/              newer aircrack-ng driver with RTL8188EU support
#   - rtl8812au/             out-of-tree 88XXAU USB Wi-Fi driver (+ Kconfig hooks)
# For every copied file the pre-existing diff between the two pinned trees
# is exactly these patches, so whole-file copies are safe and idempotent.
# The NetHunter sources are fetched at build time (like the kernel and
# toolchains); no driver code is committed to this repository.
set -euo pipefail

BASE_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
KERNEL_DIR="${1:-${KERNEL_DIR:-${BASE_DIR}/kernel}}"
NH_REPO="${NH_REPO:-https://github.com/Thullalong69/android_kernel_samsung_a70q.git}"
NH_REF="${NH_REF:-nethunter-v8.2}"
# Same pinned commit as the los20 profile (see scripts/fetch_kernel.sh).
NH_COMMIT="${NH_COMMIT-ae245ee0a9705e0c0733ed3abd0c54bab2d972b0}"
NH_DIR="${NH_REF_DIR:-${BASE_DIR}/kernel-nethunter-ref}"
KERNEL_DIR="$(cd "${KERNEL_DIR}" && pwd)"

if [ ! -f "${KERNEL_DIR}/Makefile" ]; then
    echo "[!] Kernel source not found in ${KERNEL_DIR}" >&2
    exit 1
fi

# Fetch (or update) the reference NetHunter tree.
if [ ! -f "${NH_DIR}/Makefile" ]; then
    if [ -e "${NH_DIR}" ]; then
        echo "[!] ${NH_DIR} exists but is not a kernel source tree" >&2
        exit 1
    fi
    mkdir -p "$(dirname "${NH_DIR}")"
    echo "[-] Cloning NetHunter reference tree ${NH_REPO} (${NH_REF})"
    git clone --depth=1 --branch "${NH_REF}" "${NH_REPO}" "${NH_DIR}"
fi
NH_DIR="$(cd "${NH_DIR}" && pwd)"
if [ -n "${NH_COMMIT}" ]; then
    ACTUAL_NH="$(git -C "${NH_DIR}" rev-parse HEAD)"
    if [ "${ACTUAL_NH}" != "${NH_COMMIT}" ]; then
        echo "[-] NetHunter reference tree at ${ACTUAL_NH}; fetching pinned ${NH_COMMIT}"
        git -C "${NH_DIR}" fetch --depth=1 origin "${NH_COMMIT}"
        git -C "${NH_DIR}" checkout --detach FETCH_HEAD
    fi
fi

# Whole files whose only difference from the 22.2 tree is the NetHunter patch.
PATCH_FILES=(
    net/mac80211/tx.c
    net/mac80211/cfg.c
    net/wireless/chan.c
    drivers/bluetooth/btusb.c
    drivers/net/wireless/ath/ath9k/htc_hst.c
    drivers/net/wireless/ath/ath9k/htc_hst.h
    drivers/net/wireless/ath/ath9k/htc_drv_init.c
    drivers/net/wireless/ath/ath9k/htc_drv_main.c
    drivers/net/wireless/ath/ath9k/htc_drv_txrx.c
    drivers/net/wireless/ath/ath9k/wmi.c
    drivers/net/wireless/realtek/rtl818x/rtl8187/dev.c
    drivers/net/wireless/realtek/Kconfig
    drivers/net/wireless/realtek/Makefile
)

# Fail loudly if the reference tree is not the expected NetHunter tree.
require_nh_marker() {
    local file="$1"
    local marker="$2"
    if ! grep -q -- "${marker}" "${NH_DIR}/${file}" 2>/dev/null; then
        echo "[!] NetHunter marker '${marker}' not found in reference ${file}" >&2
        echo "    The pinned NetHunter tree may have changed; refusing to port unknown sources." >&2
        exit 1
    fi
}
require_nh_marker net/mac80211/tx.c IEEE80211_TX_CTL_INJECTED
require_nh_marker drivers/bluetooth/btusb.c '0x2357, 0x0604'
require_nh_marker drivers/net/wireless/ath/ath9k/htc_hst.c ath9k_htc_hst_connect_service
require_nh_marker drivers/net/wireless/ath/ath9k/htc_hst.h ath9k_htc_hst_connect_service

for file in "${PATCH_FILES[@]}"; do
    if [ ! -f "${NH_DIR}/${file}" ]; then
        echo "[!] Reference file missing: ${NH_DIR}/${file}" >&2
        exit 1
    fi
    if [ ! -f "${KERNEL_DIR}/${file}" ]; then
        echo "[!] Target file missing in 22.2 tree: ${KERNEL_DIR}/${file}" >&2
        exit 1
    fi
    mkdir -p "${KERNEL_DIR}/$(dirname "${file}")"
    cp "${NH_DIR}/${file}" "${KERNEL_DIR}/${file}"
done
echo "[-] Ported ${#PATCH_FILES[@]} NetHunter-patched files"

# Self-contained drivers: replace the whole directories.  rtl8xxxu in the
# reference tree is the newer aircrack-ng version with RTL8188EU support;
# rtl8812au only exists in the reference tree.
for dir in rtl8xxxu rtl8812au; do
    SRC_DIR="${NH_DIR}/drivers/net/wireless/realtek/${dir}"
    DST_DIR="${KERNEL_DIR}/drivers/net/wireless/realtek/${dir}"
    if [ ! -d "${SRC_DIR}" ]; then
        echo "[!] Reference driver directory missing: ${SRC_DIR}" >&2
        exit 1
    fi
    rm -rf "${DST_DIR}"
    cp -r "${SRC_DIR}" "${DST_DIR}"
    echo "[-] Ported drivers/net/wireless/realtek/${dir}/ ($(find "${DST_DIR}" -name '*.c' | wc -l) C files)"
done

# Confirm the patches actually landed in the target tree.
require_target_marker() {
    local file="$1"
    local marker="$2"
    if ! grep -q -- "${marker}" "${KERNEL_DIR}/${file}" 2>/dev/null; then
        echo "[!] NetHunter marker '${marker}' missing in target ${file} after porting" >&2
        exit 1
    fi
}
require_target_marker net/mac80211/tx.c IEEE80211_TX_CTL_INJECTED
require_target_marker drivers/bluetooth/btusb.c '0x2357, 0x0604'
require_target_marker drivers/net/wireless/ath/ath9k/htc_hst.c ath9k_htc_hst_connect_service
if [ ! -f "${KERNEL_DIR}/drivers/net/wireless/realtek/rtl8xxxu/rtl8xxxu_8188e.c" ]; then
    echo "[!] RTL8188EU support file missing after porting rtl8xxxu" >&2
    exit 1
fi
if [ ! -f "${KERNEL_DIR}/drivers/net/wireless/realtek/rtl8812au/Kconfig" ]; then
    echo "[!] rtl8812au driver missing after porting" >&2
    exit 1
fi

echo "[+] NetHunter patches ported into ${KERNEL_DIR} ($(git -C "${KERNEL_DIR}" rev-parse HEAD 2>/dev/null || echo unknown commit))"
