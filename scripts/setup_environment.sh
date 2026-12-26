#!/usr/bin/env bash
# Install host dependencies and the Android Clang version used by the A70 tree.
set -euo pipefail

BASE_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TOOLCHAIN_DIR="${BASE_DIR}/toolchains"
CLANG_ROOT="${TOOLCHAIN_DIR}/clang"
CLANG_SUBDIR="clang-r450784d"
CLANG_REPO="${CLANG_REPO:-https://github.com/droidian/android-platform-prebuilts-clang-host-linux-x86-33.git}"
CLANG_REF="${CLANG_REF:-droidian}"
mkdir -p "${TOOLCHAIN_DIR}"

if [ "$(id -u)" -eq 0 ]; then
    SUDO=()
elif command -v sudo >/dev/null 2>&1; then
    SUDO=(sudo)
else
    echo "[!] Run as root or install sudo to install build dependencies" >&2
    exit 1
fi

echo "[-] Installing Ubuntu/Debian build dependencies"
"${SUDO[@]}" apt-get update -y
"${SUDO[@]}" apt-get install -y \
    build-essential bc bison flex libssl-dev libelf-dev libncurses-dev \
    git wget curl python3 zip unzip tar cpio rsync \
    device-tree-compiler lz4 ccache patch \
    gcc-aarch64-linux-gnu gcc-arm-linux-gnueabi

# The upstream A70 build guide specifies Android Clang 14.0.6 (r450784d).
# A sparse checkout avoids downloading the other Clang versions in the mirror.
if [ ! -x "${CLANG_ROOT}/${CLANG_SUBDIR}/bin/clang" ]; then
    if [ ! -d "${CLANG_ROOT}/.git" ]; then
        echo "[-] Fetching Android Clang ${CLANG_SUBDIR}"
        git clone --depth=1 --filter=blob:none --sparse \
            --branch "${CLANG_REF}" "${CLANG_REPO}" "${CLANG_ROOT}"
    fi
    git -C "${CLANG_ROOT}" sparse-checkout set "${CLANG_SUBDIR}"
fi

if [ ! -x "${CLANG_ROOT}/${CLANG_SUBDIR}/bin/clang" ]; then
    echo "[!] Clang was not found at ${CLANG_ROOT}/${CLANG_SUBDIR}/bin/clang" >&2
    exit 1
fi
if ! command -v aarch64-linux-gnu-gcc >/dev/null 2>&1 || \
   ! command -v arm-linux-gnueabi-gcc >/dev/null 2>&1; then
    echo "[!] The aarch64/arm Linux cross-GCC tools are missing" >&2
    exit 1
fi

"${CLANG_ROOT}/${CLANG_SUBDIR}/bin/clang" --version | head -1
echo "[+] Build environment is ready"
