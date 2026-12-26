#!/usr/bin/env bash
# Build the Samsung Galaxy A70 (SM-A705FN/a70q) NetHunter kernel and ZIP.
set -euo pipefail

BASE_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
KERNEL_DIR="${KERNEL_DIR:-${BASE_DIR}/kernel}"
OUT_DIR="${OUT_DIR:-${BASE_DIR}/out}"
RELEASE_DIR="${RELEASE_DIR:-${BASE_DIR}/releases}"
DEFCONFIG_NAME="${DEFCONFIG_NAME:-a70q_nethunter_v8_defconfig}"
JOBS="${JOBS:-4}"
CLANG_ROOT="${BASE_DIR}/toolchains/clang"
CLANG_SUBDIR="${CLANG_SUBDIR:-clang-r450784d}"
CLANG_DIR="${CLANG_ROOT}/${CLANG_SUBDIR}"

if [ ! -f "${KERNEL_DIR}/Makefile" ]; then
    bash "${BASE_DIR}/scripts/fetch_kernel.sh" "${KERNEL_DIR}"
fi
KERNEL_DIR="$(cd "${KERNEL_DIR}" && pwd)"
mkdir -p "${OUT_DIR}" "${RELEASE_DIR}"
OUT_DIR="$(cd "${OUT_DIR}" && pwd)"
RELEASE_DIR="$(cd "${RELEASE_DIR}" && pwd)"

if [ ! -x "${CLANG_DIR}/bin/clang" ] || \
   ! command -v aarch64-linux-gnu-gcc >/dev/null 2>&1 || \
   ! command -v arm-linux-gnueabi-gcc >/dev/null 2>&1; then
    bash "${BASE_DIR}/scripts/setup_environment.sh"
fi

export PATH="${CLANG_DIR}/bin:${PATH}"
export ARCH=arm64
export CC=clang
export HOSTCC=gcc
export LD=ld.lld
export CROSS_COMPILE=aarch64-linux-gnu-
export CROSS_COMPILE_ARM32=arm-linux-gnueabi-

MAKE_ARGS=(
    ARCH=arm64
    CC=clang
    HOSTCC=gcc
    LD=ld.lld
    CROSS_COMPILE=aarch64-linux-gnu-
    CROSS_COMPILE_ARM32=arm-linux-gnueabi-
)

bash "${BASE_DIR}/scripts/verify_kernel.sh" "${KERNEL_DIR}" "${DEFCONFIG_NAME}"
bash "${BASE_DIR}/scripts/configure_kernel.sh" "${KERNEL_DIR}" "${DEFCONFIG_NAME}" "${OUT_DIR}"

echo "[-] Compiling Image.gz-dtb, DTBs and modules (jobs: ${JOBS})"
# Image.gz-dtb is a real target in this tree; building only Image.gz would
# leave the appended-DTB package without its required output file.
make -C "${KERNEL_DIR}" O="${OUT_DIR}" "${MAKE_ARGS[@]}" -j"${JOBS}" Image.gz-dtb dtbs modules

echo "[-] Installing modules with depmod metadata"
make -C "${KERNEL_DIR}" O="${OUT_DIR}" "${MAKE_ARGS[@]}" \
    INSTALL_MOD_PATH="${OUT_DIR}/modules_install" INSTALL_MOD_STRIP=1 modules_install

if [ ! -s "${OUT_DIR}/arch/arm64/boot/Image.gz-dtb" ]; then
    echo "[!] Expected ${OUT_DIR}/arch/arm64/boot/Image.gz-dtb was not produced" >&2
    echo "    Check the defconfig and compiler output above; do not substitute Image.gz." >&2
    exit 1
fi

bash "${BASE_DIR}/scripts/package_anykernel.sh" "${KERNEL_DIR}" "${OUT_DIR}" "${RELEASE_DIR}"
echo "[+] Build finished: ${RELEASE_DIR}"
