#!/usr/bin/env bash
# Install a minimal, authenticated Asterisk (PJSIP) on an Ubuntu VPS for
# testing the A70 SIP kernel + Linphone from the phone.
#
# Safety properties (by request: do not disturb existing services):
#   - read-only inventory of running services/listening ports is saved
#     before anything changes; the script aborts if Asterisk is already
#     running, instead of overwriting a live setup
#   - only the `asterisk` package/config/service are touched; any
#     pre-existing /etc/asterisk is backed up (timestamped tarball) first
#   - ufw is only amended (5060/udp + RTP range) if it is already active;
#     it is never enabled by this script
#   - strong per-endpoint passwords are generated on the box and stored
#     in a 0600 credentials file; nothing secret is printed to logs other
#     than the final summary shown to whoever ran the script
#
# Usage (on the VPS):
#   bash install_vps_asterisk.sh
# Optional env overrides:
#   PUBLIC_IP=203.0.113.10 PHONE1_PASSWORD=... PHONE2_PASSWORD=... bash install_vps_asterisk.sh
#
# Cloud firewall note: on AWS Lightsail you must ALSO open UDP 5060 and
# UDP 10000-20000 in the instance Networking tab, or phones cannot reach
# this service no matter what runs on the box.
set -euo pipefail

if [ "$(id -u)" -eq 0 ]; then SUDO=(); else SUDO=(sudo); fi

TIMESTAMP="$(date +%Y%m%d_%H%M%S)"
if [ "$(id -u)" -eq 0 ]; then
    SECRETS_FILE="/root/sip-credentials.txt"
    INVENTORY_FILE="/root/pre-asterisk-inventory.txt"
    BACKUP_FILE="/root/asterisk-config-backup-${TIMESTAMP}.tgz"
else
    SECRETS_FILE="${HOME}/sip-credentials.txt"
    INVENTORY_FILE="${HOME}/pre-asterisk-inventory.txt"
    BACKUP_FILE="${HOME}/asterisk-config-backup-${TIMESTAMP}.tgz"
fi

echo "=== 1/6 Inventory (read-only; nothing changed yet) ==="
{
    echo "--- $(date -u) ---"
    hostname || true
    grep -E "^(NAME|VERSION)=" /etc/os-release 2>/dev/null || true
    uptime || true
    free -h 2>/dev/null || true
    df -h / 2>/dev/null || true
    echo "--- running services ---"
    systemctl list-units --type=service --state=running --no-legend 2>/dev/null || true
    echo "--- listening sockets ---"
    "${SUDO[@]}" ss -lntup 2>/dev/null || ss -lntu || true
    echo "--- docker ---"
    if command -v docker >/dev/null 2>&1; then "${SUDO[@]}" docker ps || true; else echo "docker: not installed"; fi
    echo "--- asterisk ---"
    if command -v asterisk >/dev/null 2>&1; then asterisk -V || true; else echo "asterisk: not installed"; fi
} | tee "${INVENTORY_FILE}"

if pgrep -x asterisk >/dev/null 2>&1; then
    echo "[!] Asterisk is ALREADY RUNNING on this box." >&2
    echo "    Refusing to overwrite it. Review ${INVENTORY_FILE}, then" >&2
    echo "    configure the existing instance instead (see asterisk/configs/ in the a70q repo)." >&2
    exit 1
fi

echo "=== 2/6 Installing Asterisk package ==="
export DEBIAN_FRONTEND=noninteractive
"${SUDO[@]}" apt-get update -y
if ! apt-cache policy asterisk 2>/dev/null | grep -q "Candidate: [0-9]"; then
    echo "[-] asterisk not in enabled repos; enabling universe"
    if command -v add-apt-repository >/dev/null 2>&1; then
        "${SUDO[@]}" add-apt-repository -y universe
        "${SUDO[@]}" apt-get update -y
    fi
fi
if ! apt-cache policy asterisk 2>/dev/null | grep -q "Candidate: [0-9]"; then
    echo "[!] No asterisk package candidate available. Enable the universe repo" >&2
    echo "    (Settings > Software, or: sudo add-apt-repository universe) and re-run." >&2
    exit 1
fi
"${SUDO[@]}" apt-get install -y asterisk

echo "=== 3/6 Backing up any existing config ==="
if [ -d /etc/asterisk ] && [ -n "$(ls -A /etc/asterisk 2>/dev/null)" ]; then
    "${SUDO[@]}" tar -czf "${BACKUP_FILE}" -C /etc asterisk
    echo "[-] Previous /etc/asterisk backed up to ${BACKUP_FILE}"
fi

echo "=== 4/6 Writing SIP configuration ==="
PUBLIC_IP="${PUBLIC_IP:-}"
if [ -z "${PUBLIC_IP}" ]; then
    PUBLIC_IP="$(curl -fsS --max-time 5 https://api.ipify.org 2>/dev/null || true)"
fi
if [ -z "${PUBLIC_IP}" ]; then
    PUBLIC_IP="$(hostname -I 2>/dev/null | awk '{print $1}')"
fi
if [ -z "${PUBLIC_IP}" ]; then
    echo "[!] Could not determine public IP; set PUBLIC_IP=... and re-run." >&2
    exit 1
fi

gen_password() {
    if command -v openssl >/dev/null 2>&1; then
        openssl rand -hex 16
    else
        head -c 32 /dev/urandom | od -An -tx1 | tr -d ' \n'
    fi
}
PHONE1_PASSWORD="${PHONE1_PASSWORD:-$(gen_password)}"
PHONE2_PASSWORD="${PHONE2_PASSWORD:-$(gen_password)}"
PHONE1_USER="phone1"
PHONE2_USER="phone2"

umask 077
{
    echo "phone1_user=${PHONE1_USER}"
    echo "phone1_password=${PHONE1_PASSWORD}"
    echo "phone2_user=${PHONE2_USER}"
    echo "phone2_password=${PHONE2_PASSWORD}"
    echo "sip_domain=${PUBLIC_IP}"
    echo "sip_port=5060"
} > "${SECRETS_FILE}"
umask 022
echo "[-] Credentials written to ${SECRETS_FILE} (mode 600)"

writecfg() {
    # $1 = destination path, stdin = content
    local dest="$1"
    "${SUDO[@]}" tee "${dest}" >/dev/null
    "${SUDO[@]}" chmod 0640 "${dest}" || true
}

writecfg /etc/asterisk/pjsip.conf <<EOF
; Generated by scripts/install_vps_asterisk.sh for a70q SIP testing.
; Endpoints are authenticated; guest calls are not accepted.
[transport-udp]
type=transport
protocol=udp
bind=0.0.0.0:5060
external_signaling_address=${PUBLIC_IP}
external_signaling_port=5060
external_media_address=${PUBLIC_IP}

[phone1]
type=auth
auth_type=userpass
username=${PHONE1_USER}
password=${PHONE1_PASSWORD}

[phone1]
type=aor
max_contacts=1
remove_existing=yes

[phone1]
type=endpoint
context=from-internal
disallow=all
allow=ulaw
allow=alaw
auth=phone1
aors=phone1
direct_media=no
rtcp_mux=yes

[phone2]
type=auth
auth_type=userpass
username=${PHONE2_USER}
password=${PHONE2_PASSWORD}

[phone2]
type=aor
max_contacts=1
remove_existing=yes

[phone2]
type=endpoint
context=from-internal
disallow=all
allow=ulaw
allow=alaw
auth=phone2
aors=phone2
direct_media=no
rtcp_mux=yes
EOF

writecfg /etc/asterisk/extensions.conf <<'EOF'
; Test dialplan: 100 = echo test, 1001 -> phone1, 1002 -> phone2
[general]
static=yes
writeprotect=yes

[from-internal]
exten => 100,1,Answer()
exten => 100,n,Echo()
exten => 100,n,Hangup()

exten => 1001,1,Dial(PJSIP/phone1,30)
exten => 1001,n,Hangup()

exten => 1002,1,Dial(PJSIP/phone2,30)
exten => 1002,n,Hangup()
EOF

writecfg /etc/asterisk/rtp.conf <<'EOF'
[general]
rtpstart=10000
rtpend=20000
EOF

# chan_sip must stay off: everything here is PJSIP on 5060/udp.
if [ -f /etc/asterisk/modules.conf ]; then
    if ! grep -q "^noload => chan_sip.so" /etc/asterisk/modules.conf; then
        echo "noload => chan_sip.so" | "${SUDO[@]}" tee -a /etc/asterisk/modules.conf >/dev/null
    fi
fi

echo "=== 5/6 Firewall (only if ufw already active) ==="
if command -v ufw >/dev/null 2>&1 && "${SUDO[@]}" ufw status 2>/dev/null | grep -q "^Status: active"; then
    "${SUDO[@]}" ufw allow 5060/udp comment "Asterisk SIP"
    "${SUDO[@]}" ufw allow 10000:20000/udp comment "Asterisk RTP"
    echo "[-] ufw rules added"
else
    echo "[-] ufw not active; leaving host firewall untouched"
fi

echo "=== 6/6 Starting Asterisk and verifying ==="
if systemctl cat asterisk >/dev/null 2>&1; then
    "${SUDO[@]}" systemctl enable asterisk >/dev/null 2>&1 || true
    "${SUDO[@]}" systemctl restart asterisk
else
    "${SUDO[@]}" systemctl stop asterisk 2>/dev/null || true
    "${SUDO[@]}" asterisk -c
    echo "[!] Started Asterisk in foreground console mode (no systemd unit found)"
    echo "    It will stop when you exit this script session."
    exit 0
fi

for _ in $(seq 1 15); do
    if "${SUDO[@]}" asterisk -rx "core show version" >/dev/null 2>&1; then
        break
    fi
    sleep 2
done
"${SUDO[@]}" asterisk -rx "core show version"
echo "--- endpoints ---"
"${SUDO[@]}" asterisk -rx "pjsip show endpoints" || true
echo "--- listening ---"
"${SUDO[@]}" ss -lnup 2>/dev/null | grep 5060 || ss -lnup | grep 5060 || true

cat <<SUMMARY

=== DONE ===
Server (domain for Linphone): ${PUBLIC_IP}
Port: 5060 (UDP)   RTP: UDP 10000-20000

Phone 1 (your A70):  user=${PHONE1_USER}  password=${PHONE1_PASSWORD}
Phone 2 (test ext): user=${PHONE2_USER}  password=${PHONE2_PASSWORD}
Credentials also saved in: ${SECRETS_FILE}
Pre-install inventory saved in: ${INVENTORY_FILE}

Linphone setup: add SIP account -> username/password above,
domain=${PUBLIC_IP}, transport UDP, port 5060.
Dial 100 (echo test), 1001 or 1002 to test calls.

IMPORTANT (AWS Lightsail): also open UDP 5060 and UDP 10000-20000
in the Lightsail web console under Networking > Firewall Rules,
or the phone will not be able to register.

SUMMARY
