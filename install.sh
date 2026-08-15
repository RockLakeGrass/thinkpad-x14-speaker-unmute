#!/bin/bash
#
# thinkpad-x14-speaker-unmute installer.
#
# Detects the distribution, installs build dependencies, and registers the
# module with DKMS so it survives kernel upgrades.
#
# Recommended:
#     curl -fsSLO https://git.rlgspace.com/thinkpad-quirks/thinkpad-x14-speaker-unmute/-/releases/v1.0.1/downloads/install.sh
#     less install.sh
#     sudo bash install.sh
#
# Also works piped, at the usual cost of not reading what you run first:
#     curl -fsSL .../install.sh | sudo bash
#
# This script never reads from stdin, so piping is safe in that respect. All
# choices are made through flags.
#
set -euo pipefail

# Both can be overridden from the environment, which is useful when testing
# against a fork before a release exists upstream.
NAMESPACE="${TPX14_NAMESPACE:-thinkpad-quirks}"
GIT_HOST="${TPX14_GIT_HOST:-git.rlgspace.com}"

VERSION="1.0.1"
PKG="thinkpad-x14-speaker-unmute"
MOD="thinkpad_x14_speaker_unmute"
SRCDIR="/usr/src/${PKG}-${VERSION}"

FORCE=0
NO_DKMS=0
DO_UNINSTALL=0

die()  { echo "error: $*" >&2; exit 1; }
note() { echo "==> $*"; }
warn() { echo "warning: $*" >&2; }

usage() {
    cat <<EOF
${PKG} ${VERSION}

Usage: sudo bash install.sh [options]

Options:
  --force        Install even if this machine is not a recognised ThinkPad
                 X14 Gen 1. The module is also loaded with force=1, which
                 bypasses its own DMI check. See the warning below.
  --no-dkms      Build and install for the running kernel only, skipping DKMS.
                 You must re-run after every kernel upgrade.
  --uninstall    Remove the module, the DKMS entry and the boot-time config.
  --version      Print the version and exit.
  -h, --help     Show this help.

--force writes to an Embedded Controller register whose meaning has only been
established for the ThinkPad X14 Gen 1. On another machine the same offset may
control something entirely different. Do not use it without verifying the
offset on your own hardware first.
EOF
}

while [ $# -gt 0 ]; do
    case "$1" in
        --force)     FORCE=1 ;;
        --no-dkms)   NO_DKMS=1 ;;
        --uninstall) DO_UNINSTALL=1 ;;
        --version)   echo "${PKG} ${VERSION}"; exit 0 ;;
        -h|--help)   usage; exit 0 ;;
        *)           usage >&2; die "unknown option: $1" ;;
    esac
    shift
done

[ "$(id -u)" -eq 0 ] || die "root privileges required; re-run with sudo"

# --------------------------------------------------------------------------
# Uninstall
# --------------------------------------------------------------------------
if [ "$DO_UNINSTALL" -eq 1 ]; then
    note "unloading the module"
    modprobe -r "$MOD" 2>/dev/null || true

    note "removing the boot-time entry"
    rm -f "/etc/modules-load.d/${PKG}.conf"

    if command -v dkms >/dev/null && dkms status -m "$PKG" -v "$VERSION" 2>/dev/null | grep -q .; then
        note "removing the DKMS entry"
        dkms remove -m "$PKG" -v "$VERSION" --all || true
    fi

    rm -rf "$SRCDIR"
    find /lib/modules -name "${MOD}.ko*" -print -delete 2>/dev/null || true
    depmod -a
    note "removed. After a reboot the speakers revert to the unfixed state."
    exit 0
fi

# --------------------------------------------------------------------------
# Hardware gate
# --------------------------------------------------------------------------
VENDOR=$(cat /sys/class/dmi/id/sys_vendor 2>/dev/null || echo "unknown")
PRODVER=$(cat /sys/class/dmi/id/product_version 2>/dev/null || echo "unknown")
BIOS=$(cat /sys/class/dmi/id/bios_version 2>/dev/null || echo "unknown")

note "machine: ${VENDOR} / ${PRODVER} / BIOS ${BIOS}"

if [ "$VENDOR" != "LENOVO" ] || [ "$PRODVER" != "ThinkPad X14 Gen 1" ]; then
    if [ "$FORCE" -ne 1 ]; then
        cat >&2 <<EOF

This machine is not a Lenovo ThinkPad X14 Gen 1.

  expected : LENOVO / ThinkPad X14 Gen 1
  found    : ${VENDOR} / ${PRODVER}

This project writes to an Embedded Controller register. EC layouts differ
between models and firmware versions, and the same offset elsewhere could
control charging, fans or something equally unpleasant to get wrong.

Refusing to continue. If you have verified the offset on your own hardware,
re-run with --force.
EOF
        exit 1
    fi
    warn "DMI mismatch overridden with --force"
fi

# --------------------------------------------------------------------------
# Distribution detection and dependencies
# --------------------------------------------------------------------------
# /etc/os-release is sourced in a subshell rather than into this one. It sets
# VERSION to the distribution's version ("26.04 LTS (Resolute Raccoon)" on
# Ubuntu), which would overwrite this script's own VERSION and hand DKMS a
# package version that does not exist. Every distribution defines VERSION, so
# sourcing it directly is broken everywhere, not just here.
[ -r /etc/os-release ] || die "cannot read /etc/os-release"
OS_ID=$(. /etc/os-release && printf '%s' "${ID:-}")
OS_ID_LIKE=$(. /etc/os-release && printf '%s' "${ID_LIKE:-}")
OS_PRETTY=$(. /etc/os-release && printf '%s' "${PRETTY_NAME:-}")

FAMILY="${OS_ID_LIKE:-$OS_ID}"
note "distribution: ${OS_PRETTY:-$OS_ID}"

KVER=$(uname -r)

install_deps() {
    local want_dkms=$1
    local extra=()

    [ "$want_dkms" -eq 1 ] && extra=(dkms)

    case " $FAMILY $OS_ID " in
        *" debian "*|*" ubuntu "*)
            note "installing dependencies with apt"
            apt-get update -qq
            apt-get install -y build-essential "linux-headers-${KVER}" "${extra[@]}"
            ;;
        *" fedora "*|*" rhel "*|*" centos "*)
            note "installing dependencies with dnf"
            local dnf=dnf
            command -v dnf >/dev/null || dnf=yum
            # dkms lives in EPEL on RHEL-family distributions.
            if [ "$want_dkms" -eq 1 ] && ! command -v dkms >/dev/null && [ "$OS_ID" != "fedora" ]; then
                "$dnf" install -y epel-release || \
                    warn "could not install epel-release; dkms may be unavailable"
            fi
            "$dnf" install -y gcc make "kernel-devel-${KVER}" "${extra[@]}"
            ;;
        *" arch "*)
            note "installing dependencies with pacman"
            pacman -Sy --needed --noconfirm base-devel linux-headers "${extra[@]}"
            ;;
        *" suse "*|*" opensuse "*)
            note "installing dependencies with zypper"
            zypper --non-interactive install -y gcc make kernel-devel "${extra[@]}"
            ;;
        *)
            warn "unrecognised distribution '${OS_ID}', skipping dependency installation"
            warn "you need: gcc, make, and kernel headers for ${KVER}"
            [ "$want_dkms" -eq 1 ] && warn "and dkms"
            ;;
    esac
}

WANT_DKMS=1
[ "$NO_DKMS" -eq 1 ] && WANT_DKMS=0
install_deps "$WANT_DKMS"

[ -d "/lib/modules/${KVER}/build" ] || \
    die "kernel headers for ${KVER} are still missing; install them and re-run"

# --------------------------------------------------------------------------
# Obtain sources: use the checkout we sit in, otherwise fetch the release
# --------------------------------------------------------------------------
# The module sources live in src/ (the .c file, Makefile and dkms.conf); that
# directory is what gets copied to /usr/src and handed to DKMS.
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" 2>/dev/null && pwd || echo "")"
WORK=""

if [ -n "$HERE" ] && [ -f "${HERE}/src/${MOD}.c" ] && [ -f "${HERE}/src/dkms.conf" ]; then
    note "using sources from ${HERE}/src"
    WORK="$HERE"
else
    [ -n "$NAMESPACE" ] || die "running standalone but NAMESPACE is unset.
Set it in the script, or export TPX14_NAMESPACE=<your-namespace>, or run this
script from inside a checkout of the repository."

    command -v curl >/dev/null || die "curl is required to download the sources"
    WORK=$(mktemp -d)
    trap 'rm -rf "$WORK"' EXIT
    TARBALL="https://${GIT_HOST}/${NAMESPACE}/${PKG}/-/archive/v${VERSION}/${PKG}-v${VERSION}.tar.gz"
    note "downloading ${TARBALL}"
    curl -fsSL "$TARBALL" | tar -xz -C "$WORK" --strip-components=1 || \
        die "download or extraction failed"
    [ -f "${WORK}/src/${MOD}.c" ] || die "unexpected archive layout"
fi

SRC="${WORK}/src"

# --------------------------------------------------------------------------
# Build and install
# --------------------------------------------------------------------------
if [ "$NO_DKMS" -eq 0 ]; then
    command -v dkms >/dev/null || \
        die "dkms is not available on this system; re-run with --no-dkms"

    if dkms status -m "$PKG" -v "$VERSION" 2>/dev/null | grep -q .; then
        note "removing the previous DKMS entry"
        dkms remove -m "$PKG" -v "$VERSION" --all >/dev/null 2>&1 || true
    fi

    note "installing sources into ${SRCDIR}"
    rm -rf "$SRCDIR"; mkdir -p "$SRCDIR"
    install -m 644 "${SRC}/${MOD}.c" "${SRC}/Makefile" "${SRC}/dkms.conf" "$SRCDIR/"

    note "building via DKMS"
    dkms add -m "$PKG" -v "$VERSION"
    dkms build -m "$PKG" -v "$VERSION"
    dkms install -m "$PKG" -v "$VERSION"
else
    note "building for kernel ${KVER} only"
    make -C "$SRC" clean >/dev/null 2>&1 || true
    make -C "$SRC"
    make -C "$SRC" modules_install
fi

# --------------------------------------------------------------------------
# Load at boot
# --------------------------------------------------------------------------
# The module ships a DMI modalias, so udev coldplug normally loads it by
# itself. This is a fallback for setups where that does not happen.
mkdir -p /etc/modules-load.d
echo "$MOD" > "/etc/modules-load.d/${PKG}.conf"
note "wrote /etc/modules-load.d/${PKG}.conf"

if [ "$FORCE" -eq 1 ]; then
    mkdir -p /etc/modprobe.d
    echo "options ${MOD} force=1" > "/etc/modprobe.d/${PKG}.conf"
    warn "wrote /etc/modprobe.d/${PKG}.conf with force=1"
fi

# --------------------------------------------------------------------------
# Secure Boot
# --------------------------------------------------------------------------
if command -v mokutil >/dev/null && mokutil --sb-state 2>/dev/null | grep -qi enabled; then
    echo
    note "Secure Boot is enabled - the module must be signed to load"
    for key in /var/lib/dkms/mok.pub /var/lib/shim-signed/mok/MOK.der; do
        if [ -f "$key" ]; then
            echo "    DKMS signed the module with ${key}."
            echo "    If that key is not enrolled yet:"
            echo "      sudo mokutil --import ${key}"
            echo "    then reboot and choose 'Enroll MOK' in the MokManager screen."
            break
        fi
    done
    if [ ! -f /var/lib/dkms/mok.pub ] && [ ! -f /var/lib/shim-signed/mok/MOK.der ]; then
        echo "    No signing key found. Either configure DKMS module signing"
        echo "    or disable Secure Boot."
    fi
    echo
fi

# --------------------------------------------------------------------------
# Load and report
# --------------------------------------------------------------------------
note "loading the module"
modprobe -r "$MOD" 2>/dev/null || true

if modprobe "$MOD"; then
    echo
    note "kernel log:"
    dmesg 2>/dev/null | grep "$MOD" | tail -3 | sed 's/^/    /'
    echo
    note "done. Uninstall with: sudo bash install.sh --uninstall"
else
    echo
    {
        echo "The module failed to load. Common causes:"
        echo "  - Secure Boot is enabled but the MOK is not enrolled (see above)"
        echo "  - DMI mismatch: the module refuses unknown hardware by design"
        echo "  Details: journalctl -k | grep -E '${MOD}|Lockdown'"
    } >&2
    exit 1
fi
