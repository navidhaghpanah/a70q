#!/usr/bin/env bash
# Build and stage Asterisk 20.22.0 for a native Linux server/PC.
# Android/A70 is deliberately not presented as a supported target here.
set -euo pipefail

BASE_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

usage() {
    cat <<'EOF'
Usage: bash scripts/build_asterisk.sh

Build the pinned Asterisk release into releases/ on a native Linux host.
The source and temporary build are kept under /tmp; the staged installation
and a .tar.gz archive are written under releases/.

Environment overrides:
  ASTERISK_VERSION=20.22.0       Release tag (the commit is also pinned)
  ASTERISK_COMMIT=7c225dc...    Exact source commit; changing only the tag is unsafe
  ASTERISK_REPO=...              Git repository URL
  ASTERISK_SOURCE_DIR=...        Existing Git checkout at the pinned commit
  ASTERISK_SOURCE_CACHE=...      Reusable source checkout (default /tmp/...)
  ASTERISK_OUTPUT_DIR=...        Package parent directory (default releases/)
  ASTERISK_PREFIX=/usr           compiled installation prefix
  ASTERISK_SIP_CHANNEL=pjsip     pjsip (default) or chan_sip (legacy)
  ASTERISK_BUNDLED_PJPROJECT=1   Build bundled pjproject for pjsip
  ASTERISK_BUNDLED_JANSSON=1     Build bundled jansson
  ASTERISK_INSTALL_SAMPLES=0     Also install upstream sample configurations
  ASTERISK_INSTALL_SOUNDS=0      Download/install upstream sound packs (network required)
  ASTERISK_INSTALL_STARTER_CONFIG=1  Install the safe starter configs in this repo
  ASTERISK_CONFIGURE_ARGS=...    Additional simple configure arguments
  LIBUUID_DIR=...                UUID prefix when headers/libraries are not in system paths
  PJPROJECT_CFLAGS=...           Extra bundled-pjproject include flags
  JOBS=2                         Parallel build jobs
  KEEP_ASTERISK_BUILD=1          Keep the temporary build directory on exit
  ASTERISK_FORCE=1               Replace an existing package with the same name

Debian/Ubuntu build dependencies normally include: build-essential, git,
curl, libedit-dev, libxml2-dev, libsqlite3-dev, uuid-dev, pkg-config,
libssl-dev (for TLS), and their runtime dependencies.  Bundled jansson and
pjproject are fetched from the official asterisk/third-party GitHub repository
and checked against the md5 file in the pinned Asterisk source.

This script intentionally refuses to build on Android.  An A70/Android port
needs a separate NDK/Bionic compatibility investigation and device testing.
EOF
}

if [ "${1:-}" = "--help" ] || [ "${1:-}" = "-h" ]; then
    usage
    exit 0
fi
if [ "$#" -ne 0 ]; then
    echo "[!] Unknown argument: $1" >&2
    usage >&2
    exit 2
fi

die() {
    echo "[!] $*" >&2
    exit 1
}

ASTERISK_VERSION="${ASTERISK_VERSION:-20.22.0}"
ASTERISK_COMMIT="${ASTERISK_COMMIT:-7c225dc47bb43bf9862b2b147ed565b7b6113fed}"
ASTERISK_REPO="${ASTERISK_REPO:-https://github.com/asterisk/asterisk.git}"
ASTERISK_SOURCE_CACHE="${ASTERISK_SOURCE_CACHE:-${TMPDIR:-/tmp}/a70q-asterisk-source-${ASTERISK_VERSION}}"
ASTERISK_OUTPUT_DIR="${ASTERISK_OUTPUT_DIR:-${BASE_DIR}/releases}"
ASTERISK_PREFIX="${ASTERISK_PREFIX:-/usr}"
ASTERISK_SIP_CHANNEL="${ASTERISK_SIP_CHANNEL:-pjsip}"
ASTERISK_BUNDLED_PJPROJECT="${ASTERISK_BUNDLED_PJPROJECT:-1}"
ASTERISK_BUNDLED_JANSSON="${ASTERISK_BUNDLED_JANSSON:-1}"
ASTERISK_INSTALL_SAMPLES="${ASTERISK_INSTALL_SAMPLES:-0}"
ASTERISK_INSTALL_SOUNDS="${ASTERISK_INSTALL_SOUNDS:-0}"
ASTERISK_INSTALL_STARTER_CONFIG="${ASTERISK_INSTALL_STARTER_CONFIG:-1}"
JOBS="${JOBS:-2}"
CC="${CC:-cc}"
CXX="${CXX:-c++}"

[ -n "${ASTERISK_VERSION}" ] && [ -n "${ASTERISK_COMMIT}" ] || \
    die "ASTERISK_VERSION and ASTERISK_COMMIT must both be set"
[ "${ASTERISK_BUNDLED_PJPROJECT}" = "0" ] || [ "${ASTERISK_BUNDLED_PJPROJECT}" = "1" ] || \
    die "ASTERISK_BUNDLED_PJPROJECT must be 0 or 1"
[ "${ASTERISK_BUNDLED_JANSSON}" = "0" ] || [ "${ASTERISK_BUNDLED_JANSSON}" = "1" ] || \
    die "ASTERISK_BUNDLED_JANSSON must be 0 or 1"
[ "${ASTERISK_INSTALL_SOUNDS}" = "0" ] || [ "${ASTERISK_INSTALL_SOUNDS}" = "1" ] || \
    die "ASTERISK_INSTALL_SOUNDS must be 0 or 1"
[[ "${JOBS}" =~ ^[1-9][0-9]*$ ]] || die "JOBS must be a positive integer"

# Linux is also the kernel name on Android, so check Android properties too.
ANDROID_RELEASE=""
if command -v getprop >/dev/null 2>&1; then
    ANDROID_RELEASE="$(getprop ro.build.version.release 2>/dev/null || true)"
fi
if [ -n "${ANDROID_ROOT:-}" ] || [ -n "${ANDROID_DATA:-}" ] || [ -n "${ANDROID_RELEASE}" ]; then
    die "Android/A70 Asterisk builds are not implemented or validated; use a separate NDK/Bionic port and test on the device"
fi
[ "$(uname -s)" = "Linux" ] || die "This packaging script supports native Linux hosts only"

for command_name in git make tar gzip md5sum sha256sum; do
    command -v "${command_name}" >/dev/null 2>&1 || die "Required command not found: ${command_name}"
done
CC_BIN="${CC%% *}"
command -v "${CC_BIN}" >/dev/null 2>&1 || die "C compiler not found: ${CC_BIN}"
if [ "${ASTERISK_BUNDLED_JANSSON}" = "1" ] || \
   { [ "${ASTERISK_SIP_CHANNEL}" = "pjsip" ] && [ "${ASTERISK_BUNDLED_PJPROJECT}" = "1" ]; }; then
    command -v curl >/dev/null 2>&1 || die "curl is required to fetch bundled Asterisk dependencies"
fi

case "${ASTERISK_SIP_CHANNEL}" in
    pjsip)
        SIP_MODULE=chan_pjsip
        STARTER_MODULES=modules-pjsip.conf
        STARTER_SIP_CONFIG=pjsip.conf
        ;;
    chan_sip)
        SIP_MODULE=chan_sip
        STARTER_MODULES=modules-chan_sip.conf
        STARTER_SIP_CONFIG=sip.conf
        ;;
    *)
        die "ASTERISK_SIP_CHANNEL must be pjsip or chan_sip"
        ;;
esac

# Resolve a source checkout and verify the immutable commit, not just the tag.
if [ -n "${ASTERISK_SOURCE_DIR:-}" ]; then
    SOURCE_DIR="$(cd "${ASTERISK_SOURCE_DIR}" && pwd)"
    [ -d "${SOURCE_DIR}/.git" ] || die "ASTERISK_SOURCE_DIR must be a Git checkout"
else
    SOURCE_DIR="${ASTERISK_SOURCE_CACHE}"
    if [ ! -d "${SOURCE_DIR}/.git" ]; then
        if [ -e "${SOURCE_DIR}" ] && \
           [ -n "$(find "${SOURCE_DIR}" -mindepth 1 -maxdepth 1 -print -quit 2>/dev/null)" ]; then
            die "Source cache exists but is not a Git checkout: ${SOURCE_DIR}"
        fi
        rm -rf "${SOURCE_DIR}"
        echo "[-] Fetching Asterisk ${ASTERISK_VERSION}"
        git clone --depth=1 --no-checkout --branch "${ASTERISK_VERSION}" \
            "${ASTERISK_REPO}" "${SOURCE_DIR}"
    fi
    if ! git -C "${SOURCE_DIR}" cat-file -e "${ASTERISK_COMMIT}^{commit}" 2>/dev/null; then
        echo "[-] Fetching pinned Asterisk commit ${ASTERISK_COMMIT}"
        git -C "${SOURCE_DIR}" fetch --depth=1 origin "${ASTERISK_COMMIT}"
    fi
    git -C "${SOURCE_DIR}" checkout --detach "${ASTERISK_COMMIT}" >/dev/null
fi
ACTUAL_COMMIT="$(git -C "${SOURCE_DIR}" rev-parse HEAD)"
[ "${ACTUAL_COMMIT}" = "${ASTERISK_COMMIT}" ] || \
    die "Source commit mismatch: expected ${ASTERISK_COMMIT}, got ${ACTUAL_COMMIT}"
echo "[+] Asterisk source: ${ASTERISK_VERSION} @ ${ACTUAL_COMMIT}"

WORK_DIR="$(mktemp -d "${TMPDIR:-/tmp}/a70q-asterisk-build.XXXXXX")"
cleanup() {
    if [ "${KEEP_ASTERISK_BUILD:-0}" = "1" ]; then
        echo "[-] Keeping temporary build: ${WORK_DIR}"
    else
        rm -rf "${WORK_DIR}"
    fi
}
trap cleanup EXIT
mkdir -p "${WORK_DIR}/src"
git -C "${SOURCE_DIR}" archive "${ASTERISK_COMMIT}" | tar -x -C "${WORK_DIR}/src"
BUILD_DIR="${WORK_DIR}/src"
STAGE_DIR="${WORK_DIR}/stage"
mkdir -p "${STAGE_DIR}"

EXTERNALS_CACHE="${ASTERISK_EXTERNALS_CACHE:-${TMPDIR:-/tmp}/a70q-asterisk-externals-${ASTERISK_VERSION}}"
mkdir -p "${EXTERNALS_CACHE}"
export EXTERNALS_CACHE_DIR="${EXTERNALS_CACHE}"

# The release's third-party Makefiles normally use raw.githubusercontent.com.
# Use GitHub's contents API with the raw media type instead; this also works in
# restricted build environments.  The expected hash comes from the pinned
# Asterisk source, so a moving third-party branch cannot change the payload.
fetch_bundled() {
    local package="$1"
    local version="$2"
    local filename="$3"
    local checksum_file="${BUILD_DIR}/third-party/${package}/${filename}.md5"
    [ -f "${checksum_file}" ] || die "Missing pinned checksum: ${checksum_file}"
    local expected
    expected="$(awk -v name="${filename}" '$2 == name {print $1; exit}' "${checksum_file}")"
    [ -n "${expected}" ] || die "Could not read checksum for ${filename}"
    local destination="${EXTERNALS_CACHE}/${filename}"
    if [ -f "${destination}" ]; then
        if [ "$(md5sum "${destination}" | awk '{print $1}')" = "${expected}" ]; then
            return 0
        fi
        rm -f "${destination}"
    fi
    echo "[-] Fetching bundled ${package} ${version}"
    local temporary="${destination}.tmp.$$"
    local url="https://api.github.com/repos/asterisk/third-party/contents/${package}/${version}/${filename}"
    if ! curl -fsSL --retry 2 -H 'Accept: application/vnd.github.raw' \
        "${url}" -o "${temporary}"; then
        rm -f "${temporary}"
        die "Could not download ${package}/${version}/${filename}"
    fi
    if [ "$(md5sum "${temporary}" | awk '{print $1}')" != "${expected}" ]; then
        rm -f "${temporary}"
        die "Checksum mismatch for ${filename}; refusing to build untrusted code"
    fi
    mv "${temporary}" "${destination}"
}

version_from_mak() {
    sed -n "s/^$1=//p" "${BUILD_DIR}/third-party/versions.mak" | tail -1
}

if [ "${ASTERISK_BUNDLED_JANSSON}" = "1" ]; then
    JANSSON_VERSION="$(version_from_mak JANSSON_VERSION)"
    [ -n "${JANSSON_VERSION}" ] || die "Could not determine bundled jansson version"
    fetch_bundled jansson "${JANSSON_VERSION}" "jansson-${JANSSON_VERSION}.tar.bz2"
fi
if [ "${ASTERISK_SIP_CHANNEL}" = "pjsip" ] && [ "${ASTERISK_BUNDLED_PJPROJECT}" = "1" ]; then
    PJPROJECT_VERSION="$(version_from_mak PJPROJECT_VERSION)"
    [ -n "${PJPROJECT_VERSION}" ] || die "Could not determine bundled pjproject version"
    fetch_bundled pjproject "${PJPROJECT_VERSION}" "pjproject-${PJPROJECT_VERSION}.tar.bz2"
fi

CONFIGURE_ARGS=(
    --prefix="${ASTERISK_PREFIX}"
    --disable-xmldoc
    --without-libjwt
)
if [ "${ASTERISK_BUNDLED_JANSSON}" = "1" ]; then
    CONFIGURE_ARGS+=(--with-jansson-bundled)
fi
case "${ASTERISK_SIP_CHANNEL}" in
    pjsip)
        if [ "${ASTERISK_BUNDLED_PJPROJECT}" = "1" ]; then
            CONFIGURE_ARGS+=(--with-pjproject-bundled)
        else
            CONFIGURE_ARGS+=(--with-pjproject)
        fi
        ;;
    chan_sip)
        CONFIGURE_ARGS+=(--without-pjproject)
        ;;
esac
if [ -n "${ASTERISK_CONFIGURE_ARGS:-}" ]; then
    # This is intentionally a simple word-split interface, like the other
    # build scripts in this repository; paths containing spaces are not supported.
    read -r -a EXTRA_CONFIGURE_ARGS <<< "${ASTERISK_CONFIGURE_ARGS}"
    CONFIGURE_ARGS+=("${EXTRA_CONFIGURE_ARGS[@]}")
fi

# Asterisk's configure checks use CPPFLAGS, but its recursive makefiles take
# compiler flags from CFLAGS/CONFIG_CFLAGS.  Preserve custom non-system include
# paths in both places; otherwise modules can configure successfully and then
# fail on headers such as uuid/uuid.h.
if [ -n "${CPPFLAGS:-}" ]; then
    CFLAGS="${CFLAGS:-} ${CPPFLAGS}"
    export CFLAGS
fi

echo "[-] Configuring Asterisk for ${ASTERISK_SIP_CHANNEL}"
if ! (cd "${BUILD_DIR}" && CC="${CC}" CXX="${CXX}" ./configure "${CONFIGURE_ARGS[@]}"); then
    cat >&2 <<'EOF'
[!] Asterisk configure failed.  Install the native Linux development packages
    (libedit, libxml2, sqlite3 and uuid are mandatory), then retry.  For TLS,
    also install OpenSSL development headers.  See asterisk/README.md.
EOF
    exit 1
fi

# Make the selected SIP channel explicit instead of relying on menuselect's
# defaults.  For ordinary module categories (unlike positive_output=yes
# categories), MENUSELECT_CHANNELS lists modules which are *disabled*.  An
# enabled chan_pjsip is therefore absent from that list; chan_sip is listed
# until it is explicitly enabled.
echo "[-] Selecting ${SIP_MODULE}"
make -C "${BUILD_DIR}" menuselect.makeopts
sip_module_is_disabled() {
    sed -n 's/^MENUSELECT_CHANNELS=//p' "${BUILD_DIR}/menuselect.makeopts" | \
        tr ' ' '\n' | grep -Fxq "${SIP_MODULE}"
}
if sip_module_is_disabled; then
    (cd "${BUILD_DIR}" && menuselect/menuselect --enable "${SIP_MODULE}" menuselect.makeopts)
fi
if sip_module_is_disabled; then
    die "${SIP_MODULE} could not be enabled; inspect menuselect dependencies"
fi
if ! (cd "${BUILD_DIR}" && menuselect/menuselect --list-options menuselect.makeopts) | \
    grep -Eq "^\\+[[:space:]]+${SIP_MODULE}([[:space:]]|$)"; then
    die "${SIP_MODULE} is not enabled after menuselect selection"
fi

echo "[-] Compiling Asterisk (jobs: ${JOBS})"
make -C "${BUILD_DIR}" -j"${JOBS}"

echo "[-] Installing into a staging root (no host files are changed)"
INSTALL_ARGS=(DESTDIR="${STAGE_DIR}" OVERWRITE=n)
if [ "${ASTERISK_INSTALL_SOUNDS}" != "1" ]; then
    # The upstream sounds makefile downloads packs from downloads.asterisk.org.
    # Keep the default build offline/reproducible; callers can opt in explicitly.
    INSTALL_ARGS+=(MENUSELECT_CORE_SOUNDS= MENUSELECT_EXTRA_SOUNDS= MENUSELECT_MOH=)
fi
make -C "${BUILD_DIR}" install "${INSTALL_ARGS[@]}"
if [ "${ASTERISK_INSTALL_SAMPLES}" = "1" ]; then
    make -C "${BUILD_DIR}" samples DESTDIR="${STAGE_DIR}" OVERWRITE=n
fi

# Read paths expanded by Asterisk's own makefiles, rather than guessing libdir
# or sysconfdir for the host architecture.
ast_variable() {
    local name="$1"
    printf 'print-%s:\n\t@echo $(%s)\n' "${name}" "${name}" | \
        make -s -C "${BUILD_DIR}" -f Makefile -f - "print-${name}"
}
ASTETCDIR="$(ast_variable ASTETCDIR)"
ASTMODDIR="$(ast_variable ASTMODDIR)"
ASTSBINDIR="$(ast_variable ASTSBINDIR)"
[ -n "${ASTETCDIR}" ] && [ -n "${ASTMODDIR}" ] && [ -n "${ASTSBINDIR}" ] || \
    die "Could not determine Asterisk installation paths"
[ -x "${STAGE_DIR}${ASTSBINDIR}/asterisk" ] || die "Staged Asterisk executable is missing"
[ -f "${STAGE_DIR}${ASTMODDIR}/${SIP_MODULE}.so" ] || \
    die "Staged SIP module is missing: ${SIP_MODULE}.so"

if [ "${ASTERISK_INSTALL_STARTER_CONFIG}" = "1" ]; then
    mkdir -p "${STAGE_DIR}${ASTETCDIR}"
    # These are new staging files, so replacing an upstream sample here is
    # intentional: the safe starter must not be hidden by an insecure sample.
    install -m 0640 "${BASE_DIR}/asterisk/configs/${STARTER_SIP_CONFIG}" \
        "${STAGE_DIR}${ASTETCDIR}/${STARTER_SIP_CONFIG}"
    install -m 0640 "${BASE_DIR}/asterisk/configs/extensions.conf" \
        "${STAGE_DIR}${ASTETCDIR}/extensions.conf"
    install -m 0640 "${BASE_DIR}/asterisk/configs/${STARTER_MODULES}" \
        "${STAGE_DIR}${ASTETCDIR}/modules.conf"
    if [ ! -e "${STAGE_DIR}${ASTETCDIR}/asterisk.conf" ]; then
        install -m 0640 "${BUILD_DIR}/configs/samples/asterisk.conf.sample" \
            "${STAGE_DIR}${ASTETCDIR}/asterisk.conf"
    fi
fi

mkdir -p "${ASTERISK_OUTPUT_DIR}"
ASTERISK_OUTPUT_DIR="$(cd "${ASTERISK_OUTPUT_DIR}" && pwd)"
HOST_ARCH="$(uname -m)"
PACKAGE_NAME="asterisk-${ASTERISK_VERSION}-linux-${HOST_ARCH}"
PACKAGE_DIR="${ASTERISK_OUTPUT_DIR}/${PACKAGE_NAME}"
TAR_PATH="${PACKAGE_DIR}.tar.gz"
if [ -e "${PACKAGE_DIR}" ] || [ -e "${TAR_PATH}" ]; then
    [ "${ASTERISK_FORCE:-0}" = "1" ] || \
        die "Package already exists: ${PACKAGE_DIR}; set ASTERISK_FORCE=1 to replace it"
    rm -rf "${PACKAGE_DIR}" "${TAR_PATH}" "${TAR_PATH}.sha256"
fi
mkdir -p "${PACKAGE_DIR}/licenses"
mv "${STAGE_DIR}" "${PACKAGE_DIR}/root"
cp "${BUILD_DIR}/COPYING" "${PACKAGE_DIR}/licenses/Asterisk-COPYING"
if [ -f "${BUILD_DIR}/LICENSE" ]; then
    cp "${BUILD_DIR}/LICENSE" "${PACKAGE_DIR}/licenses/Asterisk-LICENSE"
fi
if [ -f "${BUILD_DIR}/third-party/jansson/source/LICENSE" ]; then
    cp "${BUILD_DIR}/third-party/jansson/source/LICENSE" \
        "${PACKAGE_DIR}/licenses/jansson-LICENSE"
fi
if [ -f "${BUILD_DIR}/third-party/pjproject/source/COPYING" ]; then
    cp "${BUILD_DIR}/third-party/pjproject/source/COPYING" \
        "${PACKAGE_DIR}/licenses/pjproject-COPYING"
fi
cat > "${PACKAGE_DIR}/BUILD-INFO.txt" <<EOF
Asterisk ${ASTERISK_VERSION}
Source commit: ${ACTUAL_COMMIT}
SIP channel: ${ASTERISK_SIP_CHANNEL}
Build host: $(uname -s) ${HOST_ARCH}
Compiled prefix: ${ASTERISK_PREFIX}
Sound packs installed: ${ASTERISK_INSTALL_SOUNDS}
The root/ directory is a DESTDIR staging root, not an Android package.
EOF
cat > "${PACKAGE_DIR}/INSTALL.txt" <<EOF
This is a native Linux Asterisk ${ASTERISK_VERSION} build.
Review root/ and the compiled paths in BUILD-INFO.txt before installing as root.
Edit root/etc/asterisk/sip.conf or pjsip.conf (whichever channel was selected),
replace CHANGE_ME, and add a private dialplan/firewall policy before use.
Sound packs are omitted by default; install them separately if your dialplan needs them.
No Android/A70 installation or operation is claimed by this package.
EOF

tar -C "${PACKAGE_DIR}" -czf "${TAR_PATH}" .
(
    cd "${ASTERISK_OUTPUT_DIR}"
    sha256sum "${PACKAGE_NAME}.tar.gz" > "${PACKAGE_NAME}.tar.gz.sha256"
)
tar -tzf "${TAR_PATH}" >/dev/null

echo "[+] Staged installation: ${PACKAGE_DIR}/root"
echo "[+] Archive: ${TAR_PATH}"
echo "[+] SHA-256: ${TAR_PATH}.sha256"
