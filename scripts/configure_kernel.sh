#!/usr/bin/env bash
# Generate a real .config from the upstream A70 NetHunter defconfig.
set -euo pipefail

BASE_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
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

# SIP support is part of the default kernel configuration.  Set ENABLE_SIP=0
# only when intentionally building without the SIP conntrack/NAT helpers.
ENABLE_SIP="${ENABLE_SIP:-1}"
SIP_CONFIG_FRAGMENT="${SIP_CONFIG_FRAGMENT:-${BASE_DIR}/configs/sip.conf}"
SIP_CONFIG_FRAGMENT="$(readlink -m "${SIP_CONFIG_FRAGMENT}")"
if [ "${ENABLE_SIP}" != "0" ] && [ "${ENABLE_SIP}" != "1" ]; then
    echo "[!] ENABLE_SIP must be 0 or 1" >&2
    exit 1
fi

CONFIG_FILE="${OUT_DIR}/.config"
# Use the same compiler selection as build.sh.  Running defconfig with the
# host GCC while the actual build uses Clang can change compiler-feature
# Kconfig symbols and force a full recompilation.
HOSTCC="${HOSTCC:-gcc}"
CLANG_FLAGS="${CLANG_FLAGS:---target=aarch64-linux-gnu}"
MAKE_ARGS=(
    ARCH=arm64
    CC=clang
    HOSTCC="${HOSTCC}"
    LD=ld.lld
    LLVM=1
    LLVM_IAS=1
    CROSS_COMPILE=
    CLANG_FLAGS="${CLANG_FLAGS}"
)

NEED_OLDCONFIG=0
if [ "${RECONFIGURE:-0}" = "1" ] || [ ! -f "${CONFIG_FILE}" ]; then
    echo "[-] Configuring ${DEFCONFIG_NAME} in ${OUT_DIR}"
    make -C "${KERNEL_DIR}" O="${OUT_DIR}" "${MAKE_ARGS[@]}" "${DEFCONFIG_NAME}"
    NEED_OLDCONFIG=1
else
    # Re-running defconfig rewrites auto.conf/autoconf.h timestamps even
    # when their contents are unchanged, which makes Kbuild rebuild everything.
    # Keep an existing configuration for incremental builds; use
    # RECONFIGURE=1 when intentionally switching source or compiler settings.
    echo "[-] Using existing configuration: ${CONFIG_FILE}"
fi
if [ ! -f "${CONFIG_FILE}" ]; then
    echo "[!] kernel did not produce ${CONFIG_FILE}" >&2
    exit 1
fi

SIP_TMP=""
SIP_CLEAN=""
cleanup_sip_temp() {
    [ -z "${SIP_TMP}" ] || rm -f "${SIP_TMP}"
    [ -z "${SIP_CLEAN}" ] || rm -f "${SIP_CLEAN}"
}
trap cleanup_sip_temp EXIT

if [ ! -x "${KERNEL_DIR}/scripts/config" ]; then
    echo "[!] Kernel scripts/config is missing or not executable" >&2
    exit 1
fi

if [ "${ENABLE_SIP}" = "1" ]; then
    if [ ! -f "${SIP_CONFIG_FRAGMENT}" ]; then
        echo "[!] SIP config fragment not found: ${SIP_CONFIG_FRAGMENT}" >&2
        exit 1
    fi

    SIP_TMP="$(mktemp "${OUT_DIR}/.sip-config.XXXXXX")"
    SIP_CLEAN="$(mktemp "${OUT_DIR}/.sip-fragment.XXXXXX")"
    cp "${CONFIG_FILE}" "${SIP_TMP}"
    sed '/^[[:space:]]*#/d; /^[[:space:]]*$/d' \
        "${SIP_CONFIG_FRAGMENT}" > "${SIP_CLEAN}"

    # scripts/config replaces a symbol in place.  In contrast,
    # merge_config.sh appends fragment entries, and olddefconfig then sorts
    # them again, causing a false change on every incremental invocation.
    while IFS= read -r setting; do
        case "${setting}" in
            CONFIG_*=y|CONFIG_*=m|CONFIG_*=n)
                symbol="${setting%%=*}"
                value="${setting#*=}"
                symbol="${symbol#CONFIG_}"
                case "${value}" in
                    y) option=--enable ;;
                    m) option=--module ;;
                    n) option=--disable ;;
                esac
                "${KERNEL_DIR}/scripts/config" --file "${SIP_TMP}" \
                    "${option}" "${symbol}"
                ;;
            *)
                echo "[!] Invalid SIP fragment setting: ${setting}" >&2
                exit 1
                ;;
        esac
    done < "${SIP_CLEAN}"

    # Do not run olddefconfig when the effective input is unchanged; that
    # preserves the timestamp behavior needed for incremental kernel builds.
    if ! cmp -s "${CONFIG_FILE}" "${SIP_TMP}"; then
        cp "${SIP_TMP}" "${CONFIG_FILE}"
        NEED_OLDCONFIG=1
    fi
else
    # Disabling an existing configuration must also disable helpers enabled by
    # an earlier invocation.  Fresh defconfigs may already have them unset.
    SIP_TMP="$(mktemp "${OUT_DIR}/.sip-config.XXXXXX")"
    cp "${CONFIG_FILE}" "${SIP_TMP}"
    "${KERNEL_DIR}/scripts/config" --file "${SIP_TMP}" \
        --disable NF_CONNTRACK_SIP --disable NF_NAT_SIP
    if ! cmp -s "${CONFIG_FILE}" "${SIP_TMP}"; then
        cp "${SIP_TMP}" "${CONFIG_FILE}"
        NEED_OLDCONFIG=1
    fi
fi

# Resolve Kconfig once after either a fresh defconfig or a real fragment
# change.  An unchanged incremental configuration does not touch timestamps.
if [ "${NEED_OLDCONFIG}" = "1" ]; then
    make -C "${KERNEL_DIR}" O="${OUT_DIR}" "${MAKE_ARGS[@]}" olddefconfig
fi

if [ "${ENABLE_SIP}" = "1" ]; then
    # A fragment is a request, not proof that Kconfig kept the symbols.  Fail
    # loudly if dependencies or an old kernel drop either SIP helper.
    for symbol in \
        NF_CONNTRACK NF_NAT \
        NF_CONNTRACK_IPV4 NF_NAT_IPV4 NF_CONNTRACK_IPV6 NF_NAT_IPV6 \
        IP_NF_NAT IP6_NF_NAT \
        NETFILTER_XT_TARGET_CT NETFILTER_XT_MATCH_CONNTRACK \
        NETFILTER_XT_MATCH_HELPER NF_CONNTRACK_SIP NF_NAT_SIP; do
        if ! grep -Eq "^CONFIG_${symbol}=[ym]$" "${CONFIG_FILE}"; then
            echo "[!] CONFIG_${symbol} was dropped while resolving Kconfig" >&2
            echo "    Enable its Netfilter/NAT dependencies or inspect olddefconfig output." >&2
            exit 1
        fi
    done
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
if [ "${ENABLE_SIP}" = "1" ]; then
    echo "    SIP conntrack/NAT helpers: enabled"
fi
