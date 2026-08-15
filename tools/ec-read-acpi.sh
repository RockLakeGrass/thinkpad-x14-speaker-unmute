#!/bin/bash
# 不依赖 ec_sys / debugfs 读取 EC 寄存器。
#
# 固件在 DSDT 根作用域提供了通用 EC 读助手 \RBEC(offset),它经 SMI(0, 0x03, ...)
# 进 SMM 完成读取。在 RHEL 系这类没有 CONFIG_ACPI_EC_DEBUGFS 的发行版上,这是
# 目前已知唯一能读 EC 的现成通道(仍需 acpi_call 模块)。
#
# 实测四个偏移的读数与 ec_sys 完全一致,单次调用 12-16ms。
#
# 用法:
#   sudo ./ec-read-acpi.sh            # 读关键寄存器
#   sudo ./ec-read-acpi.sh 0x3b       # 读单个偏移
#   sudo ./ec-read-acpi.sh 0x00 0xff  # 读一个范围
set -uo pipefail

[ "$(id -u)" -eq 0 ] || { echo "需要 root 权限" >&2; exit 1; }

if [ ! -e /proc/acpi/call ]; then
    modprobe acpi_call 2>/dev/null || {
        echo "需要 acpi_call 模块:" >&2
        echo "  Debian/Ubuntu : apt install acpi-call-dkms" >&2
        echo "  RHEL/Fedora   : 从 https://github.com/mkottman/acpi_call 自行 DKMS 安装" >&2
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
    printf "0x%02x    %-6s  %s\n" 0x03 "$(rbec 0x03)" "bit5-6 = HAUM (HD Audio 模式)"
    printf "0x%02x    %-6s  %s\n" 0x30 "$(rbec 0x30)" "bit6 = HMUT (控制台软静音)"
    printf "0x%02x    %-6s  %s\n" 0x31 "$(rbec 0x31)" "bit6 = VPON"
    printf "0x%02x    %-6s  %s\n" 0x3a "$(rbec 0x3a)" "bit0 = HCMU"
    printf "0x%02x    %-6s  %s\n" 0x3b "$(rbec 0x3b)" "bit0 = 功放硬静音 <-- 本项目的目标"
elif [ $# -eq 1 ]; then
    printf "EC[0x%02x] = %s\n" "$(($1))" "$(rbec "$(($1))")"
else
    for ((o = $(($1)); o <= $(($2)); o++)); do
        printf "EC[0x%02x] = %s\n" "$o" "$(rbec "$o")"
    done
fi
