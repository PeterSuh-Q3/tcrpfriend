#!/usr/bin/env bash
set -euo pipefail
root=$(cd "$(dirname "$0")/.." && pwd)
tmp=$(mktemp -d /tmp/friend-wifi-connect-test.XXXXXX)
trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/bin" "$tmp/sys/wlan0/phy80211" "$tmp/store" "$tmp/run"
printf '00:11:22:33:44:55\n' > "$tmp/sys/wlan0/address"
printf '1\n' > "$tmp/sys/wlan0/carrier"
cat > "$tmp/bin/id" <<'EOF'
#!/bin/sh
echo 0
EOF
cat > "$tmp/bin/pidof" <<'EOF'
#!/bin/sh
case "$1" in
  connmand) [ "${FRIEND_TEST_NO_DAEMON:-0}" = 0 ] ;;
  dhcpcd) [ "${FRIEND_TEST_EXISTING_DHCP:-0}" = 1 ] ;;
  *) exit 1 ;;
esac
EOF
cat > "$tmp/bin/sleep" <<'EOF'
#!/bin/sh
exit 0
EOF
cat > "$tmp/bin/ip" <<'EOF'
#!/bin/sh
printf '2: wlan0    inet 192.0.2.5/24 scope global wlan0\n'
EOF
cat > "$tmp/bin/connmanctl" <<'EOF'
#!/bin/sh
case "$1" in
  services)
    if [ "$#" -eq 1 ]; then
      if [ "${FRIEND_TEST_WRONG_NETWORK:-0}" = 1 ]; then
        printf '  Other wifi_001122334455_4f74686572_managed_psk\n'
      else
        printf '  Example wifi_001122334455_4578616d706c65_managed_psk\n'
      fi
    elif [ -f "$FRIEND_TEST_ROOT/connected" ]; then
      printf '  State = ready\n'
    else
      printf '  State = idle\n'
    fi;;
  connect) touch "$FRIEND_TEST_ROOT/connected";;
esac
EOF
cat > "$tmp/bin/wpa_supplicant" <<'EOF'
#!/bin/sh
touch "$FRIEND_TEST_ROOT/wpa-started"
EOF
cat > "$tmp/bin/udhcpc" <<'EOF'
#!/bin/sh
touch "$FRIEND_TEST_ROOT/dhcp-started"
EOF
chmod 755 "$tmp/bin/"*
export PATH="$tmp/bin:$PATH" FRIEND_TEST_ROOT="$tmp" MSHELL_FRIEND_SYSNET="$tmp/sys" MSHELL_FRIEND_CONNMAN_STORE="$tmp/store" MSHELL_FRIEND_WIFI_RUN="$tmp/run"
psk=$(printf '%064d' 0)
jq -n --arg psk "$psk" '{wifi:{ssid:"Example",psk:$psk}}' > "$tmp/config.json"
sh "$root/buildroot/board/tcrpfriend/rootfs-overlay/root/tools/friend-wifi-connect.sh" "$tmp/config.json" > "$tmp/result"
grep -q 'Connected on wlan0: 192.0.2.5/24' "$tmp/result"
grep -q '^SSID=4578616d706c65$' "$tmp/store/mshellwifi.config"
grep -q "^Passphrase=$psk$" "$tmp/store/mshellwifi.config"
[ "$(stat -c %a "$tmp/store/mshellwifi.config" 2>/dev/null || stat -f %Lp "$tmp/store/mshellwifi.config")" = 600 ]
jq -n '{wifi:{ssid:"Example",psk:"bad"}}' > "$tmp/invalid.json"
if sh "$root/buildroot/board/tcrpfriend/rootfs-overlay/root/tools/friend-wifi-connect.sh" "$tmp/invalid.json" >/dev/null; then exit 1; fi
if FRIEND_TEST_NO_DAEMON=1 FRIEND_TEST_EXISTING_DHCP=1 sh "$root/buildroot/board/tcrpfriend/rootfs-overlay/root/tools/friend-wifi-connect.sh" "$tmp/config.json" >/dev/null; then exit 1; fi
FRIEND_TEST_NO_DAEMON=1 sh "$root/buildroot/board/tcrpfriend/rootfs-overlay/root/tools/friend-wifi-connect.sh" "$tmp/config.json" > "$tmp/direct-result"
[ -f "$tmp/wpa-started" ] && [ -f "$tmp/dhcp-started" ]
grep -q '192.0.2.5/24' "$tmp/direct-result"
if FRIEND_TEST_WRONG_NETWORK=1 sh "$root/buildroot/board/tcrpfriend/rootfs-overlay/root/tools/friend-wifi-connect.sh" "$tmp/config.json" >/dev/null; then echo 'Wrong AP accepted' >&2; exit 1; fi
echo 'FRIEND Wi-Fi PSK/ConnMan/direct tests passed'
