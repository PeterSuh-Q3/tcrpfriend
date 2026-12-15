#!/usr/bin/env bash
set -eu
root=$(cd "$(dirname "$0")/.." && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/bin" "$tmp/sys/wlan0/phy80211/rfkill0" "$tmp/run" "$tmp/store"
printf '1\n' > "$tmp/sys/wlan0/carrier"
printf '1\n' > "$tmp/sys/wlan0/phy80211/rfkill0/soft"
printf '0\n' > "$tmp/sys/wlan0/phy80211/rfkill0/hard"
for cmd in id ip wpa_supplicant udhcpc sleep; do
  printf '#!/bin/sh\n' > "$tmp/bin/$cmd"
done
printf 'echo 0\n' >> "$tmp/bin/id"
printf 'case "$*" in *addr*) echo "2: wlan0 inet 192.0.2.5/24";; *"route show"*) echo "default via 192.0.2.1 dev wlan0";; esac\n' >> "$tmp/bin/ip"
printf '#!/bin/sh\nexit 0\n' > "$tmp/bin/ifconfig"
cat > "$tmp/bin/udhcpc" <<'EOF'
#!/bin/sh
while [ "$#" -gt 0 ]; do
  if [ "$1" = -s ]; then hook=$2; break; fi
  shift
done
export interface=wlan0 ip=192.0.2.5 subnet=255.255.255.0 router=192.0.2.1 dns=192.0.2.1
"$hook" bound
EOF
chmod +x "$tmp/bin/"*
export PATH="$tmp/bin:$PATH" MSHELL_FRIEND_SYSNET="$tmp/sys" MSHELL_FRIEND_WIFI_RUN="$tmp/run" MSHELL_FRIEND_CONNMAN_STORE="$tmp/store" MSHELL_FRIEND_WIFI_DIAG_LOG="$tmp/diag" MSHELL_FRIEND_RESOLV_CONF="$tmp/resolv.conf"
jq -n --arg psk "$(printf '%064d' 0)" '{wifi:{ssid:"Example",psk:$psk}}' > "$tmp/config"
script="$root/buildroot/board/tcrpfriend/rootfs-overlay/root/tools/friend-wifi-connect.sh"
sh "$script" "$tmp/config" >/dev/null
[ "$(cat "$tmp/sys/wlan0/phy80211/rfkill0/soft")" = 0 ]
printf '1\n' > "$tmp/sys/wlan0/phy80211/rfkill0/hard"
if sh "$script" "$tmp/config" > "$tmp/out"; then echo 'hardware block accepted' >&2; exit 1; fi
grep -q 'hardware blocked' "$tmp/out"
echo 'RF-kill soft unblock and hardware block tests passed'
