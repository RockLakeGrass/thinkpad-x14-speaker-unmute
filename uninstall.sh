#!/bin/bash
# 卸载 x14g1-speaker-unmute。
set -uo pipefail

PKG=x14g1-speaker-unmute
VER=1.0
MOD=x14g1_speaker_unmute

[ "$(id -u)" -eq 0 ] || { echo "需要 root 权限,请用 sudo 运行" >&2; exit 1; }

echo "==> 卸载模块"
modprobe -r "$MOD" 2>/dev/null || true

echo "==> 移除开机自动加载配置"
rm -f /etc/modules-load.d/${PKG}.conf

if command -v dkms >/dev/null && dkms status -m "$PKG" -v "$VER" 2>/dev/null | grep -q .; then
    echo "==> 移除 DKMS 条目"
    dkms remove -m "$PKG" -v "$VER" --all
fi

echo "==> 清理源码目录"
rm -rf /usr/src/${PKG}-${VER}

echo "==> 清理手工安装的 .ko(若有)"
find /lib/modules -name "${MOD}.ko*" -print -delete 2>/dev/null

depmod -a
echo "==> 完成。重启后扬声器将恢复到未修复状态。"
