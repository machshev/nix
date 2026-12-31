#!/usr/bin/env bash
# Enroll the home gateway (a GL.iNet GL-MT2500 running OpenWrt) into the
# mccorrie nebula overlay, as gateway.mesh.
#
#   nix shell nixpkgs#nebula -c ./scripts/nebula-enroll-gateway.sh [ssh-target]
#
# The gateway is not Nix-managed, so this script owns its nebula install. It is
# safe to re-run: the key is kept, the certificate is re-signed and the service
# restarted. That is also how to upgrade nebula or repair the install.
#
# The private key is generated on the gateway and never leaves it; only the
# public half is fetched for signing. Signing needs the nebula CA key, which is
# sops-encrypted to the YubiKeys, so run this from a terminal where the PIN
# prompt can reach you.
#
# The gateway also routes the home LAN: overlay members reach any LAN address
# through it while away, including devices that cannot run nebula. Clients learn
# the route from the node table in modules/nixos/nebula.nix. This is one-way:
# LAN devices are not given access to the overlay.
set -euo pipefail

REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$REPO"

TARGET="${1:-root@10.140.0.1}"

# Address, group and LAN must agree with the node table in modules/nixos/nebula.nix.
NAME="gateway"
IP="10.42.0.2"
LAN="10.140.0.0/16"
CERT_GROUPS="servers" # not GROUPS: bash reserves it and ignores assignments

NEBULA_VERSION="v1.10.3" # same as the lighthouse
NEBULA_SHA256="69b2764b0c27b04e4f3fb47764cf330555beb5a49e62e045ed5f208a14341343"

command -v nebula-cert >/dev/null || {
  echo "error: nebula-cert not found; run via: nix shell nixpkgs#nebula -c $0" >&2
  exit 1
}

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
chmod 700 "$TMP"
mkdir "$TMP/dist" "$TMP/push"

echo "==> downloading nebula $NEBULA_VERSION (arm64)"
curl -fsSL -o "$TMP/nebula.tar.gz" \
  "https://github.com/slackhq/nebula/releases/download/$NEBULA_VERSION/nebula-linux-arm64.tar.gz"
echo "$NEBULA_SHA256  $TMP/nebula.tar.gz" | sha256sum -c --quiet
tar -xzf "$TMP/nebula.tar.gz" -C "$TMP/dist" nebula nebula-cert

echo "==> preparing key on $TARGET"
# Files go over as a tar stream: dropbear has no sftp server for scp to use.
tar -C "$TMP/dist" -czf - nebula nebula-cert | ssh "$TARGET" '
  set -e
  umask 077
  rm -rf /tmp/nebula-install
  mkdir -p /tmp/nebula-install /etc/nebula
  tar -xzf - -C /tmp/nebula-install
  if [ ! -s /etc/nebula/host.key ] || [ ! -s /etc/nebula/host.pub ]; then
    rm -f /etc/nebula/host.key /etc/nebula/host.pub
    /tmp/nebula-install/nebula-cert keygen \
      -out-key /etc/nebula/host.key -out-pub /etc/nebula/host.pub
  fi
'
ssh "$TARGET" cat /etc/nebula/host.pub >"$TMP/host.pub"

echo "==> decrypting CA key (PIN + touch)"
sops --decrypt --input-type binary --output-type binary \
  secrets/nebula/ca.key.enc >"$TMP/ca.key"

echo "==> signing certificate for $NAME ($IP, groups=$CERT_GROUPS, routes $LAN)"
nebula-cert sign \
  -ca-crt secrets/nebula/ca.crt \
  -ca-key "$TMP/ca.key" \
  -in-pub "$TMP/host.pub" \
  -name "$NAME" \
  -networks "$IP/24" \
  -unsafe-networks "$LAN" \
  -groups "$CERT_GROUPS" \
  -out-crt "$TMP/push/host.crt"
rm -f "$TMP/ca.key"

cp secrets/nebula/ca.crt "$TMP/push/ca.crt"

# Matches modules/nixos/nebula.nix: same lighthouse, port and open firewall,
# because membership of the overlay is the trust boundary.
cat >"$TMP/push/config.yml" <<'CONFIG'
pki:
  ca: /etc/nebula/ca.crt
  cert: /etc/nebula/host.crt
  key: /etc/nebula/host.key

static_host_map:
  "10.42.0.1": ["anan.mccorrie.com:4242"]

lighthouse:
  am_lighthouse: false
  interval: 60
  hosts:
    - "10.42.0.1"

listen:
  host: 0.0.0.0
  port: 4242

punchy:
  punch: true
  respond: true

relay:
  am_relay: false
  use_relays: true
  relays:
    - "10.42.0.1"

tun:
  disabled: false
  dev: tun.mccorrie

firewall:
  outbound:
    - port: any
      proto: any
      host: any
  inbound:
    - port: any
      proto: any
      host: any
    # Rules cover only the node itself unless told otherwise; this one admits
    # traffic being routed to the LAN.
    - port: any
      proto: any
      host: any
      local_cidr: 10.140.0.0/16
CONFIG

# respawn retry=0 means never give up. The router has no battery-backed clock,
# so nebula can reject its own certificate as not yet valid until NTP has run.
cat >"$TMP/push/nebula.init" <<'INIT'
#!/bin/sh /etc/rc.common

START=99
STOP=10
USE_PROCD=1

start_service() {
	procd_open_instance
	procd_set_param command /usr/bin/nebula -config /etc/nebula/config.yml
	procd_set_param respawn 3600 10 0
	procd_set_param stdout 1
	procd_set_param stderr 1
	procd_close_instance
}
INIT

echo "==> installing"
tar -C "$TMP/push" -czf - . | ssh "$TARGET" '
  set -e
  umask 077
  S=/tmp/nebula-install
  tar -xzf - -C $S

  cp $S/ca.crt $S/host.crt $S/config.yml /etc/nebula/
  $S/nebula -test -config /etc/nebula/config.yml

  # Rename into place: a running binary cannot be written to.
  cp $S/nebula /usr/bin/nebula.new
  chmod 0755 /usr/bin/nebula.new
  mv /usr/bin/nebula.new /usr/bin/nebula
  cp $S/nebula.init /etc/init.d/nebula
  chmod 0755 /etc/init.d/nebula
  rm -rf $S

  # Overlay members may reach the gateway and the LAN behind it. Nothing is
  # opened on wan: punching out to the lighthouse is enough.
  uci -q delete firewall.mccorrie || true
  uci set firewall.mccorrie=zone
  uci set firewall.mccorrie.name=mccorrie
  uci add_list firewall.mccorrie.device=tun.mccorrie
  uci set firewall.mccorrie.input=ACCEPT
  uci set firewall.mccorrie.output=ACCEPT
  uci set firewall.mccorrie.forward=REJECT

  uci -q delete firewall.mccorrie_lan || true
  uci set firewall.mccorrie_lan=forwarding
  uci set firewall.mccorrie_lan.src=mccorrie
  uci set firewall.mccorrie_lan.dest=lan

  # LAN hosts that are overlay members themselves would answer an overlay
  # address over their own tunnel, where the reply is dropped. Masquerading
  # makes every reply come back through here.
  uci -q delete firewall.mccorrie_nat || true
  uci set firewall.mccorrie_nat=nat
  uci set firewall.mccorrie_nat.name=mccorrie-lan
  uci set firewall.mccorrie_nat.src=lan
  uci set firewall.mccorrie_nat.src_ip=10.42.0.0/24
  uci add_list firewall.mccorrie_nat.proto=all
  uci set firewall.mccorrie_nat.target=MASQUERADE

  # A roaming node also knows the LAN addresses of its peers. Without this it
  # could build its tunnel to them inside the tunnel to the gateway.
  uci -q delete firewall.mccorrie_nest || true
  uci set firewall.mccorrie_nest=rule
  uci set firewall.mccorrie_nest.name=mccorrie-no-nested-nebula
  uci set firewall.mccorrie_nest.src=mccorrie
  uci set firewall.mccorrie_nest.dest=lan
  uci add_list firewall.mccorrie_nest.proto=udp
  uci set firewall.mccorrie_nest.dest_port=4242
  uci set firewall.mccorrie_nest.target=DROP
  uci commit firewall
  /etc/init.d/firewall reload >/dev/null 2>&1

  # Survive firmware upgrades that keep settings.
  for f in /etc/nebula/ /usr/bin/nebula /etc/init.d/nebula /etc/rc.d/S99nebula /etc/rc.d/K10nebula; do
    grep -qxF "$f" /etc/sysupgrade.conf || echo "$f" >>/etc/sysupgrade.conf
  done

  /etc/init.d/nebula enable
  /etc/init.d/nebula restart
  sleep 5
  logread -e nebula | tail -n 15
  ip addr show tun.mccorrie
  echo "-- firewall"
  iptables-save | grep -E "mccorrie|10.42.0.0/24"
    ping -c 3 10.42.0.1
'

echo "==> done. $NAME is on the overlay at $IP and routes $LAN."
