# thinkpad-x14g1-speaker-unmute

Lenovo ThinkPad X14 Gen 1 在 Linux 下内置扬声器无声的修复:一个极小的内核模块,在
开机和唤醒时清除 EC 里的功放硬静音位。

与常见的 `ec_sys` + systemd 脚本方案不同,本模块**不依赖 debugfs**,因此可以在
RHEL / Fedora / Rocky / AlmaLinux 这类没有 `CONFIG_ACPI_EC_DEBUGFS` 的发行版上工作,
并且兼容 Secure Boot(签名后)。

## 问题

冷启动后内置扬声器完全无声,但:

- Realtek ALC257 codec 正常识别
- ALSA / PipeWire 显示扬声器可用且未静音
- 耳机、蓝牙、USB 音频一切正常
- 睡眠唤醒一次之后,扬声器就好了

根因是 EC 带着功放硬静音位启动:

```
EC[0x3b] bit0 = 1
```

这一位处于音频通路的最末端,在 HDA codec 之后。所以 Linux 看到的是一条配置完好的
音频链路,而链路尽头的功放是硬静音的。这一位**在固件里没有名字**,没有任何 ACPI
方法引用它,所以操作系统从来不会去清它。固件只在 S3 唤醒时清一次 —— 这就是"睡一次
就有声"的原因。

完整分析见 [`docs/FINDINGS.md`](docs/FINDINGS.md)。

## 适用范围

| | |
|---|---|
| 机型 | Lenovo ThinkPad X14 Gen 1 |
| 已验证 BIOS | `R39ET27W (1.09)` |
| 已验证机器 | `21XMA000CD`(社区另有 `21XM0006CD` / BIOS 1.07 报告相同症状) |

模块内置 DMI 白名单(`LENOVO` + `ThinkPad X14 Gen 1`),**在其他机型上会拒绝加载**。

> **不要在其他机型上盲目使用。** EC 寄存器布局是机型和固件版本相关的,同一个偏移在
> 别的机器上可能是风扇转速、充电阈值或者别的什么。想适配其他机型,先按
> [`docs/FINDINGS.md`](docs/FINDINGS.md) 的方法自己做差分定位。

## 安装

### Debian / Ubuntu

```bash
sudo apt install dkms build-essential linux-headers-$(uname -r)
sudo ./install.sh
```

### RHEL / Fedora / Rocky / AlmaLinux

```bash
# dkms 在 EPEL 中(RHEL 系需先启用 EPEL)
sudo dnf install epel-release          # RHEL / Rocky / Alma,Fedora 跳过
sudo dnf install dkms gcc make kernel-devel-$(uname -r)
sudo ./install.sh
```

### Secure Boot

Secure Boot 开启时,树外模块必须签名。DKMS 会自动用它自己的 MOK 密钥签名,你只需
把公钥录入一次:

```bash
sudo mokutil --import /var/lib/dkms/mok.pub
# 设置一个临时密码,重启,在蓝色 MokManager 界面选 Enroll MOK,输入该密码
```

Ubuntu 上密钥路径通常是 `/var/lib/shim-signed/mok/MOK.der`。`install.sh` 会检测
Secure Boot 状态并提示对应路径。

### 不用 DKMS

```bash
sudo ./install.sh --no-dkms
```

只为当前内核编译安装一次。内核升级后需要重新运行。

## 验证

```bash
sudo dmesg | grep x14g1
```

正常输出:

```
x14g1_speaker_unmute: boot: EC[0x3b] 0x19 -> 0x18, speaker amplifier unmuted
```

如果这一位本来就是清的(比如刚从睡眠唤醒过),会看到:

```
x14g1_speaker_unmute: boot: EC[0x3b]=0x18, bit0 already clear
```

端到端自测(会让扬声器临时静音几秒,可逆;需要 `ec_sys`,所以只能在 Debian 系跑):

```bash
sudo ./tools/verify.sh
```

## 模块参数

| 参数 | 默认 | 说明 |
|---|---|---|
| `force` | `false` | 跳过 DMI 白名单。**仅在你已确认偏移正确时使用** |
| `ec_offset` | `0x3b` | 硬静音位所在的 EC RAM 偏移 |
| `ec_bit` | `0` | 该字节内的位号,0–7 |

```bash
sudo modprobe x14g1_speaker_unmute force=1 ec_offset=0x3b ec_bit=0
```

持久化写进 `/etc/modprobe.d/x14g1-speaker-unmute.conf`:

```
options x14g1_speaker_unmute ec_offset=0x3b ec_bit=0
```

## 卸载

```bash
sudo ./uninstall.sh
```

## 工作原理

模块注册一个 platform driver 加 platform device,在两个时机调用同一段逻辑:

- `.probe` —— 模块加载时(开机)
- `.resume` / `.thaw` / `.restore` —— S3 唤醒和休眠恢复

逻辑本身是读-改-写,只动目标位:

```c
ec_read(0x3b, &val);
if (val & BIT(0))
        ec_write(0x3b, val & ~BIT(0));
```

必须保留其他位 —— 字节 `0x3b` 里还住着 `KBLT`(键盘背光)、`HUBS`(USB 端口供电)
等活跃标志。

`ec_read` / `ec_write` 是内核 ACPI EC 驱动导出的接口(`EXPORT_SYMBOL`),每次访问都
持有 EC 驱动的互斥锁,因此与 `thinkpad_acpi`、电池、温控、ACPI `_Qxx` 事件处理等所有
内核 EC 用户串行化。

模块带 DMI modalias,udev 冷插拔会自动加载;`install.sh` 另外写一条
`/etc/modules-load.d/` 兜底。

## 为什么不用 `ec_sys`

`ec_sys` 方案在 Debian 系工作良好,但在 RHEL 系有两道墙:

1. **模块不存在。** Fedora 和 RHEL 都没有启用 `CONFIG_ACPI_EC_DEBUGFS`
   ([Red Hat Bugzilla #1943318](https://bugzilla.redhat.com/show_bug.cgi?id=1943318)
   长期挂着;Debian 则[明确启用了](https://salsa.debian.org/kernel-team/linux/-/merge_requests/1182/commits))。
2. **即便有也写不了。** Secure Boot 会让内核进入 `integrity` lockdown,
   `LOCKDOWN_DEBUGFS` 直接拒绝对 `/sys/kernel/debug/ec/ec0/io` 的写入,报
   `debugfs access is restricted; see man kernel_lockdown.7`。

而 [`drivers/acpi/ec_sys.c`](https://github.com/torvalds/linux/blob/master/drivers/acpi/ec_sys.c)
本身只是 `ec_read` / `ec_write` 的一层 debugfs 包装。所以本模块执行的是**和 `ec_sys`
方案完全相同的内核调用**,只是去掉了中间那层不必要的、且在 RHEL 上走不通的
debugfs 通道。

既然 Secure Boot 下无论如何都要签一个树外模块,不如直接签这个,而不是签一个
`ec_sys` 的复刻然后还要跟 lockdown 搏斗。

## 工具

| 脚本 | 用途 |
|---|---|
| `tools/dump-acpi.sh` | 导出并反编译本机 ACPI 表 |
| `tools/ec-read-acpi.sh` | **不依赖 `ec_sys`** 读取 EC 寄存器,走固件的 `\RBEC` 助手。RHEL 上诊断 EC 的唯一现成通道(需 `acpi_call`) |
| `tools/verify.sh` | 端到端验证模块行为 |

## 项目结构

```
x14g1_speaker_unmute.c    内核模块
Makefile                  树外构建
dkms.conf                 DKMS 打包
install.sh                安装(DKMS / 直接编译,含 Secure Boot 引导)
uninstall.sh              卸载
docs/FINDINGS.md          完整调查记录,含被证伪的假设和方案对比
docs/acpi-interface-map.md  固件 ACPI 音频与 EC 接口测绘
tools/                    诊断与验证脚本
```

## 上游状态

截至 2026 年 8 月,未找到针对此问题的上游补丁,已知修复均在树外。合适的上游形态是
`drivers/platform/x86/thinkpad_acpi.c` 里的一条 DMI quirk —— 该驱动本来就在用
`ec_read` / `ec_write` 操作 `0x2F` / `0x30` 等 EC 字节,再加一位是自然扩展。

检索方式和提交去向见 [`docs/FINDINGS.md` 第 7 节](docs/FINDINGS.md)。

## 风险说明

本模块向 EC 写入一个比特。EC 是管电源、散热、电池的微控制器,乱写可能导致需要
断电拔电池才能恢复的状态。本项目所写的这一位:

- 位置由多重独立证据交叉验证(见 [`docs/FINDINGS.md`](docs/FINDINGS.md) 第 3 节)
- 效果可逆,置位/清位可实时切换声音
- 有 DMI 白名单保护,不会误伤其他机型
- 写入时保留同字节其他位

即便如此,**请只在 ThinkPad X14 Gen 1 上使用**。

## 许可

GPL-2.0-or-later。见 [`LICENSE`](LICENSE)。
