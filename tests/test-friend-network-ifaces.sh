#!/usr/bin/env bash
set -euo pipefail
root=$(cd "$(dirname "$0")/.." && pwd)
tmp=$(mktemp -d /tmp/friend-network-ifaces-test.XXXXXX)
trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/sys/eth0/device" "$tmp/sys/eth80/phy80211" "$tmp/sys/wlan0/phy80211" "$tmp/sys/p2p0/phy80211" "$tmp/sys/virtual0" "$tmp/sys/lo"
export MSHELL_FRIEND_SYSNET="$tmp/sys"
source <(sed -n '/^function friend_network_ifaces()/,/^function sortnetif()/p' "$root/buildroot/board/tcrpfriend/rootfs-overlay/root/boot.sh" | sed '$d')
all=$(friend_network_ifaces)
[[ "$all" == *eth0* && "$all" == *eth80* && "$all" == *wlan0* ]]
[[ "$all" != *p2p0* && "$all" != *virtual0* ]]
[ "$(friend_wired_ifaces)" = eth0 ]
ip() {
  case "$*" in
    '-4 route get 1.1.1.1') [ "${TEST_ROUTE:-0}" = 0 ] || printf '1.1.1.1 via 192.0.2.1 dev wlan0 src 192.0.2.20\n';;
    '-4 addr show dev eth0') printf '    inet 169.254.2.3/16 scope link eth0\n';;
    '-4 addr show dev wlan0') printf '    inet 192.0.2.20/24 scope global wlan0\n';;
  esac
}
TEST_ROUTE=1
[ "$(friend_primary_ipv4)" = 192.0.2.20 ]
TEST_ROUTE=0
[ "$(friend_primary_ipv4)" = 192.0.2.20 ]
echo 'FRIEND wired and Wi-Fi discovery tests passed'
