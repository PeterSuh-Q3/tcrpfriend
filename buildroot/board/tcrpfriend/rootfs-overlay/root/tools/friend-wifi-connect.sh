#!/bin/sh
# FRIEND Wi-Fi: wired first; WPA and DHCP are scoped to wireless only.
set -u
set +x
umask 077
cfg=${1:-/mnt/tcrp/user_config.json}
sysnet=${MSHELL_FRIEND_SYSNET:-/sys/class/net}
store=${MSHELL_FRIEND_CONNMAN_STORE:-/var/lib/connman}
run=${MSHELL_FRIEND_WIFI_RUN:-/run/mshell-friend-wifi}
log() {
    printf '[friend-wifi] %s\n' "$*"
    # Only literal, known messages are persisted; never serialize credentials.
    case "${1:-}" in
      'Root access required'|'Wi-Fi SSID or PSK is invalid; configure Wi-Fi again'|'Existing network manager detected; refusing to start competing clients'|'Wi-Fi connection is already being prepared'|'No wireless interface detected'|'WPA or DHCP client is missing'|'Wi-Fi is hardware blocked; check the wireless switch or firmware settings'|'Cannot clear Wi-Fi software RF-kill block'|'Cannot enable wireless interface'|'WPA initialization failed'|'Wi-Fi association timed out'|'Wi-Fi DHCP failed'|'Wi-Fi DHCP returned no usable IPv4 address'|'Wi-Fi association or DHCP timed out; inspect ConnMan and firmware logs')
        diag=${MSHELL_FRIEND_WIFI_DIAG_LOG:-/mnt/tcrp/friend-wifi-diagnostics.log}
        if [ -d "${diag%/*}" ]; then printf 'connect.result=%s\n' "$1" >> "$diag" 2>/dev/null || true; fi ;;
    esac
}
[ "$(id -u)" -eq 0 ] || { log 'Root access required'; exit 1; }
jq -e '(.wifi.ssid|type)=="string" and (.wifi.ssid|utf8bytelength)>0 and (.wifi.ssid|utf8bytelength)<=32 and (.wifi.psk|type)=="string" and (.wifi.psk|length)==64 and (.wifi.psk|explode|all((.>=48 and .<=57) or (.>=65 and .<=70) or (.>=97 and .<=102)))' "$cfg" >/dev/null 2>&1 || { log 'Wi-Fi SSID or PSK is invalid; configure Wi-Fi again'; exit 1; }
backend=direct
for wired in "$sysnet"/eth*; do
    [ -e "$wired" ] || continue
    dev=${wired##*/}
    [ "$(cat "$wired/carrier" 2>/dev/null)" = 1 ] || continue
    if ip -4 -o addr show dev "$dev" 2>/dev/null | awk '$4 !~ /^169\.254\./ && $4 !~ /^127\./ {found=1} END {exit !found}'; then
        if ip route show default | grep -Eq "(^|[[:space:]])dev[[:space:]]+$dev([[:space:]]|$)"; then
            log "Wired network available on $dev; Wi-Fi not needed"
            exit 0
        fi
    fi
done
mkdir -p "$run" "$store" || exit 1
chmod 700 "$run" || exit 1
mkdir "$run/lock" 2>/dev/null || { log 'Wi-Fi connection is already being prepared'; exit 1; }
tmp=
cleanup() { [ -z "$tmp" ] || rm -f "$tmp"; rmdir "$run/lock" 2>/dev/null || true; }
trap cleanup EXIT HUP INT TERM
connman_step() {
    step=$1
    if result=$(connmanctl "$step" wifi 2>&1); then status=0; else status=$?; fi
    diag=${MSHELL_FRIEND_WIFI_DIAG_LOG:-/mnt/tcrp/friend-wifi-diagnostics.log}
    if [ -d "${diag%/*}" ]; then
        {
            printf 'connman.%s.exit=%s\n' "$step" "$status"
            # Never persist free-form command output, SSIDs or credentials.
            for token in NotSupported NotAvailable NotFound NotReady PermissionDenied InProgress AlreadyEnabled AlreadyDisabled Failed ServiceUnknown Spawn.ExecFailed Spawn.ChildExited NoReply AccessDenied Disconnected; do
                if printf '%s\n' "$result" | grep -Fqi "$token"; then printf 'connman.%s.error=%s\n' "$step" "$token"; fi
            done
        } >> "$diag" 2>/dev/null || true
    fi
    unset result
    return 0
}
iface=
count=0
while [ "$count" -lt 20 ]; do
    for phy in "$sysnet"/*/phy80211; do
        [ -e "$phy" ] || continue
        iface=${phy%/phy80211}; iface=${iface##*/}
        case "$iface" in p2p*) iface=; continue;; esac
        break
    done
    [ -z "$iface" ] || break
    sleep 1; count=$((count + 1))
done
[ -n "$iface" ] || { log 'No wireless interface detected'; exit 1; }
ssid_hex=$(jq -j '.wifi.ssid' "$cfg" | od -An -tx1 | tr -d ' \n')
psk=$(jq -r '.wifi.psk' "$cfg")
if [ "$backend" = direct ]; then
    command -v wpa_supplicant >/dev/null 2>&1 && command -v udhcpc >/dev/null 2>&1 || { log 'WPA or DHCP client is missing'; exit 1; }
    printf 'update_config=0\nnetwork={\n ssid=%s\n scan_ssid=1\n key_mgmt=WPA-PSK\n psk=%s\n}\n' "$ssid_hex" "$psk" > "$run/wpa.conf" || exit 1
    unset psk
    chmod 600 "$run/wpa.conf" || exit 1
    for rf in "$sysnet/$iface/phy80211"/rfkill*; do
        [ -d "$rf" ] || continue
        [ "$(cat "$rf/hard" 2>/dev/null)" != 1 ] || { log 'Wi-Fi is hardware blocked; check the wireless switch or firmware settings'; exit 1; }
        if [ "$(cat "$rf/soft" 2>/dev/null)" = 1 ]; then
            printf '0\n' > "$rf/soft" 2>/dev/null || { log 'Cannot clear Wi-Fi software RF-kill block'; exit 1; }
            [ "$(cat "$rf/soft" 2>/dev/null)" = 0 ] || { log 'Cannot clear Wi-Fi software RF-kill block'; exit 1; }
        fi
    done
    ip link set dev "$iface" up || { log 'Cannot enable wireless interface'; exit 1; }
    # Reuse only our own live supplicant for this interface. A stale PID file
    # alone is not evidence that the process belongs to us.
    wpa_pid=
    [ ! -r "$run/wpa.pid" ] || wpa_pid=$(cat "$run/wpa.pid")
    wpa_owned=0
    case "$wpa_pid" in
      ''|*[!0-9]*) ;;
      *)
        if [ -r "/proc/$wpa_pid/cmdline" ]; then
          wpa_args=$(tr '\0' ' ' < "/proc/$wpa_pid/cmdline")
          case "$wpa_args" in
            *wpa_supplicant*" -i $iface "*" -c $run/wpa.conf "*) wpa_owned=1 ;;
          esac
        fi ;;
    esac
    if [ "$wpa_owned" = 0 ]; then
      # Do not start a second client on an interface already managed elsewhere.
      for proc in /proc/[0-9]*/cmdline; do
        [ -r "$proc" ] || continue
        args=$(tr '\000' ' ' < "$proc" 2>/dev/null) || continue
        case "$args" in
          *wpa_supplicant*" -i $iface "*)
            log 'Existing network manager detected; refusing to start competing clients'; exit 1 ;;
        esac
      done
      wpa_supplicant -B -D nl80211 -i "$iface" -c "$run/wpa.conf" -P "$run/wpa.pid" >/dev/null 2>&1 || { log 'WPA initialization failed'; exit 1; }
    fi
    count=0
    while [ "$count" -lt 30 ]; do
        [ "$(cat "$sysnet/$iface/carrier" 2>/dev/null)" != 1 ] || break
        sleep 2; count=$((count + 1))
    done
    [ "$count" -lt 30 ] || { log 'Wi-Fi association timed out'; exit 1; }
    cat > "$run/dhcp-hook" <<'HOOK'
#!/bin/sh
case "$1" in
  deconfig) ifconfig "$interface" 0.0.0.0 ;;
  bound|renew)
    [ -n "${ip:-}" ] || exit 1
    ifconfig "$interface" "$ip" netmask "${subnet:-255.255.255.0}" up || exit 1
    set -- ${router:-}
    [ -n "${1:-}" ] && [ -n "${dns:-}" ] || exit 1
    ip route replace default via "$1" dev "$interface" || exit 1
    # ConnMan may leave a localhost resolver even when it owns no Wi-Fi
    # service. Use the DHCP-provided DNS independently of the route.
    { for server in $dns; do printf 'nameserver %s\n' "$server"; done; } > "${MSHELL_FRIEND_RESOLV_CONF:-/etc/resolv.conf}" || exit 1
    : > "${MSHELL_FRIEND_WIFI_RUN:-/run/mshell-friend-wifi}/dhcp-bound"
    ;;
esac
HOOK
    chmod 700 "$run/dhcp-hook" || exit 1
    # Discard the previous lease marker; never accept a stale address as success.
    [ ! -e "$run/dhcp-bound" ] || rm -f "$run/dhcp-bound"
    export MSHELL_FRIEND_WIFI_RUN="$run"
    udhcpc -n -q -t 5 -T 3 -i "$iface" -s "$run/dhcp-hook" >/dev/null 2>&1 || { log 'Wi-Fi DHCP failed'; exit 1; }
    address=$(ip -4 -o addr show dev "$iface" 2>/dev/null | awk '$4 !~ /^169\.254\./ {print $4; exit}')
    [ -n "$address" ] || { log 'Wi-Fi DHCP returned no usable IPv4 address'; exit 1; }
    [ -f "$run/dhcp-bound" ] || { log 'Wi-Fi DHCP failed'; exit 1; }
    ip -4 route show default dev "$iface" | grep -q '^default ' || { log 'Wi-Fi DHCP failed'; exit 1; }
    grep -q '^nameserver[[:space:]]' "${MSHELL_FRIEND_RESOLV_CONF:-/etc/resolv.conf}" 2>/dev/null || { log 'Wi-Fi DHCP failed'; exit 1; }
    log "Connected on $iface: $address"; exit 0
fi
tmp=$(mktemp "$store/.mshell-wifi.XXXXXX") || exit 1
printf '[service_mshellwifi]\nType=wifi\nSSID=%s\nSecurity=psk\nPassphrase=%s\n' "$ssid_hex" "$psk" > "$tmp" || exit 1
unset psk
chmod 600 "$tmp" && mv -f "$tmp" "$store/mshellwifi.config" || exit 1
tmp=
connman_step enable
connman_step scan
count=0
while [ "$count" -lt 30 ]; do
    services=$(connmanctl services 2>/dev/null | awk '{print $NF}')
    for phy in "$sysnet"/*/phy80211; do
        [ -e "$phy" ] || continue
        device=${phy%/phy80211}; device=${device##*/}
        case "$device" in p2p*) continue;; esac
        address=$(ip -4 -o addr show dev "$device" 2>/dev/null | awk '$4 !~ /^169\.254\./ {print $4; exit}')
        mac=$(tr -d ':' < "$sysnet/$device/address" 2>/dev/null | tr 'A-F' 'a-f') || mac=
        [ -n "$address" ] && [ -n "$mac" ] || continue
        for service in $services; do
            case "$service" in
                "wifi_${mac}_${ssid_hex}_managed_psk")
                    if connmanctl services "$service" 2>/dev/null | grep -Eq 'State[[:space:]]*=[[:space:]]*(ready|online)'; then
                        log "Connected on $device: $address"; exit 0
                    fi;;
            esac
        done
    done
    if [ $((count % 5)) -eq 0 ]; then
        for service in $services; do
            case "$service" in wifi_*_"${ssid_hex}"_managed_psk) connmanctl connect "$service" >/dev/null 2>&1 || true;; esac
        done
    fi
    sleep 2; count=$((count + 1))
done
log 'Wi-Fi association or DHCP timed out; inspect ConnMan and firmware logs'
exit 1
