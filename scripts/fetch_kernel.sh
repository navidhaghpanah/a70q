#!/usr/bin/env bash
# Fetch the A70 NetHunter kernel tree without mixing it with the A32 tree.
set -euo pipefail

BASE_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
KERNEL_DIR="${1:-${KERNEL_DIR:-${BASE_DIR}/kernel}}"
# Two build profiles share this script; explicit KERNEL_REPO/KERNEL_REF/
# KERNEL_COMMIT/DEFCONFIG_NAME environment values always win over the
# profile defaults.  NOTE: an existing checkout in KERNEL_DIR is reused
# as-is, so remove it when switching profiles.
#   los20    Thullalong69 NetHunter v8.2 tree (default, unchanged behaviour)
#   los22.2  a70q-lineage sm6150 lineage-22.2 tree + NetHunter patches ported
#            by scripts/apply_nethunter_patches.sh at build time
KERNEL_PROFILE="${KERNEL_PROFILE:-los20}"
case "${KERNEL_PROFILE}" in
    los20)
        PROFILE_REPO="https://github.com/Thullalong69/android_kernel_samsung_a70q.git"
        PROFILE_REF="nethunter-v8.2"
        PROFILE_COMMIT="ae245ee0a9705e0c0733ed3abd0c54bab2d972b0"
        PROFILE_DEFCONFIG="a70q_nethunter_v8_defconfig"
        ;;
    los22.2)
        PROFILE_REPO="https://github.com/a70q-lineage/android_kernel_samsung_sm6150.git"
        PROFILE_REF="lineage-22.2"
        PROFILE_COMMIT="f6d944f09fc97381d3f70511cf6887bdad25078e"
        PROFILE_DEFCONFIG="a70q_defconfig"
        ;;
    *)
        echo "[!] KERNEL_PROFILE must be los20 or los22.2 (got '${KERNEL_PROFILE}')" >&2
        exit 1
        ;;
esac
KERNEL_REPO="${KERNEL_REPO:-${PROFILE_REPO}}"
KERNEL_REF="${KERNEL_REF:-${PROFILE_REF}}"
# Pin the reviewed commit by default.  Set KERNEL_COMMIT='' to follow
# the branch tip instead (useful only when intentionally testing a new tree).
KERNEL_COMMIT="${KERNEL_COMMIT-${PROFILE_COMMIT}}"
DEFCONFIG_NAME="${DEFCONFIG_NAME:-${PROFILE_DEFCONFIG}}"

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

if [ ! -f "${KERNEL_DIR}/arch/arm64/configs/${DEFCONFIG_NAME}" ]; then
    echo "[!] The fetched tree does not contain the expected defconfig: ${DEFCONFIG_NAME}" >&2
    exit 1
fi

echo "[+] Kernel source ready: $(git -C "${KERNEL_DIR}" rev-parse HEAD)"
