# thinkpad-x14-speaker-unmute

[English](README.md) · **简体中文**

> ## 已废弃 —— BIOS 1.10 已修复
>
> **请升级 BIOS，不要安装本模块。** 联想已在 BIOS 1.10 中修复该缺陷，固件自己会清除这一位，本模块已无事可做。
>
> 从[联想驱动页面](https://think.lenovo.com.cn/support/driver/driverdetail.aspx?DEditid=161949)下载，然后卸载本模块（如果装过）：
>
> ```bash
> sudo apt purge thinkpad-x14-speaker-unmute-dkms   # Debian / Ubuntu
> sudo dnf remove thinkpad-x14-speaker-unmute       # Fedora / RHEL
> sudo bash install.sh --uninstall                  # 安装脚本
> ```
>
> 仓库继续保留，一是为仍在使用 BIOS 1.09 及更早版本的人，二是 [`docs/FINDINGS.md`](docs/FINDINGS.md) 里的调查记录说明了如何定位这个 EC 寄存器 —— 这对在别的机器上遇到类似缺陷的人可能有参考价值。本项目不再维护。

联想 ThinkPad X14 Gen 1 在 Linux 下冷启动后内置扬声器完全没有声音，**影响 BIOS 1.09 及更早版本**。这个内核模块解决这个问题。

其他一切都正常 —— 耳机、蓝牙、USB 音频 —— 而且挂起唤醒一次之后扬声器就恢复了。根因是嵌入式控制器（EC）里的一个静音位在开机时没有任何东西去清除它。本模块在加载时和每次唤醒后清除它。

## 支持的硬件

| | |
|---|---|
| 机型 | Lenovo ThinkPad X14 Gen 1 |
| 受影响的 BIOS | 1.09 及更早 |
| 修复版本 | **1.10** —— 请升级而不是使用本模块 |
| 已验证 | `21XMA000CD`，BIOS `R39ET27W (1.09)` |
| 社区报告 | `21XM0006CD`，BIOS 1.07 |

模块在其他任何机器上都会拒绝加载。

> **不要在其他机型上使用。** 它会写入嵌入式控制器寄存器。EC 的寄存器布局因机型和固件版本而异，同一个偏移在别的机器上可能是充电阈值或风扇转速。

### 关于发行版的说明

这是 Panther Lake 硬件，需要较新的内核。Fedora 以及当前的 Ubuntu / Debian 是合理选择，也是软件包的目标平台。

我们也会构建 `.el10` 包，但它只适用于**已经把内核换成更新版本**的 RHEL 10（或 Rocky / AlmaLinux 10）用户 —— RHEL 10 自带的 6.12 内核并不支持这台机器。没有 `.el9` 包：那个内核根本带不动这个硬件。

## 安装

下面几种方式安装的是同一个 DKMS 模块，内核升级时会自动重新编译。按你的发行版选一种即可。

### 软件包

从[发布页面](https://git.rlgspace.com/thinkpad-quirks/thinkpad-x14-speaker-unmute/-/releases)下载 `.deb` 或 `.rpm`（同时提供 `SHA256SUMS`）：

```bash
# Fedora
sudo dnf install ./thinkpad-x14-speaker-unmute-1.0.1-1.fc44.noarch.rpm

# Debian / Ubuntu
sudo apt install ./thinkpad-x14-speaker-unmute-dkms_1.0.1_all.deb
```

需要 `dkms`。Fedora 的主仓库里就有；RHEL 10 需要从 EPEL 获取（`sudo dnf install epel-release`）。

### COPR（Fedora）

```bash
sudo dnf copr enable rocklakegrass/thinkpad-x14-speaker-unmute
sudo dnf install thinkpad-x14-speaker-unmute
```

同时也构建 EPEL 10 版本，对应上面说的 RHEL 10 情况。

### 安装脚本（Arch、openSUSE 及其他）

Arch 用户请走这条路 —— 没有 AUR 包。脚本会自动识别 `apt`、`dnf`、`pacman` 或 `zypper`，安装编译依赖，并把模块注册到 DKMS，因此和软件包一样会在内核升级时自动重新编译。

```bash
curl -fsSLO https://git.rlgspace.com/thinkpad-quirks/thinkpad-x14-speaker-unmute/-/releases/v1.0.1/downloads/install.sh
less install.sh
sudo bash install.sh
```

一行命令的写法也可以，代价是你会运行没读过的代码：

```bash
curl -fsSL https://git.rlgspace.com/thinkpad-quirks/thinkpad-x14-speaker-unmute/-/releases/v1.0.1/downloads/install.sh | sudo bash
```

| 参数 | 作用 |
|---|---|
| `--no-dkms` | 只为当前内核编译；每次内核升级后需重新运行 |
| `--uninstall` | 移除模块、DKMS 条目和开机加载配置 |
| `--force` | 在允许列表之外的硬件上安装 —— 见上面的警告 |

如果你更希望从 AUR 安装，请提一个 issue 说明。目前还没有人提出这个需求，这也是唯一没有打包的原因。

### 从源码安装

```bash
git clone https://git.rlgspace.com/thinkpad-quirks/thinkpad-x14-speaker-unmute
cd thinkpad-x14-speaker-unmute
sudo ./install.sh
```

### Secure Boot

开启 Secure Boot 时，树外模块必须签名。DKMS 会用自己的密钥自动签名，你只需要把公钥导入一次：

```bash
sudo mokutil --import /var/lib/dkms/mok.pub
# 设置一个一次性密码，重启，在蓝色的 MokManager 界面选择 "Enroll MOK"，输入该密码
```

Ubuntu 上密钥通常在 `/var/lib/shim-signed/mok/MOK.der`。`install.sh` 会检测 Secure Boot 状态并提示正确的路径。

关闭 Secure Boot 时不需要做任何事，但 `dmesg` 里会出现一行 `module verification failed` —— 见[故障排查](#故障排查)。

## 确认是否生效

重启后扬声器应该就有声音了。确认方法：

```bash
sudo dmesg | grep thinkpad_x14
```

```
thinkpad_x14_speaker_unmute: boot: EC[0x3b] 0x19 -> 0x18, speaker amplifier unmuted
```

如果该位本来就是 0 —— 比如刚唤醒之后 —— 输出会是 `EC[0x3b]=0x18, bit0 already clear`。两种都正常。

## 卸载

```bash
sudo apt purge thinkpad-x14-speaker-unmute-dkms   # Debian / Ubuntu
sudo dnf remove thinkpad-x14-speaker-unmute       # Fedora / RHEL
sudo bash install.sh --uninstall                  # 安装脚本
```

重启后扬声器会恢复到静音状态。

## 故障排查

**`dmesg` 里没有 `thinkpad_x14` 相关的行。** 模块没有加载。执行 `sudo modprobe thinkpad_x14_speaker_unmute` 看看 —— 如果开启了 Secure Boot 而密钥没有导入，会提示 `Key was rejected by service`，用 `journalctl -k | grep Lockdown` 可以确认。

**`dmesg` 里出现 `module verification failed: signature and/or required key missing`。** 这是无害的，在 Secure Boot 关闭时属于预期现象。模块**确实**签过名 —— 用 `modinfo thinkpad_x14_speaker_unmute | grep signer` 可以看到签名。缺的是用来验证它的密钥：MOK 密钥由 shim 在启动时加载进内核，而 shim 只在 Secure Boot 开启时才这么做，所以关闭时内核手里一把可信密钥都没有。内核会记录这条警告、给自己打上 taint 标记，然后照常加载模块。开启 Secure Boot 才会让这个已有的签名真正起作用，除此之外不需要修任何东西。

**`dmesg` 显示 "unmuted"，但仍然没声音。** 那静音在别的地方：检查 ALSA 混音器（`alsamixer`）以及桌面声音设置里选择的输出设备。

**有声音，但挂起唤醒后又没了。** 请提交 issue，并附上唤醒之后 `sudo dmesg | grep thinkpad_x14` 的输出。

## 文档

以下文档目前只有英文版：

- [`docs/DEVELOPMENT.md`](docs/DEVELOPMENT.md) —— 模块原理、构建、测试、打包、模块参数、仓库结构
- [`docs/FINDINGS.md`](docs/FINDINGS.md) —— 完整的调查记录：根因、证据、被推翻的假设，以及为什么选择当前方案
- [`docs/acpi-interface-map.md`](docs/acpi-interface-map.md) —— 固件 ACPI 音频与 EC 接口的映射
- [`docs/RELEASING.md`](docs/RELEASING.md) —— 发布流程清单

## 致谢

`EC[0x3b] bit0` 这个偏移最早由
[hasukuyuki/Thinkpadx14-gen1-speaker-fix](https://github.com/hasukuyuki/Thinkpadx14-gen1-speaker-fix)
定位，它用 `ec_sys` 加一个 systemd 服务来清除这一位。本项目正是从那里起步的，偏移背后的分析工作归功于它。

本项目是把同一个修复重写成内核模块，而不是另一次独立发现。之所以重写，是因为 `ec_sys` 是一个 debugfs 接口：Fedora 和 RHEL 根本没有编译 `CONFIG_ACPI_EC_DEBUGFS`；而即使存在，Secure Boot 的 `integrity` lockdown 也会拒绝通过它写入。摆脱 debugfs 之后，唤醒处理可以放进驱动本身而不是一个服务里，读-改-写的时间窗也从毫秒级缩短到微秒级。两种方式底层调用的都是同一对 `ec_read` / `ec_write`。

另外还参考了：

- [Arch Linux 论坛的这个帖子](https://bbs.archlinux.org/viewtopic.php?id=313510)，同机型、同 HDA 子系统 ID 下报告了相同症状，佐证这是固件缺陷而非个别机器的问题。

## 许可证

GPL-2.0-or-later。见 [`LICENSE`](LICENSE)。
