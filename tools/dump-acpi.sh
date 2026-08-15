#!/bin/bash
# 导出并反编译本机 ACPI 表,用于复核 EC 字段布局。
#
# 依赖 iasl:
#   Debian/Ubuntu : apt install acpica-tools
#   RHEL/Fedora   : dnf install acpica-tools
#
# 用法: sudo ./dump-acpi.sh [输出目录]   (默认 ./acpi-dump)
set -uo pipefail

OUT="${1:-$(pwd)/acpi-dump}"

[ "$(id -u)" -eq 0 ] || { echo "需要 root 权限(/sys/firmware/acpi/tables 仅 root 可读)" >&2; exit 1; }
command -v iasl >/dev/null || { echo "缺少 iasl,请安装 acpica-tools" >&2; exit 1; }

mkdir -p "$OUT"
cp /sys/firmware/acpi/tables/DSDT "$OUT/DSDT.aml"
for t in /sys/firmware/acpi/tables/SSDT*; do
    [ -e "$t" ] && cp "$t" "$OUT/$(basename "$t").aml"
done
chmod u+w "$OUT"/*.aml

cd "$OUT"
iasl -d DSDT.aml >/dev/null 2>&1
for f in SSDT*.aml; do
    [ -e "$f" ] && iasl -e DSDT.aml -d "$f" >/dev/null 2>&1
done

if [ -n "${SUDO_USER:-}" ] && [ "$SUDO_USER" != root ]; then
    chown -R "$SUDO_USER:$SUDO_USER" "$OUT" 2>/dev/null || true
fi

echo "已导出到 $OUT ($(ls -1 ./*.dsl 2>/dev/null | wc -l) 张表反编译成功)"
echo
echo "关键位置速查:"
echo "  EC 字段布局(ECOR)   : grep -n 'OperationRegion (ECOR' DSDT.dsl"
echo "  EC 读写助手         : grep -n 'Method (RBEC\\|Method (WBEC\\|Method (MBEC' DSDT.dsl"
echo "  音频接口            : grep -n 'Method (AUDC\\|Method (GSMS\\|Method (SSMS\\|Method (SHDA' DSDT.dsl"
echo "  OS 探测标志         : grep -n 'H8DR = \\|OSYS = ' DSDT.dsl"
