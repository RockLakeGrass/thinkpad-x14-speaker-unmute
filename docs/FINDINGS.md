# 调查记录

本文记录从"扬声器无声"到确定修复方案的完整过程,包括被证伪的假设。所有结论都在
ThinkPad X14 Gen 1(`21XMA000CD`,BIOS `R39ET27W (1.09)`)本机固件上验证过。

## 1. 机器标识

| 项 | 值 |
|---|---|
| DMI 厂商 / 版本 | `LENOVO` / `ThinkPad X14 Gen 1` |
| BIOS | `R39ET27W(1.09 )` |
| HDA 控制器 | `8086:e428` |
| Codec | Realtek ALC257 (`0x10ec0257`) |
| HDA 子系统 ID | `0x17aa513d` |

Arch Linux 论坛上有[同型号同 SSID 的报告](https://bbs.archlinux.org/viewtopic.php?id=313510)
(`21XM0006CD`,BIOS 1.07),症状一致,说明这是机型级固件缺陷而非个例。

## 2. 根因

冷启动后,EC 带着功放硬静音位启动:

```
EC[0x3b] bit0 = 1
```

这一位在音频通路的最末端(HDA codec 之后),所以 Linux 侧一切正常 —— codec 识别、
引脚未静音、ALSA/PipeWire 显示可用 —— 声音却出不来。耳机、蓝牙、USB 音频不经过
这个功放,因此不受影响。

从 S3 唤醒后固件会清掉这一位,这解释了"睡一次就有声"的现象。

## 3. EC 字段布局与偏移校准

DSDT 里 EC RAM 的镜像声明在 `\_SB.PC00.LPCB.EC` 下:

```asl
OperationRegion (ECOR, SystemMemory, 0xFE0B0A00, 0x0100)
Field (ECOR, ByteAcc, NoLock, Preserve)
{
    ...
    Offset (0x36),
    HWAC,   16,      // 0x36-0x37
    HB0S,   7,       // 0x38 bit0-6  电池 0 电量
    HB0A,   1,       // 0x38 bit7
    HB1S,   7,       // 0x39
    HB1A,   1,
    HCMU,   1,       // 0x3a bit0
        ,   2,
    OVRQ,   1, DCBD, 1, DCWL, 1, DCWW, 1, HB1I, 1,
        ,   1,       // 0x3b bit0   <-- 目标位,匿名保留
    KBLT,   1,       // 0x3b bit1   键盘背光
    BTPW,   1, FNKC, 1, HUBS, 1, BDPW, 1, BDDT, 1, HUBB, 1,
    ...
}
```

**关键结论:`EC[0x3b] bit0` 在整份固件里没有名字。** 没有名字就没有 ACPI 方法能引用
它,这正是它从来没被清除的原因。全表搜索确认,唯一写到字节 `0x3b` 的 ACPI 代码是
`HUBS = One/Zero`(`DSDT.dsl:21270/21283`),而 ACPI 字段写是 `Preserve` 语义的
读-改-写,不会动 bit0。

### 镜像零偏移的证明

`ECOR` 是 SystemMemory 镜像,必须先证明它与 EC 地址空间对齐才能引用上面的布局。
`SSDT24` 里同一个寄存器被声明了两次,直接给出了证据:

```asl
OperationRegion (ECSI, EmbeddedControl, Zero, 0x0100)
Field (ECSI, ...) { Offset (0x50), EMPR, 8 }            // EC 地址空间 0x50

OperationRegion (ECSM, SystemMemory, 0xFE0B0A50, 0x30)  // 0xFE0B0A00 + 0x50
```

固件自己把这两者当同一个寄存器用,所以镜像基址 `0xFE0B0A00` 对应 EC 偏移 `0x00`,
零偏移 1:1。

旁证:`HFSP` 在 `ECOR 0x2F`、`HMUT` 在 `ECOR 0x30 bit6`,与 `thinkpad_acpi` 的
`TP_EC_FAN_STATUS = 0x2F`、`TP_EC_AUDIO = 0x30`(mute bit 6)一致;`ec_sys` 原始
dump 里 `0x84/0x85 = 0x0af0` = 2800 RPM 是合理风扇转速。

### 实测确认

```
坏状态 EC[0x3b] = 0x19   (bit0 = 1, 无声)
好状态 EC[0x3b] = 0x18   (bit0 = 0, 有声)
```

置位/清位可实时切换声音,已反复验证。

## 4. 被证伪的假设

### 4.1 假设:Windows 驱动调用固件的 HKEY 音频接口

DSDT 里有一组**只定义、固件内部零调用**的方法,典型的"给 OS 驱动用"的接口:

```asl
Method (AUDC, 2) { Return (SMI (0x14, 0x07, Arg0, Arg1, Zero)) }

Scope (HKEY) {
    Method (GSMS, 1) { Return (AUDC (Zero, Zero)) }
    Method (SSMS, 1) { Return (AUDC (One, (Arg0 & One))) }
    Method (SHDA, 1) { ... Return (AUDC (0x02, (Local0 & 0x03))) }
}
```

用 `acpi_call` 逐个实测,把这套接口完整测绘了出来:

| 方法 | 底层 | 实际操作的寄存器 |
|---|---|---|
| `GSMS(_)` | `AUDC(0,0)` | **读** `EC[0x30] bit6 = HMUT`(控制台软静音) |
| `SSMS(x)` | `AUDC(1,x)` | **写** `EC[0x30] bit6 = HMUT` |
| `SHDA(x)` | `AUDC(2,x)` | **写** `EC[0x03] bit5-6 = HAUM`,取值 0–2 |
| — | `AUDC(2,3)` | 非法,返回 `0x80000000` |

实测数据:

- `SSMS 1` → `EC[0x30]`: `0x00` → `0x40`,`GSMS` 随之返回 `0x101`
- `SSMS 0` → `EC[0x30]`: `0x40` → `0x00`,`GSMS` 返回 `0x100`
- `AUDC 2 1` → `EC[0x03]`: `0x45` → `0x25`,即 HAUM 从 2 变 1
- 硬静音位置位后调 `SSMS 0`:**全量 256 字节 EC 零变化**

**结论:这套接口管软静音(HMUT)和 HD Audio 模式(HAUM),完全不碰功放硬静音位。
假设证伪。**

顺带一提,`thinkpad_acpi` 早就在用同一批寄存器 —— 上游
[PATCH v5 thinkpad-acpi: Improve hardware volume controls](https://platform-driver-x86.vger.kernel.narkive.com/NP1UaUae/patch-v5-thinkpad-acpi-improve-hardware-volume-controls)
里的 `TP_EC_AUDIO_MUTESW_MSK` 和 `SAUM` 方法就是这里的 `HMUT` 和 `HAUM`。

### 4.2 假设:`_OSI` 分支导致 Windows 和 Linux 走不同路径

DSDT 确实按 `_OSI` 设置 `OSYS`/`WIN8`/`LNUX`,但 Linux 默认对
`Windows 2001`…`Windows 2015` 全部返回 true、对 `"Linux"` 返回 false,所以:

```
OSYS = 0x07DF (Windows 2015),  WIN8 = 1,  LNUX = 0
```

与 Windows 10/11 完全一致(本机 `/proc/cmdline` 无 `acpi_osi` 覆盖)。**差异不是
OSI 分支造成的。假设证伪。**

## 5. 备选方案 `\MBEC` 的评估

固件在根作用域提供了通用 EC 读写助手:

```asl
Method (RBEC, 1) { Return (SMI (Zero, 0x03, Arg0, Zero, Zero)) }        // 读
Method (WBEC, 2) {         SMI (Zero, 0x04, Arg0, Arg1, Zero)  }        // 写
Method (MBEC, 3) {         SMI (Zero, 0x05, Arg0, Arg1, Arg2)  }        // 读-改-写
```

`\MBEC(0x3B, 0xFE, 0x00)` 可以清掉目标位。实测:

| 调用 | `EC[0x3b]` | 耗时 |
|---|---|---|
| `\MBEC 0x3B 0xFF 0x01` | `0x18` → `0x19` | 13 ms |
| `\MBEC 0x3B 0xFE 0x00` | `0x19` → `0x18` | 18 ms |

全量 EC diff 显示**只有 `0x3b` 一个字节变化**,零副作用。`\RBEC` 读取四个偏移的
结果与 `ec_sys` 精确吻合。

**这条路可用,但没有被采纳,理由见下节。**

### `\MBEC` 不是 Windows 用的方法

一个自然的想法是"用官方方法",但证据指向 `\MBEC` 恰恰不是:

1. **`H8DR` 的逻辑是反的。** 固件所有 `MBEC` 调用点都在 `Else` 分支:

   ```asl
   If (H8DR) { HUBS = One }                  // 直写 EC 字段
   Else      { MBEC (0x3B, 0xFF, 0x10) }     // SMI 兜底
   ```

   `H8DR` 由 `EC._REG(3, 1)` 置 1,触发条件是 OS 安装了 EmbeddedControl region
   handler。Windows 从 Win2000 起就支持,所以 Windows 下 `H8DR` 同样是 1,固件同样
   永不走 `MBEC`。**`MBEC` 是给不支持 EC 操作区域的老式 OS 准备的向后兼容路径。**

2. **Windows 驱动很难调到它。** `IOCTL_ACPI_EVAL_METHOD` 在**收到 IRP 的设备节点**
   上求值 4 字符方法名,而 `\MBEC` 位于根作用域,不挂在任何设备下。

3. **想发 SMI 的驱动不会绕道 ACPI。** `MBEC` 的全部内容就是填参数块加
   `out 0xB2, 0xF5`,OEM 内核驱动自己三行代码就能做。

**Windows 究竟怎么做的仍然未知。** 待验证的思路:从 Lenovo 支持站下载驱动包解开后
`strings -a *.sys | grep -xE "MBEC|WBEC|RBEC|SSMS|GSMS|SHDA|SAUM"` —— 因为
`IOCTL_ACPI_EVAL_METHOD` 的方法名是 4 字节明文 ASCII,命中即可锁定。这一步不需要
安装 Windows。

## 6. 方案对比与选型

| 维度 | A: `ec_write()`(采用) | B: `\MBEC` | C: SSDT 覆盖 | D: `ec_sys` + 脚本 |
|---|---|---|---|---|
| 本机验证 | 通过 | 通过 | 未测 | 通过(原方案) |
| RHEL 系可用 | 是 | 是 | 否(Secure Boot 禁用 ACPI 表覆盖) | **否**(无 `CONFIG_ACPI_EC_DEBUGFS`) |
| Secure Boot 兼容 | 是(MOK 签名) | 是(MOK 签名) | 否 | 否(lockdown 禁 debugfs 写) |
| 覆盖 resume | 是 | 是 | 否(`_INI` 只跑一次) | 是(systemd) |
| 原子读-改-写 | 否 | 是 | — | 否 |
| 与内核 EC 驱动串行化 | 是(`ec->mutex`) | 否 | — | 是 |
| 上游可接受度 | 高 | 无(OEM 私有方法) | 无 | 无 |

**选 A 的理由:**

1. `ec_sys` 的写路径本身就是 `ec_write()`(见
   [`drivers/acpi/ec_sys.c`](https://github.com/torvalds/linux/blob/master/drivers/acpi/ec_sys.c)),
   所以方案 A 和已经长期稳定运行的原修复是**同一个内核函数调用**,只是换了触发方式。
   相对现状是纯减法:去掉 debugfs 依赖、去掉 lockdown 冲突、去掉两个 shell 进程,
   读-改-写窗口从毫秒级缩到微秒级。
2. `ec_write()` 是内核自维护的路径;`\MBEC` 在 Linux 下是死代码,Lenovo 没有理由在
   后续 BIOS 更新中回归测试它,静默失效不会被发现。
3. 最终目标是把修复推进 `thinkpad_acpi`,而上游只会接受 `ec_read`/`ec_write`,不会
   接受调用未文档化的 OEM 根作用域方法。现在用 A 就是提前对齐。

**方案 A 已知的取舍:** `ec_read` 与 `ec_write` 之间存在窗口,而字节 `0x3b` 里还有
`KBLT`、`HUBS` 等活跃位,`DSDT.dsl:21268/21281` 的 `_ON`/`_OFF` 电源资源会写 `HUBS`
且**可能在 resume 时触发**。窗口是微秒级、每次启动只发生两次,但不是纯理论。如果
将来观察到相关问题,切到方案 B 只需替换 `x14g1_clear_mute()` 一个函数。

## 7. 上游状态

截至 2026 年 8 月,未找到针对此问题的上游补丁,已知修复全部在树外。权威检索方式:

```
https://lore.kernel.org/platform-driver-x86/?q=dfn:thinkpad_acpi.c+AND+s:speaker
https://lore.kernel.org/all/?q=nq:"17aa"+AND+nq:"513d"
https://lore.kernel.org/all/?q=nq:"X14 Gen 1"
```

lore 的网页搜索有反爬,脚本化检索可改用开放的 git 归档:

```bash
git clone --mirror https://lore.kernel.org/platform-driver-x86/0 pdx86-0.git
# 或用 public-inbox 官方 CLI
lei q -o ~/mail/tp 'dfn:thinkpad_acpi.c AND s:speaker'
```

合适的上游形态是 `drivers/platform/x86/thinkpad_acpi.c` 里的一条 DMI quirk,在
init 和 resume 时清这一位 —— 该驱动本来就在用 `ec_read`/`ec_write` 操作
`0x2F`/`0x30` 等字节。提交到 `platform-driver-x86@vger.kernel.org`。

## 8. 复现方法

```bash
sudo ./tools/dump-acpi.sh          # 导出并反编译本机 ACPI 表
sudo ./tools/ec-read-acpi.sh       # 不用 ec_sys 读关键 EC 寄存器
sudo ./tools/verify.sh             # 端到端验证模块行为
```
