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

# The los22.2 profile builds the stock LineageOS 22.2 tree, whose
# a70q_defconfig leaves mac80211/USB Wi-Fi off.  ENABLE_NETHUNTER=1 (the
# default for that profile) applies configs/nethunter.conf on top; the
# source patches themselves are ported beforehand by
# scripts/apply_nethunter_patches.sh.  The fragment is ignored for the
# los20 profile, whose tree already ships the NetHunter configuration.
KERNEL_PROFILE="${KERNEL_PROFILE:-los20}"
ENABLE_NETHUNTER="${ENABLE_NETHUNTER:-1}"
NETHUNTER_CONFIG_FRAGMENT="${NETHUNTER_CONFIG_FRAGMENT:-${BASE_DIR}/configs/nethunter.conf}"
NETHUNTER_CONFIG_FRAGMENT="$(readlink -m "${NETHUNTER_CONFIG_FRAGMENT}")"
case "${KERNEL_PROFILE}" in
    los20|los22.2) ;;
    *)
        echo "[!] KERNEL_PROFILE must be los20 or los22.2 (got '${KERNEL_PROFILE}')" >&2
        exit 1
        ;;
esac
if [ "${ENABLE_NETHUNTER}" != "0" ] && [ "${ENABLE_NETHUNTER}" != "1" ]; then
    echo "[!] ENABLE_NETHUNTER must be 0 or 1" >&2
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

# Same fragment mechanism for the NetHunter drivers on the los22.2
# profile.  Disabling must also clean up symbols an earlier invocation
# enabled, mirroring the SIP disable branch above.
if [ "${KERNEL_PROFILE}" = "los22.2" ]; then
    if [ "${ENABLE_NETHUNTER}" = "1" ]; then
        if [ ! -f "${NETHUNTER_CONFIG_FRAGMENT}" ]; then
            echo "[!] NetHunter config fragment not found: ${NETHUNTER_CONFIG_FRAGMENT}" >&2
            exit 1
        fi

        # The staging R8188EU driver is module-only upstream ("depends on
        # m"); our AnyKernel packaging ships only the kernel image, so a
        # module would never load on device (RTL8188EU dongles enumerated
        # over OTG but never created an interface).  Drop the restriction
        # so the fragment can build it in like the other USB Wi-Fi drivers.
        R8188EU_KCONFIG="${KERNEL_DIR}/drivers/staging/rtl8188eu/Kconfig"
        if [ -f "${R8188EU_KCONFIG}" ]; then
            sed -i '/depends on m/d' "${R8188EU_KCONFIG}"
        fi

        NH_TMP="$(mktemp "${OUT_DIR}/.nh-config.XXXXXX")"
        NH_CLEAN="$(mktemp "${OUT_DIR}/.nh-fragment.XXXXXX")"
        cp "${CONFIG_FILE}" "${NH_TMP}"
        sed '/^[[:space:]]*#/d; /^[[:space:]]*$/d' \
            "${NETHUNTER_CONFIG_FRAGMENT}" > "${NH_CLEAN}"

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
                    "${KERNEL_DIR}/scripts/config" --file "${NH_TMP}" \
                        "${option}" "${symbol}"
                    ;;
                *)
                    echo "[!] Invalid NetHunter fragment setting: ${setting}" >&2
                    exit 1
                    ;;
            esac
        done < "${NH_CLEAN}"

        if ! cmp -s "${CONFIG_FILE}" "${NH_TMP}"; then
            cp "${NH_TMP}" "${CONFIG_FILE}"
            NEED_OLDCONFIG=1
        fi
    else
        NH_TMP="$(mktemp "${OUT_DIR}/.nh-config.XXXXXX")"
        cp "${CONFIG_FILE}" "${NH_TMP}"
        "${KERNEL_DIR}/scripts/config" --file "${NH_TMP}" \
            --disable MAC80211 --disable ATH9K_HTC --disable CARL9170 \
            --disable MT7601U --disable RT2800USB --disable RTL8187 \
            --disable RTL8192CU --disable RTL8XXXU --disable 88XXAU --disable R8188EU \
            --disable ZD1211RW --disable BT_RFCOMM --disable BT_HCIBTUSB
        if ! cmp -s "${CONFIG_FILE}" "${NH_TMP}"; then
            cp "${NH_TMP}" "${CONFIG_FILE}"
            NEED_OLDCONFIG=1
        fi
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

if [ "${KERNEL_PROFILE}" = "los22.2" ] && [ "${ENABLE_NETHUNTER}" = "1" ]; then
    # Same rule as the SIP fragment: the fragment is a request, not proof
    # that Kconfig kept the drivers.  Fail loudly if dependencies drop any.
    for symbol in \
        MAC80211 ATH9K_HTC CARL9170 MT7601U RT2800USB \
        RTL8187 RTL8192CU RTL8XXXU 88XXAU ZD1211RW R8188EU \
        BT_RFCOMM BT_HCIBTUSB; do
        if ! grep -Eq "^CONFIG_${symbol}=[ym]$" "${CONFIG_FILE}"; then
            echo "[!] CONFIG_${symbol} was dropped while resolving Kconfig" >&2
            echo "    Enable its wireless/USB dependencies or inspect olddefconfig output." >&2
            exit 1
        fi
    done

    # R8188EU must be built in (=y), not a module: the packaged ZIP ships
    # no .ko files, so =m would silently never load on device (the dongle
    # would enumerate over OTG but create no interface, as before).
    if ! grep -Eq "^CONFIG_R8188EU=y$" "${CONFIG_FILE}"; then
        echo "[!] CONFIG_R8188EU must resolve to =y (built-in); check the staging Kconfig patch and dependencies" >&2
        exit 1
    fi
fi

REQUIRED_SYMBOLS=(CFG80211 USB_CONFIGFS_F_HID TUN)
if [ "${KERNEL_PROFILE}" = "los20" ] || \
   { [ "${KERNEL_PROFILE}" = "los22.2" ] && [ "${ENABLE_NETHUNTER}" = "1" ]; }; then
    REQUIRED_SYMBOLS+=(MAC80211 ATH9K_HTC BT_RFCOMM)
fi
for symbol in "${REQUIRED_SYMBOLS[@]}"; do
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
if [ "${KERNEL_PROFILE}" = "los22.2" ] && [ "${ENABLE_NETHUNTER}" = "1" ]; then
    echo "    NetHunter wireless/BT drivers (los22.2 fragment): enabled"
fi
