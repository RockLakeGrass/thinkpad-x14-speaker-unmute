#!/bin/bash
# Install the x14g1-speaker-unmute kernel module.
#
# Uses DKMS by default so the module is rebuilt automatically on kernel upgrades.
# Pass --no-dkms to build and install once for the running kernel only.
set -euo pipefail

PKG=x14g1-speaker-unmute
VER=1.0
MOD=x14g1_speaker_unmute
SRC=/usr/src/${PKG}-${VER}
HERE="$(cd "$(dirname "$0")" && pwd)"
USE_DKMS=1

[ "${1:-}" = "--no-dkms" ] && USE_DKMS=0

die()  { echo "error: $*" >&2; exit 1; }
note() { echo "==> $*"; }

[ "$(id -u)" -eq 0 ] || die "root privileges required, run with sudo"

# ---------- 1. Model check ----------
VENDOR=$(cat /sys/class/dmi/id/sys_vendor 2>/dev/null || echo "")
PRODVER=$(cat /sys/class/dmi/id/product_version 2>/dev/null || echo "")
note "detected: ${VENDOR} / ${PRODVER}"
if [ "$VENDOR" != "LENOVO" ] || [ "$PRODVER" != "ThinkPad X14 Gen 1" ]; then
    echo "warning: DMI does not match the allowlist. The module will still be" >&2
    echo "         installed, but it will refuse to load on this machine." >&2
    echo "         To override, load it with force=1 - but confirm the EC offset" >&2
    echo "         is correct for your model first." >&2
fi

# ---------- 2. Build dependencies ----------
KVER=$(uname -r)
[ -d "/lib/modules/${KVER}/build" ] || die "/lib/modules/${KVER}/build not found; install kernel headers first:
  Debian/Ubuntu : apt install linux-headers-\$(uname -r) build-essential
  RHEL/Fedora   : dnf install kernel-devel-\$(uname -r) gcc make"
command -v make >/dev/null || die "make not found"

# ---------- 3. Install ----------
if [ "$USE_DKMS" -eq 1 ]; then
    command -v dkms >/dev/null || die "dkms not found (it lives in EPEL on RHEL-family distributions), or use: $0 --no-dkms"

    if dkms status -m "$PKG" -v "$VER" 2>/dev/null | grep -q .; then
        note "removing existing DKMS entry"
        dkms remove -m "$PKG" -v "$VER" --all >/dev/null 2>&1 || true
    fi

    note "installing sources into $SRC"
    rm -rf "$SRC"; mkdir -p "$SRC"
    install -m 644 "$HERE/${MOD}.c" "$HERE/Makefile" "$HERE/dkms.conf" "$SRC/"

    note "building and installing via DKMS"
    dkms add -m "$PKG" -v "$VER"
    dkms build -m "$PKG" -v "$VER"
    dkms install -m "$PKG" -v "$VER"
else
    note "building for the running kernel ${KVER}"
    make -C "$HERE" clean >/dev/null
    make -C "$HERE"
    make -C "$HERE" modules_install
fi

# ---------- 4. Load at boot ----------
# The module carries a DMI modalias, so udev coldplug normally loads it on its
# own. This is a fallback for setups where that does not happen.
echo "$MOD" > /etc/modules-load.d/${PKG}.conf
note "wrote /etc/modules-load.d/${PKG}.conf"

# ---------- 5. Secure Boot ----------
if command -v mokutil >/dev/null && mokutil --sb-state 2>/dev/null | grep -qi enabled; then
    echo
    note "Secure Boot is enabled"
    if [ -f /var/lib/dkms/mok.pub ]; then
        echo "    DKMS signed the module with /var/lib/dkms/mok.pub."
        echo "    If that key is not enrolled yet, run:"
        echo "      sudo mokutil --import /var/lib/dkms/mok.pub"
        echo "    then reboot and choose 'Enroll MOK' in the MokManager screen."
    elif [ -f /var/lib/shim-signed/mok/MOK.der ]; then
        echo "    Found /var/lib/shim-signed/mok/MOK.der. If it is not enrolled yet:"
        echo "      sudo mokutil --import /var/lib/shim-signed/mok/MOK.der"
    else
        echo "    No signing key found. Unsigned modules cannot load under Secure Boot."
        echo "    Either disable Secure Boot or configure DKMS module signing and"
        echo "    re-run this script."
    fi
    echo
fi

# ---------- 6. Load and verify ----------
note "loading the module"
modprobe -r "$MOD" 2>/dev/null || true
if modprobe "$MOD"; then
    echo
    note "kernel log:"
    dmesg | grep "$MOD" | tail -3 | sed 's/^/    /'
    echo
    note "installation complete."
else
    echo
    echo "The module failed to load. Common causes:" >&2
    echo "  - Secure Boot is enabled but the MOK is not enrolled (see above)" >&2
    echo "  - DMI mismatch (not a ThinkPad X14 Gen 1)" >&2
    echo "  Details: journalctl -k | grep -E '$MOD|Lockdown'" >&2
    exit 1
fi
