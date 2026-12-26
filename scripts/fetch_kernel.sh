#!/usr/bin/env bash
# Fetch the A70 NetHunter kernel tree without mixing it with the A32 tree.
set -euo pipefail

BASE_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
KERNEL_DIR="${1:-${KERNEL_DIR:-${BASE_DIR}/kernel}}"
KERNEL_REPO="${KERNEL_REPO:-https://github.com/Thullalong69/android_kernel_samsung_a70q.git}"
KERNEL_REF="${KERNEL_REF:-nethunter-v8.2}"
# Pin the reviewed v8.2 commit by default.  Set KERNEL_COMMIT='' to follow
# the branch tip instead (useful only when intentionally testing a new tree).
KERNEL_COMMIT="${KERNEL_COMMIT-ae245ee0a9705e0c0733ed3abd0c54bab2d972b0}"

if [ -f "${KERNEL_DIR}/Makefile" ]; then
    echo "[-] Kernel source already present: ${KERNEL_DIR}"
    exit 0
fi
if [ -e "${KERNEL_DIR}" ]; then
    echo "[!] ${KERNEL_DIR} exists but is not a kernel source tree" >&2
    exit 1
fi

mkdir -p "$(dirname "${KERNEL_DIR}")"
echo "[-] Cloning ${KERNEL_REPO} (${KERNEL_REF})"
git clone --depth=1 --branch "${KERNEL_REF}" "${KERNEL_REPO}" "${KERNEL_DIR}"

if [ -n "${KERNEL_COMMIT}" ]; then
    ACTUAL="$(git -C "${KERNEL_DIR}" rev-parse HEAD)"
    if [ "${ACTUAL}" != "${KERNEL_COMMIT}" ]; then
        echo "[-] Branch moved; fetching pinned commit ${KERNEL_COMMIT}"
        git -C "${KERNEL_DIR}" fetch --depth=1 origin "${KERNEL_COMMIT}"
        git -C "${KERNEL_DIR}" checkout --detach FETCH_HEAD
    fi
fi

if [ ! -f "${KERNEL_DIR}/arch/arm64/configs/a70q_nethunter_v8_defconfig" ]; then
    echo "[!] The fetched tree does not contain the A70 NetHunter defconfig" >&2
    exit 1
fi

echo "[+] Kernel source ready: $(git -C "${KERNEL_DIR}" rev-parse HEAD)"
