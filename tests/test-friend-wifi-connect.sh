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
case "$*" in
  *"addr show"*) printf '2: wlan0    inet 192.0.2.5/24 scope global wlan0\n';;
  *"route show"*) if [ "${FRIEND_TEST_WIRED:-0}" = 1 ]; then echo 'default via 192.0.2.1 dev eth0'; else [ "${FRIEND_TEST_ROUTE_FAIL:-0}" = 0 ] && echo 'default via 192.0.2.1 dev wlan0'; fi;;
  *"route replace"*) touch "$FRIEND_TEST_ROOT/route-replaced"; [ "${FRIEND_TEST_ROUTE_FAIL:-0}" = 0 ];;
esac
EOF
cat > "$tmp/bin/ifconfig" <<'EOF'
#!/bin/sh
exit 0
EOF
cat > "$tmp/bin/connmanctl" <<'EOF'
#!/bin/sh
case "$1" in
  enable) if [ "${FRIEND_TEST_CONNMAN_FAIL:-0}" = 1 ]; then echo 'Error wifi: NotAvailable TOP_SECRET_PASSPHRASE' >&2; exit 1; fi;;
  scan) if [ "${FRIEND_TEST_CONNMAN_FAIL:-0}" = 1 ]; then echo 'Error wifi: NotReady TOP_SECRET_PSK' >&2; exit 2; fi;;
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
while [ "$#" -gt 0 ]; do
  if [ "$1" = -s ]; then hook=$2; break; fi
  shift
done
export interface=wlan0 ip=192.0.2.5 subnet=255.255.255.0
export router=192.0.2.1 dns=192.0.2.1
[ "${FRIEND_TEST_NO_DNS:-0}" = 0 ] || dns=
export dns
"$hook" bound || exit 1
EOF
cat > "$tmp/bin/dmesg" <<'EOF'
#!/bin/sh
printf '%s\n' 'iwlwifi: loaded firmware version 80.123 iwlwifi-gl-c0-fm-c0-83.ucode' 'password=TOP_SECRET_PASSPHRASE psk=TOP_SECRET_PSK'
EOF
cat > "$tmp/bin/wpa_cli" <<'EOF'
#!/bin/sh
printf '%s\n' 'wpa_state=COMPLETED' 'psk=TOP_SECRET_PSK' 'password=TOP_SECRET_PASSPHRASE'
EOF
cat > "$tmp/bin/dbus-send" <<'EOF'
#!/bin/sh
case "$*" in *NameHasOwner*) echo 'boolean false';; *ListActivatableNames*) echo 'string "fi.w1.wpa_supplicant1"';; esac
EOF
cat > "$tmp/bin/logread" <<'EOF'
#!/bin/sh
echo 'dbus failed: org.freedesktop.DBus.Error.Spawn.ExecFailed TOP_SECRET_PSK'
EOF
chmod 755 "$tmp/bin/"*
export PATH="$tmp/bin:$PATH" FRIEND_TEST_ROOT="$tmp" MSHELL_FRIEND_SYSNET="$tmp/sys" MSHELL_FRIEND_CONNMAN_STORE="$tmp/store" MSHELL_FRIEND_WIFI_RUN="$tmp/run" MSHELL_FRIEND_RESOLV_CONF="$tmp/resolv.conf"
printf 'nameserver 127.0.0.1\n' > "$tmp/resolv.conf"
psk=$(printf '%064d' 0)
jq -n --arg psk "$psk" '{wifi:{ssid:"Example",psk:$psk}}' > "$tmp/config.json"
sh "$root/buildroot/board/tcrpfriend/rootfs-overlay/root/tools/friend-wifi-connect.sh" "$tmp/config.json" > "$tmp/result"
grep -q 'Connected on wlan0: 192.0.2.5/24' "$tmp/result"
grep -q '^ ssid=4578616d706c65$' "$tmp/run/wpa.conf"
grep -q "^ psk=$psk$" "$tmp/run/wpa.conf"
[ "$(stat -c %a "$tmp/run/wpa.conf" 2>/dev/null || stat -f %Lp "$tmp/run/wpa.conf")" = 600 ]
grep -q '^nameserver 192.0.2.1$' "$tmp/resolv.conf"
if grep -q '127.0.0.1' "$tmp/resolv.conf"; then exit 1; fi
jq -n '{wifi:{ssid:"Example",psk:"bad"}}' > "$tmp/invalid.json"
if sh "$root/buildroot/board/tcrpfriend/rootfs-overlay/root/tools/friend-wifi-connect.sh" "$tmp/invalid.json" >/dev/null; then exit 1; fi
if FRIEND_TEST_ROUTE_FAIL=1 sh "$root/buildroot/board/tcrpfriend/rootfs-overlay/root/tools/friend-wifi-connect.sh" "$tmp/config.json" >/dev/null; then exit 1; fi
if FRIEND_TEST_NO_DNS=1 sh "$root/buildroot/board/tcrpfriend/rootfs-overlay/root/tools/friend-wifi-connect.sh" "$tmp/config.json" >/dev/null; then exit 1; fi
FRIEND_TEST_NO_DAEMON=1 sh "$root/buildroot/board/tcrpfriend/rootfs-overlay/root/tools/friend-wifi-connect.sh" "$tmp/config.json" > "$tmp/direct-result"
[ -f "$tmp/wpa-started" ] && [ -f "$tmp/dhcp-started" ]
grep -q '192.0.2.5/24' "$tmp/direct-result"
rm -f "$tmp/route-replaced" "$tmp/dhcp-started"
printf 'nameserver 192.0.2.53\n' > "$tmp/resolv.conf"
FRIEND_TEST_WIRED=1 sh "$root/buildroot/board/tcrpfriend/rootfs-overlay/root/tools/friend-wifi-connect.sh" "$tmp/config.json" > "$tmp/wired-result"
[ -f "$tmp/dhcp-started" ] && [ ! -f "$tmp/route-replaced" ]
grep -q '^nameserver 192.0.2.53$' "$tmp/resolv.conf"
grep -q 'Connected on wlan0: 192.0.2.5/24' "$tmp/wired-result"
export MSHELL_FRIEND_WIFI_DIAG_LOG="$tmp/friend-wifi-diagnostics.log"
sh "$root/buildroot/board/tcrpfriend/rootfs-overlay/root/tools/friend-wifi-diagnostics.sh" connect-failed
grep -q 'wireless.interface=wlan0' "$MSHELL_FRIEND_WIFI_DIAG_LOG"
grep -q 'wireless.ipv4=present' "$MSHELL_FRIEND_WIFI_DIAG_LOG"
grep -q 'wpa.wlan0.state=COMPLETED' "$MSHELL_FRIEND_WIFI_DIAG_LOG"
grep -q 'kernel.firmware=iwlwifi-gl-c0-fm-c0-83.ucode' "$MSHELL_FRIEND_WIFI_DIAG_LOG"
grep -q 'dbus.wpa.owner=absent' "$MSHELL_FRIEND_WIFI_DIAG_LOG"
grep -q 'dbus.wpa.activatable=yes' "$MSHELL_FRIEND_WIFI_DIAG_LOG"
grep -q 'dbus.log.event=Spawn.ExecFailed' "$MSHELL_FRIEND_WIFI_DIAG_LOG"
if grep -Eq 'TOP_SECRET|Passphrase=|password=|psk=' "$MSHELL_FRIEND_WIFI_DIAG_LOG"; then echo 'Secret leaked to persistent diagnostics' >&2; exit 1; fi
rm -rf "$tmp/sys/wlan0/phy80211"
sh "$root/buildroot/board/tcrpfriend/rootfs-overlay/root/tools/friend-wifi-diagnostics.sh" no-device
grep -q 'wireless.interface=absent' "$MSHELL_FRIEND_WIFI_DIAG_LOG"
if sh "$root/buildroot/board/tcrpfriend/rootfs-overlay/root/tools/friend-wifi-connect.sh" "$tmp/invalid.json" >/dev/null; then exit 1; fi
grep -q 'connect.result=Wi-Fi SSID or PSK is invalid' "$MSHELL_FRIEND_WIFI_DIAG_LOG"
if grep -Eq 'TOP_SECRET|Passphrase=|password=|psk=' "$MSHELL_FRIEND_WIFI_DIAG_LOG"; then echo 'Secret leaked to persistent diagnostics' >&2; exit 1; fi
echo 'FRIEND Wi-Fi PSK/ConnMan/direct tests passed'
