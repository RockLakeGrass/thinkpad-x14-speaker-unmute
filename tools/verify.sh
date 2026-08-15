#!/bin/bash
# 端到端验证模块行为:人为置位硬静音位,加载模块,确认被清除。
#
# 需要 ec_sys(仅用于制造测试条件和读取验证)。在没有 ec_sys 的发行版上无法运行,
# 那种情况下只能靠 dmesg 和实际听声音来判断。
#
# 会让扬声器临时静音数秒,完全可逆。
set -uo pipefail

MOD=x14g1_speaker_unmute
IO=/sys/kernel/debug/ec/ec0/io
OFF=59            # 0x3b
KO="$(cd "$(dirname "$0")/.." && pwd)/${MOD}.ko"

[ "$(id -u)" -eq 0 ] || { echo "需要 root 权限" >&2; exit 1; }

rd() { dd if=$IO bs=1 skip=$OFF count=1 2>/dev/null | od -An -tx1 | tr -d ' '; }
wr() { printf "$(printf '\\x%02x' "$1")" | dd of=$IO bs=1 seek=$OFF count=1 conv=notrunc 2>/dev/null; }

load()   { [ -f "$KO" ] && insmod "$KO" || modprobe "$MOD"; }
unload() { rmmod "$MOD" 2>/dev/null || true; }

rmmod ec_sys 2>/dev/null
modprobe ec_sys write_support=1 || { echo "ec_sys 不可用,无法运行本测试" >&2; exit 1; }

unload
orig=$((0x$(rd)))
fail=0

echo "### 用例1: 硬静音位置位 -> 模块应清除"
wr $((orig | 1)); sleep 1
echo "  加载前 EC[0x3b] = 0x$(rd)"
dmesg -C >/dev/null
load; sleep 1
after=$(rd)
echo "  加载后 EC[0x3b] = 0x$after"
dmesg | grep "$MOD" | sed 's/^\[[^]]*\] /  dmesg: /'
if [ $((0x$after & 1)) -eq 0 ]; then echo "  [PASS]"; else echo "  [FAIL]"; fail=1; fi
unload

echo
echo "### 用例2: 硬静音位已清零 -> 模块应识别并跳过"
dmesg -C >/dev/null
load; sleep 1
dmesg | grep "$MOD" | sed 's/^\[[^]]*\] /  dmesg: /'
if dmesg | grep -q "already clear"; then echo "  [PASS]"; else echo "  [FAIL]"; fail=1; fi
unload

echo
echo "### 恢复"
wr $((orig & ~1)); sleep 1
echo "  EC[0x3b] = 0x$(rd)"
rmmod ec_sys 2>/dev/null; modprobe ec_sys 2>/dev/null

echo
[ $fail -eq 0 ] && echo "全部通过。" || { echo "存在失败用例。" >&2; exit 1; }
