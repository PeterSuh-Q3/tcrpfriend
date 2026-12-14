#!/usr/bin/env bash
# CONFIG_DIR = .
# $1 = Target path = ./output/target
# BR2_DL_DIR = ./dl
# BINARIES_DIR = ./output/images
# BUILD_DIR = ./output/build
# BASE_DIR = ./output

set -e

# Fix DHCPCD client id
sed -i 's|#clientid|clientid|' "${1}/etc/dhcpcd.conf"
sed -i 's|duid|#duid|' "${1}/etc/dhcpcd.conf"
# Wireless is managed by FRIEND's dedicated WPA/DHCP path, not wired DHCP.
printf '\ndenyinterfaces wlan*\n' >> "${1}/etc/dhcpcd.conf"
mkdir -p "${1}/etc/connman"
if [ -f "${1}/etc/connman/main.conf" ]; then
    echo 'Existing ConnMan configuration requires a merged Wi-Fi blacklist' >&2
    exit 1
fi
printf '[General]\nNetworkInterfaceBlacklist=wlan\n' > "${1}/etc/connman/main.conf"
