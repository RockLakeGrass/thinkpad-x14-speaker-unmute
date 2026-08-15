#!/bin/bash
# Remove x14g1-speaker-unmute.
set -uo pipefail

PKG=x14g1-speaker-unmute
VER=1.0
MOD=x14g1_speaker_unmute

[ "$(id -u)" -eq 0 ] || { echo "root privileges required, run with sudo" >&2; exit 1; }

echo "==> unloading the module"
modprobe -r "$MOD" 2>/dev/null || true

echo "==> removing the load-at-boot entry"
rm -f /etc/modules-load.d/${PKG}.conf

if command -v dkms >/dev/null && dkms status -m "$PKG" -v "$VER" 2>/dev/null | grep -q .; then
    echo "==> removing the DKMS entry"
    dkms remove -m "$PKG" -v "$VER" --all
fi

echo "==> cleaning up sources"
rm -rf /usr/src/${PKG}-${VER}

echo "==> removing any manually installed .ko"
find /lib/modules -name "${MOD}.ko*" -print -delete 2>/dev/null

depmod -a
echo "==> done. After a reboot the speakers revert to the unfixed state."
