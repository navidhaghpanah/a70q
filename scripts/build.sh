#!/usr/bin/env bash
# Build the Samsung Galaxy A70 (SM-A705FN/a70q) NetHunter kernel and ZIP.
set -euo pipefail

BASE_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
KERNEL_DIR="${KERNEL_DIR:-${BASE_DIR}/kernel}"
OUT_DIR="${OUT_DIR:-${BASE_DIR}/out}"
RELEASE_DIR="${RELEASE_DIR:-${BASE_DIR}/releases}"
KERNEL_PROFILE="${KERNEL_PROFILE:-los20}"
case "${KERNEL_PROFILE}" in
    los20)   DEFAULT_DEFCONFIG="a70q_nethunter_v8_defconfig" ;;
    los22.2) DEFAULT_DEFCONFIG="a70q_defconfig" ;;
    *)
        echo "[!] KERNEL_PROFILE must be los20 or los22.2 (got '${KERNEL_PROFILE}')" >&2
        exit 1
        ;;
esac
DEFCONFIG_NAME="${DEFCONFIG_NAME:-${DEFAULT_DEFCONFIG}}"
JOBS="${JOBS:-4}"
CLANG_DIR="${CLANG_DIR:-${BASE_DIR}/toolchains/clang-r450784d}"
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
HOSTCC="${HOSTCC:-gcc}"

if [ ! -f "${KERNEL_DIR}/Makefile" ]; then
    bash "${BASE_DIR}/scripts/fetch_kernel.sh" "${KERNEL_DIR}"
fi
KERNEL_DIR="$(cd "${KERNEL_DIR}" && pwd)"
mkdir -p "${OUT_DIR}" "${RELEASE_DIR}"
OUT_DIR="$(cd "${OUT_DIR}" && pwd)"
RELEASE_DIR="$(cd "${RELEASE_DIR}" && pwd)"

# This kernel's LLVM path does not need a cross-GCC prefix.  In particular,
# setting CROSS_COMPILE makes this old Makefile look for $(CROSS_COMPILE)elfedit
# and can select an Android --target accidentally.  The explicit target below
# is the configuration used for the successful A70 LLVM build.
if [ ! -x "${CLANG_DIR}/bin/clang" ] || \
   ! "${CLANG_DIR}/bin/clang" --version >/dev/null 2>&1 || \
   [ ! -x "${CLANG_DIR}/bin/ld.lld" ] || \
   ! "${CLANG_DIR}/bin/ld.lld" --version >/dev/null 2>&1; then
    bash "${BASE_DIR}/scripts/setup_environment.sh"
fi
if ! command -v "${HOSTCC}" >/dev/null 2>&1 || \
   ! command -v bc >/dev/null 2>&1 || \
   ! command -v cpio >/dev/null 2>&1 || \
   ! command -v "${DEPMOD}" >/dev/null 2>&1; then
    bash "${BASE_DIR}/scripts/setup_environment.sh"
fi

export PATH="${CLANG_DIR}/bin:${PATH}"
export ARCH=arm64
export HOSTCC
export LLVM=1
export LLVM_IAS=1
export CROSS_COMPILE=
export CLANG_FLAGS="${CLANG_FLAGS:---target=aarch64-linux-gnu}"

MAKE_ARGS=(
    ARCH=arm64
    CC=clang
    HOSTCC="${HOSTCC}"
    LD=ld.lld
    LLVM=1
    LLVM_IAS=1
    CROSS_COMPILE=
    CLANG_FLAGS="${CLANG_FLAGS}"
    DEPMOD="${DEPMOD}"
)
# These optional overrides are useful on minimal hosts where libssl-dev is
# not installed but compatible headers/library are already available.  A
# normal setup_environment.sh installation needs neither override.
if [ -n "${HOSTCFLAGS:-}" ]; then
    MAKE_ARGS+=("HOSTCFLAGS=${HOSTCFLAGS}")
fi
if [ -n "${HOST_OPENSSL_INCLUDE:-}" ] || [ -n "${HOST_CRYPTO_LIB:-}" ]; then
    if [ -z "${HOST_OPENSSL_INCLUDE:-}" ] || [ -z "${HOST_CRYPTO_LIB:-}" ]; then
        echo "[!] Set both HOST_OPENSSL_INCLUDE and HOST_CRYPTO_LIB" >&2
        exit 1
    fi
    MAKE_ARGS+=("HOSTCFLAGS=-I${HOST_OPENSSL_INCLUDE}")
    MAKE_ARGS+=("HOSTLOADLIBES_sign-file=${HOST_CRYPTO_LIB}")
    MAKE_ARGS+=("HOSTLOADLIBES_extract-cert=${HOST_CRYPTO_LIB}")
fi

# The los22.2 tree is plain LineageOS; port the NetHunter patches from the
# pinned reference tree before verifying markers/config (idempotent).
if [ "${KERNEL_PROFILE}" = "los22.2" ] && [ "${ENABLE_NETHUNTER:-1}" = "1" ]; then
    bash "${BASE_DIR}/scripts/apply_nethunter_patches.sh" "${KERNEL_DIR}"
fi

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
APPENDED_DTB="${OUT_DIR}/arch/arm64/boot/dts/qcom/sm6150.dtb"
if [ -f "${APPENDED_DTB}" ]; then
    if ! tail -c "$(wc -c < "${APPENDED_DTB}")" \
        "${OUT_DIR}/arch/arm64/boot/Image.gz-dtb" | cmp -s - "${APPENDED_DTB}"; then
        echo "[!] Image.gz-dtb does not end with the expected sm6150.dtb" >&2
        exit 1
    fi
fi

MODULE_ROOT="${OUT_DIR}/modules_install/lib/modules"
if [ -d "${MODULE_ROOT}" ] && \
   ! find "${MODULE_ROOT}" -name modules.dep -print -quit 2>/dev/null | grep -q .; then
    echo "[!] modules_install did not produce modules.dep" >&2
    echo "    Install kmod/depmod and rerun; packaging incomplete module metadata is not safe." >&2
    exit 1
fi

# AnyKernel3 refuses unsupported Android versions; stamp the package with
# the profile's target (13 for los20, 15 for los22.2) unless overridden.
if [ "${KERNEL_PROFILE}" = "los22.2" ]; then
    export TARGET_ANDROID_VERSION="${TARGET_ANDROID_VERSION:-15}"
else
    export TARGET_ANDROID_VERSION="${TARGET_ANDROID_VERSION:-13}"
fi

bash "${BASE_DIR}/scripts/package_anykernel.sh" "${KERNEL_DIR}" "${OUT_DIR}" "${RELEASE_DIR}"
echo "[+] Build finished: ${RELEASE_DIR}"
