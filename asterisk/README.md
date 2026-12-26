# Asterisk SIP userspace (Linux)

Asterisk is the SIP/VoIP application server. It is **not** part of the A70
kernel and is not flashed by the AnyKernel3 ZIP. The kernel fragment in
`configs/sip.conf` only enables Netfilter connection tracking/NAT help for SIP;
Asterisk provides the SIP signaling, dialogs, codecs, and dialplan in userspace.

## Pinned source

- Release: **20.22.0**
- Commit: `7c225dc47bb43bf9862b2b147ed565b7b6113fed`
- Repository: <https://github.com/asterisk/asterisk>

The build script checks out that exact commit and verifies `HEAD` before it
compiles anything. The default SIP channel is `res_pjsip`/`chan_pjsip`.
`chan_sip` is available as a legacy option because it is present in this
release, but Asterisk itself marks it deprecated; use PJSIP for a new deployment.

## Native Linux build

On Debian/Ubuntu, install the normal native build dependencies first (the
repository does not silently run `apt` for this userspace package):

```bash
sudo apt update
sudo apt install build-essential git curl pkg-config \
  libedit-dev libxml2-dev libsqlite3-dev uuid-dev libssl-dev

bash scripts/build_asterisk.sh
```

`libedit`, `libxml2`, SQLite3, and UUID are mandatory for this Asterisk
release. OpenSSL development files enable TLS support; without them a basic
UDP/TCP SIP build may still be possible, but TLS must not be assumed. The
script uses bundled jansson and, for PJSIP, bundled pjproject. It downloads
those payloads from the official `asterisk/third-party` GitHub repository via
the GitHub contents API and verifies their md5 against the checksum shipped in
the pinned Asterisk commit.

Useful overrides:

```bash
# Legacy channel, without pjproject
ASTERISK_SIP_CHANNEL=chan_sip bash scripts/build_asterisk.sh

# Use system pjproject instead of the bundled copy
ASTERISK_BUNDLED_PJPROJECT=0 bash scripts/build_asterisk.sh

# Use a non-system prefix and keep the temporary build for inspection
ASTERISK_PREFIX="$HOME/.local" KEEP_ASTERISK_BUILD=1 bash scripts/build_asterisk.sh

# Replace an existing package with the same name deliberately
ASTERISK_FORCE=1 bash scripts/build_asterisk.sh
```

Sound packs are **not downloaded by default** (`ASTERISK_INSTALL_SOUNDS=0`),
so the build does not depend on `downloads.asterisk.org`. Set
`ASTERISK_INSTALL_SOUNDS=1` only when network access to that upstream host is
available and the dialplan needs the packs. The package records this choice in
`BUILD-INFO.txt`.

For dependencies installed outside system include/library paths, pass their
flags through the normal toolchain environment. In particular, bundled PJSIP
needs `PJPROJECT_CFLAGS`, and a non-system UUID prefix can be selected with
`LIBUUID_DIR`; `CPPFLAGS` and `LDFLAGS` are also carried into Asterisk's
recursive makefiles:

```bash
export CPPFLAGS="-I/opt/sip-deps/include"
export LDFLAGS="-L/opt/sip-deps/lib"
export LIBUUID_DIR=/opt/sip-deps
export PJPROJECT_CFLAGS="-I/opt/sip-deps/include"
bash scripts/build_asterisk.sh
```

The resulting native package still uses the host's runtime shared-library
search path. If UUID or another dependency is supplied only by a non-system
prefix, install/provide its runtime library as well; a staging root is not a
self-contained container. The private `libasteriskssl` and `libasteriskpj`
libraries are included in the staging root when those features are built.

The package includes Asterisk and bundled-dependency license files under
`licenses/` when those files are present in the pinned source/build tree.

The output is a staging root plus an archive, for example:

```text
releases/asterisk-20.22.0-linux-x86_64/root/
releases/asterisk-20.22.0-linux-x86_64.tar.gz
releases/asterisk-20.22.0-linux-x86_64.tar.gz.sha256
```

`root/` is a `DESTDIR` staging root, not a relocatable Android package and not
a ready-to-run binary with rewritten paths. Review `BUILD-INFO.txt` and the
compiled prefix before copying anything to `/` or installing it as root. For a
normal source installation, the equivalent upstream flow is `make install`
from the pinned build tree; this script deliberately stages instead of changing
host files.

## Starter configuration and safety

With the default `ASTERISK_INSTALL_STARTER_CONFIG=1`, the staging root gets
small starter files under its Asterisk `etc` directory:

- `pjsip.conf` for the default PJSIP channel, or `sip.conf` for legacy
  `chan_sip`;
- `modules.conf` selecting only the intended SIP stack;
- `extensions.conf` with no forwarding routes and only a local test extension;
- `asterisk.conf` based on the upstream sample when one was not installed.

In the PJSIP starter, the endpoint, auth, and AOR sections deliberately use
the same `[phone1]` name. PJSIP uses that name for username-based endpoint
identification and for matching the REGISTER To address to the AOR; renaming
only one of those sections breaks registration.

The examples contain `CHANGE_ME`, disable guest access, and do not define an
open outbound dialplan. Replace credentials and add appropriate ACL/firewall
rules before exposing UDP/TCP port 5060 or RTP ports to a network. Do not use
the upstream sample configuration as an Internet-facing gateway without
reviewing its guest, ACL, and dialplan settings. Set
`ASTERISK_INSTALL_SAMPLES=1` only if you also want the upstream reference
samples; the safe starter files are installed afterward so they are not hidden
by those samples.

After installation, validate the configuration and module loading with the
Asterisk CLI, then test a registered phone and an actual call on an isolated
network. A successful compile is not a telephony or device test.

## Android / Samsung A70 status

This script intentionally supports **native Linux server/PC builds only**. It
refuses Android hosts rather than producing an untested binary. Asterisk's
README establishes GNU/Linux support, not Android/Bionic support.

An A70/Android port is a separate task: choose and pin an Android NDK, inspect
Bionic/libc and ARM64 differences, cross-compile all required dependencies,
provide an Android runtime/filesystem and service integration, and test SIP
registration and calls on the actual A70. NDK support for Autoconf/Make
cross-compilation is only build mechanics; it is not evidence that Asterisk
will run on Android. No Android Asterisk binary or operation is claimed here.
See `docs/android-asterisk.md` for the investigation checklist.
