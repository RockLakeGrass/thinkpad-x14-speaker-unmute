#!/bin/bash
# Read EC registers without ec_sys or debugfs.
#
# The firmware exposes a generic EC read helper at DSDT root scope, \RBEC(offset),
# which goes through SMI(0, 0x03, ...) into SMM. On distributions built without
# CONFIG_ACPI_EC_DEBUGFS - RHEL, Fedora, Rocky, AlmaLinux - this is the only
# ready-made way to inspect the EC (it still needs the acpi_call module).
#
# Verified: readings at four offsets matched ec_sys exactly, 12-16 ms per call.
#
# Usage:
#   sudo ./ec-read-acpi.sh            # key registers
#   sudo ./ec-read-acpi.sh 0x3b       # a single offset
#   sudo ./ec-read-acpi.sh 0x00 0xff  # a range
set -uo pipefail

[ "$(id -u)" -eq 0 ] || { echo "root privileges required" >&2; exit 1; }

if [ ! -e /proc/acpi/call ]; then
    modprobe acpi_call 2>/dev/null || {
        echo "the acpi_call module is required:" >&2
        echo "  Debian/Ubuntu : apt install acpi-call-dkms" >&2
        echo "  RHEL/Fedora   : build it from https://github.com/mkottman/acpi_call via DKMS" >&2
        exit 1
    }
fi

rbec() {
    printf '\\RBEC 0x%02x' "$1" > /proc/acpi/call
    tr -d '\0' < /proc/acpi/call
}

if [ $# -eq 0 ]; then
    printf "%-6s  %-6s  %s\n" "OFFSET" "VALUE" "MEANING"
    printf "%-6s  %-6s  %s\n" "------" "------" "-------"
    printf "0x%02x    %-6s  %s\n" 0x03 "$(rbec 0x03)" "bit5-6 = HAUM (HD Audio mode)"
    printf "0x%02x    %-6s  %s\n" 0x30 "$(rbec 0x30)" "bit6 = HMUT (console soft mute)"
    printf "0x%02x    %-6s  %s\n" 0x31 "$(rbec 0x31)" "bit6 = VPON"
    printf "0x%02x    %-6s  %s\n" 0x3a "$(rbec 0x3a)" "bit0 = HCMU"
    printf "0x%02x    %-6s  %s\n" 0x3b "$(rbec 0x3b)" "bit0 = amplifier hard mute <-- target"
elif [ $# -eq 1 ]; then
    printf "EC[0x%02x] = %s\n" "$(($1))" "$(rbec "$(($1))")"
else
    for ((o = $(($1)); o <= $(($2)); o++)); do
        printf "EC[0x%02x] = %s\n" "$o" "$(rbec "$o")"
    done
fi
