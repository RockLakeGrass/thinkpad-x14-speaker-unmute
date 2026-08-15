#!/bin/bash
# 安装 x14g1-speaker-unmute 内核模块。
# 默认走 DKMS(内核升级后自动重编);加 --no-dkms 则只为当前内核编译安装一次。
set -euo pipefail

PKG=x14g1-speaker-unmute
VER=1.0
MOD=x14g1_speaker_unmute
SRC=/usr/src/${PKG}-${VER}
HERE="$(cd "$(dirname "$0")" && pwd)"
USE_DKMS=1

[ "${1:-}" = "--no-dkms" ] && USE_DKMS=0

die() { echo "错误: $*" >&2; exit 1; }
note() { echo "==> $*"; }

[ "$(id -u)" -eq 0 ] || die "需要 root 权限,请用 sudo 运行"

# ---------- 1. 机型检查 ----------
VENDOR=$(cat /sys/class/dmi/id/sys_vendor 2>/dev/null || echo "")
PRODVER=$(cat /sys/class/dmi/id/product_version 2>/dev/null || echo "")
note "机型: ${VENDOR} / ${PRODVER}"
if [ "$VENDOR" != "LENOVO" ] || [ "$PRODVER" != "ThinkPad X14 Gen 1" ]; then
    echo "警告: DMI 与白名单不符。模块仍会安装,但加载时会自行拒绝。" >&2
    echo "      如确认要在此机型上使用,加载时传 force=1,并先确认 EC 偏移正确。" >&2
fi

# ---------- 2. 构建依赖 ----------
KVER=$(uname -r)
[ -d "/lib/modules/${KVER}/build" ] || die "找不到 /lib/modules/${KVER}/build,请先安装内核头文件:
  Debian/Ubuntu : apt install linux-headers-\$(uname -r) build-essential
  RHEL/Fedora   : dnf install kernel-devel-\$(uname -r) gcc make"
command -v make >/dev/null || die "缺少 make"

# ---------- 3. 安装 ----------
if [ "$USE_DKMS" -eq 1 ]; then
    command -v dkms >/dev/null || die "缺少 dkms(RHEL 系在 EPEL 中),或改用: $0 --no-dkms"

    if dkms status -m "$PKG" -v "$VER" 2>/dev/null | grep -q .; then
        note "移除已存在的 DKMS 条目"
        dkms remove -m "$PKG" -v "$VER" --all >/dev/null 2>&1 || true
    fi

    note "安装源码到 $SRC"
    rm -rf "$SRC"; mkdir -p "$SRC"
    install -m 644 "$HERE/${MOD}.c" "$HERE/Makefile" "$HERE/dkms.conf" "$SRC/"

    note "DKMS 构建并安装"
    dkms add -m "$PKG" -v "$VER"
    dkms build -m "$PKG" -v "$VER"
    dkms install -m "$PKG" -v "$VER"
else
    note "为当前内核 ${KVER} 直接编译安装"
    make -C "$HERE" clean >/dev/null
    make -C "$HERE"
    make -C "$HERE" modules_install
fi

# ---------- 4. 开机自动加载 ----------
# 模块带 DMI modalias,udev 冷插拔通常会自动加载;这里再补一条兜底。
echo "$MOD" > /etc/modules-load.d/${PKG}.conf
note "已写入 /etc/modules-load.d/${PKG}.conf"

# ---------- 5. Secure Boot ----------
if command -v mokutil >/dev/null && mokutil --sb-state 2>/dev/null | grep -qi enabled; then
    echo
    note "检测到 Secure Boot 已启用"
    if [ -f /var/lib/dkms/mok.pub ]; then
        echo "    DKMS 已用 /var/lib/dkms/mok.pub 签名。若尚未录入 MOK,请执行:"
        echo "      sudo mokutil --import /var/lib/dkms/mok.pub"
        echo "    然后重启,在 MokManager 蓝屏界面选择 Enroll MOK 并输入刚才设置的密码。"
    elif [ -f /var/lib/shim-signed/mok/MOK.der ]; then
        echo "    检测到 /var/lib/shim-signed/mok/MOK.der。若尚未录入:"
        echo "      sudo mokutil --import /var/lib/shim-signed/mok/MOK.der"
    else
        echo "    未找到签名密钥。未签名的模块在 Secure Boot 下无法加载。"
        echo "    可关闭 Secure Boot,或配置 DKMS 模块签名后重新运行本脚本。"
    fi
    echo
fi

# ---------- 6. 加载并验证 ----------
note "加载模块"
modprobe -r "$MOD" 2>/dev/null || true
if modprobe "$MOD"; then
    echo
    note "内核日志:"
    dmesg | grep "$MOD" | tail -3 | sed 's/^/    /'
    echo
    note "安装完成。"
else
    echo
    echo "模块加载失败。常见原因:" >&2
    echo "  - Secure Boot 已启用但 MOK 未录入(见上文)" >&2
    echo "  - DMI 不匹配(非 ThinkPad X14 Gen 1)" >&2
    echo "  详见: journalctl -k | grep -E '$MOD|Lockdown'" >&2
    exit 1
fi
