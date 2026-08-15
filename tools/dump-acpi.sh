#!/bin/bash
# Dump and disassemble this machine's ACPI tables, for re-checking the EC field
# layout.
#
# Requires iasl:
#   Debian/Ubuntu : apt install acpica-tools
#   RHEL/Fedora   : dnf install acpica-tools
#
# Usage: sudo ./dump-acpi.sh [output-dir]    (default ./acpi-dump)
set -uo pipefail

OUT="${1:-$(pwd)/acpi-dump}"

[ "$(id -u)" -eq 0 ] || { echo "root privileges required (/sys/firmware/acpi/tables is root-only)" >&2; exit 1; }
command -v iasl >/dev/null || { echo "iasl not found, install acpica-tools" >&2; exit 1; }

mkdir -p "$OUT"
cp /sys/firmware/acpi/tables/DSDT "$OUT/DSDT.aml"
for t in /sys/firmware/acpi/tables/SSDT*; do
    [ -e "$t" ] && cp "$t" "$OUT/$(basename "$t").aml"
done
chmod u+w "$OUT"/*.aml

cd "$OUT" || { echo "cannot enter $OUT" >&2; exit 1; }
iasl -d DSDT.aml >/dev/null 2>&1
for f in SSDT*.aml; do
    [ -e "$f" ] && iasl -e DSDT.aml -d "$f" >/dev/null 2>&1
done

if [ -n "${SUDO_USER:-}" ] && [ "$SUDO_USER" != root ]; then
    chown -R "$SUDO_USER:$SUDO_USER" "$OUT" 2>/dev/null || true
fi

echo "written to $OUT ($(ls -1 ./*.dsl 2>/dev/null | wc -l) tables disassembled)"
echo
echo "Points of interest:"
echo "  EC field layout (ECOR) : grep -n 'OperationRegion (ECOR' DSDT.dsl"
echo "  EC accessors           : grep -n 'Method (RBEC\\|Method (WBEC\\|Method (MBEC' DSDT.dsl"
echo "  audio interface        : grep -n 'Method (AUDC\\|Method (GSMS\\|Method (SSMS\\|Method (SHDA' DSDT.dsl"
echo "  OS detection flags     : grep -n 'H8DR = \\|OSYS = ' DSDT.dsl"
