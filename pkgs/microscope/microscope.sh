# Show the live picture from an "HD-Microscope-xxxx" Wi-Fi microscope.
# Joins its network, plays the feed, then restores the previous Wi-Fi.
# Extra arguments are passed to mpv.

profile=microscope
ssid_prefix=HD-Microscope-
address=192.168.34.1
port=8080

die() {
  echo "microscope: $*" >&2
  exit 1
}

command -v nmcli >/dev/null || die "nmcli not found, NetworkManager is required"

device=$(nmcli -t -f DEVICE,TYPE device | awk -F: '$2 == "wifi" && !d { d = $1 } END { print d }')
[ -n "$device" ] || die "no Wi-Fi device found"

find_ssid() {
  nmcli -t -f SSID device wifi list ifname "$device" --rescan yes 2>/dev/null |
    awk -v p="$ssid_prefix" 'index($0, p) == 1 && !s { s = $0 } END { print s }'
}

echo "Looking for the microscope..."
ssid=
for _ in 1 2 3 4 5 6; do
  ssid=$(find_ssid || true)
  [ -z "$ssid" ] || break
  sleep 4
done
[ -n "$ssid" ] || die "no $ssid_prefix* network found, is the microscope switched on?"

previous=$(nmcli -g GENERAL.CON-UUID device show "$device")

if ! nmcli connection show "$profile" >/dev/null 2>&1; then
  nmcli connection add type wifi con-name "$profile" ssid "$ssid" >/dev/null
fi
# Never let the microscope take over the default route or DNS.
nmcli connection modify "$profile" \
  802-11-wireless.ssid "$ssid" \
  connection.autoconnect no \
  ipv4.never-default yes \
  ipv4.ignore-auto-dns yes \
  ipv6.method disabled

profile_uuid=$(nmcli -g connection.uuid connection show "$profile")

restore() {
  if [ "$previous" = "$profile_uuid" ]; then
    return # Already on the microscope when we started.
  fi
  echo "Restoring Wi-Fi..."
  if [ -n "$previous" ]; then
    nmcli -w 20 connection up "$previous" ifname "$device" >/dev/null ||
      echo "microscope: could not restore the previous Wi-Fi connection" >&2
  else
    nmcli connection down "$profile" >/dev/null 2>&1 || true
  fi
}
trap restore EXIT

echo "Connecting to $ssid..."
nmcli -w 25 connection up "$profile" ifname "$device" >/dev/null

# The feed is raw H.264 at about 20 fps with no timestamps, so show each frame
# as it arrives.
mpv \
  --no-config \
  --profile=low-latency \
  --untimed \
  --no-correct-pts \
  --container-fps-override=20 \
  --demuxer-lavf-format=h264 \
  --force-window=yes \
  --title=Microscope \
  --screenshot-template='microscope-%tF-%tH%tM%tS' \
  "$@" \
  "tcp://$address:$port"
