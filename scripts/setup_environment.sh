#!/usr/bin/env bash
# Install host dependencies and the Android Clang version used by the A70 tree.
set -euo pipefail

BASE_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TOOLCHAIN_DIR="${BASE_DIR}/toolchains"
# The payload repository contains clang-r450784d at its root.  Keep this as a
# separate directory from older Droidian checkouts, whose clang-14 file was
# split and whose wrapper could not start.
CLANG_DIR="${CLANG_DIR:-${TOOLCHAIN_DIR}/clang-r450784d}"
CLANG_REPO="${CLANG_REPO:-https://github.com/kolak-devs/clang-r450784d.git}"
CLANG_REF="${CLANG_REF:-master}"
mkdir -p "${TOOLCHAIN_DIR}"

# SKIP_APT=1 is for offline/pre-provisioned build hosts.  The checks below
# still fail if a required host tool is missing.
if [ "${SKIP_APT:-0}" != "1" ]; then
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
        device-tree-compiler lz4 ccache patch openssl kmod
fi

# Android Clang 14.0.6 (r450784d), including LLD 14.0.6.  A sparse checkout
# avoids downloading the other LLVM revisions in a full prebuilt mirror.
if [ ! -x "${CLANG_DIR}/bin/clang" ] || \
   ! "${CLANG_DIR}/bin/clang" --version >/dev/null 2>&1; then
    if [ -e "${CLANG_DIR}" ] && [ ! -d "${CLANG_DIR}/.git" ]; then
        if [ ! -d "${CLANG_DIR}" ] || \
           [ -n "$(find "${CLANG_DIR}" -mindepth 1 -maxdepth 1 -print -quit 2>/dev/null)" ]; then
            echo "[!] ${CLANG_DIR} exists but is not an empty directory or Clang git checkout" >&2
            exit 1
        fi
    fi
    if [ ! -d "${CLANG_DIR}/.git" ]; then
        echo "[-] Fetching Android Clang 14.0.6 (r450784d)"
        mkdir -p "$(dirname "${CLANG_DIR}")"
        git clone --depth=1 --filter=blob:none --sparse \
            --branch "${CLANG_REF}" "${CLANG_REPO}" "${CLANG_DIR}"
    fi
    git -C "${CLANG_DIR}" sparse-checkout set \
        bin include lib lib64 libexec prebuilt_include share
fi

if [ ! -x "${CLANG_DIR}/bin/clang" ] || \
   ! "${CLANG_DIR}/bin/clang" --version >/dev/null 2>&1; then
    echo "[!] Clang did not start at ${CLANG_DIR}/bin/clang" >&2
    echo "    Check CLANG_DIR/CLANG_REPO; a file named clang is not enough." >&2
    exit 1
fi
if [ ! -x "${CLANG_DIR}/bin/ld.lld" ] || \
   ! "${CLANG_DIR}/bin/ld.lld" --version >/dev/null 2>&1; then
    echo "[!] LLD did not start at ${CLANG_DIR}/bin/ld.lld" >&2
    exit 1
fi
# The default build uses LLVM/lld for arm64 and does not require a
# cross-GCC prefix.  Host GCC is still used for kernel host utilities.
if ! command -v gcc >/dev/null 2>&1; then
    echo "[!] Host GCC is missing" >&2
    exit 1
fi
if [ -z "${DEPMOD:-}" ]; then
    if command -v depmod >/dev/null 2>&1; then
        DEPMOD=depmod
    elif [ -x /sbin/depmod ]; then
        DEPMOD=/sbin/depmod
    elif [ -x /usr/sbin/depmod ]; then
        DEPMOD=/usr/sbin/depmod
    else
        DEPMOD=depmod
    fi
fi
if ! command -v "${DEPMOD}" >/dev/null 2>&1; then
    echo "[!] depmod (kmod) is missing; module metadata would be incomplete" >&2
    exit 1
fi

"${CLANG_DIR}/bin/clang" --version | head -1
"${CLANG_DIR}/bin/ld.lld" --version | head -1
echo "[+] Build environment is ready"
