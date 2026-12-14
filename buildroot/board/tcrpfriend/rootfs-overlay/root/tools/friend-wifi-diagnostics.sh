#!/bin/sh
# Persist only allowlisted diagnostic fields: never copy configuration or raw logs.
set -u
set +x
umask 077
log=${MSHELL_FRIEND_WIFI_DIAG_LOG:-/mnt/tcrp/friend-wifi-diagnostics.log}
sysnet=${MSHELL_FRIEND_SYSNET:-/sys/class/net}
stage=${1:-unknown}
case "$stage" in no-device|before-connect|connected|connect-failed|manager-conflict) ;; *) stage=unknown ;; esac
[ -d "${log%/*}" ] || exit 0
{
    printf '\n=== FRIEND Wi-Fi %s: %s ===\n' "$(date -u '+%Y-%m-%dT%H:%M:%SZ')" "$stage"
    for process in connmand dhcpcd udhcpc wpa_supplicant; do
        if pidof "$process" >/dev/null 2>&1; then printf 'process.%s=running\n' "$process"; else printf 'process.%s=absent\n' "$process"; fi
    done
    found=0
    for phy in "$sysnet"/*/phy80211; do
        [ -e "$phy" ] || continue
        iface=${phy%/phy80211}; iface=${iface##*/}
        case "$iface" in *[!a-zA-Z0-9_.-]*|'') continue ;; p2p*) continue ;; esac
        found=1
        printf 'wireless.interface=%s\n' "$iface"
        carrier=$(cat "$sysnet/$iface/carrier" 2>/dev/null || true)
        case "$carrier" in 0|1) printf 'wireless.carrier=%s\n' "$carrier" ;; *) printf 'wireless.carrier=unknown\n' ;; esac
        if ip -4 -o addr show dev "$iface" 2>/dev/null | awk '$4 !~ /^169\.254\./ {found=1} END {exit !found}'; then
            printf 'wireless.ipv4=present\n'
        else printf 'wireless.ipv4=absent\n'; fi
    done
    [ "$found" -eq 1 ] || printf 'wireless.interface=absent\n'
    if command -v wpa_cli >/dev/null 2>&1; then
        for phy in "$sysnet"/*/phy80211; do
            [ -e "$phy" ] || continue
            iface=${phy%/phy80211}; iface=${iface##*/}
            case "$iface" in *[!a-zA-Z0-9_.-]*|''|p2p*) continue ;; esac
            state=$(wpa_cli -i "$iface" status 2>/dev/null | sed -n 's/^wpa_state=//p' | head -n 1)
            case "$state" in COMPLETED|SCANNING|ASSOCIATING|ASSOCIATED|AUTHENTICATING|4WAY_HANDSHAKE|GROUP_HANDSHAKE|DISCONNECTED|INACTIVE|INTERFACE_DISABLED|DORMANT) printf 'wpa.%s.state=%s\n' "$iface" "$state" ;; esac
        done
    fi
    # Print only firmware basenames matching the expected Intel naming syntax.
    dmesg 2>/dev/null | grep -oE 'iwlwifi-[A-Za-z0-9._-]+\.(ucode|pnvm)' | sort -u | while IFS= read -r name; do printf 'kernel.firmware=%s\n' "$name"; done
    if dmesg 2>/dev/null | grep -qi 'no suitable firmware found'; then printf 'kernel.firmware_status=missing_or_incompatible\n'; fi
    if dmesg 2>/dev/null | grep -qi 'loaded firmware version'; then printf 'kernel.firmware_status=loaded\n'; fi
    # Query D-Bus without activating the service or printing arbitrary output.
    if command -v dbus-send >/dev/null 2>&1; then
        if reply=$(dbus-send --system --print-reply --reply-timeout=3000 --dest=org.freedesktop.DBus /org/freedesktop/DBus org.freedesktop.DBus.NameHasOwner string:fi.w1.wpa_supplicant1 2>&1); then
            case "$reply" in *'boolean true'*) printf 'dbus.wpa.owner=present\n' ;; *'boolean false'*) printf 'dbus.wpa.owner=absent\n' ;; *) printf 'dbus.wpa.owner=unknown\n' ;; esac
        else
            printf 'dbus.wpa.owner=query_failed\n'
            for token in ServiceUnknown Spawn.ExecFailed Spawn.ChildExited NoReply AccessDenied Disconnected; do
                if printf '%s\n' "$reply" | grep -Fqi "$token"; then printf 'dbus.query.error=%s\n' "$token"; fi
            done
        fi
        if reply=$(dbus-send --system --print-reply --reply-timeout=3000 --dest=org.freedesktop.DBus /org/freedesktop/DBus org.freedesktop.DBus.ListActivatableNames 2>&1); then
            if printf '%s\n' "$reply" | grep -Fq '"fi.w1.wpa_supplicant1"'; then printf 'dbus.wpa.activatable=yes\n'; else printf 'dbus.wpa.activatable=no\n'; fi
        else printf 'dbus.wpa.activatable=query_failed\n'; fi
        unset reply
    else printf 'dbus.query=unavailable\n'; fi
    if [ -r /usr/share/dbus-1/system-services/fi.w1.wpa_supplicant1.service ]; then printf 'dbus.wpa.service_file=present\n'; else printf 'dbus.wpa.service_file=absent\n'; fi
    if [ -x /usr/sbin/wpa_supplicant ]; then printf 'dbus.wpa.executable=present\n'; else printf 'dbus.wpa.executable=absent\n'; fi
    # BusyBox syslog retains activation failures; persist recognized codes only.
    if command -v logread >/dev/null 2>&1; then
        dbus_events=$(logread 2>/dev/null | grep -Ei 'dbus|wpa_supplicant' | tail -100 || true)
        for token in ServiceUnknown Spawn.ExecFailed Spawn.ChildExited NoReply AccessDenied Disconnected 'Failed to activate service' 'Failed to execute program' 'exited with status'; do
            if printf '%s\n' "$dbus_events" | grep -Fqi "$token"; then printf 'dbus.log.event=%s\n' "$token"; fi
        done
        unset dbus_events
    else printf 'dbus.log=unavailable\n'; fi
    if command -v connmanctl >/dev/null 2>&1; then
        for service in $(connmanctl services 2>/dev/null | awk '{print $NF}' | grep -E '^wifi_[0-9a-fA-F]+_[0-9a-fA-F]+_managed_psk$'); do
            details=$(connmanctl services "$service" 2>/dev/null || true)
            state=$(printf '%s\n' "$details" | sed -n 's/^[[:space:]]*State[[:space:]]*=[[:space:]]*//p' | head -n 1)
            case "$state" in idle|association|configuration|ready|online|disconnect|failure) printf 'connman.state=%s\n' "$state" ;; esac
            error=$(printf '%s\n' "$details" | sed -n 's/^[[:space:]]*Error[[:space:]]*=[[:space:]]*//p' | head -n 1)
            case "$error" in out-of-range|pin-missing|dhcp-failed|connect-failed|login-failed|auth-failed|invalid-key|blocked) printf 'connman.error=%s\n' "$error" ;; esac
        done
    fi
} >> "$log" 2>/dev/null || true
exit 0
