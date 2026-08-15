# 固件 ACPI 接口测绘

ThinkPad X14 Gen 1 / BIOS `R39ET27W (1.09)`。行号对应
`sudo ./tools/dump-acpi.sh` 反编译出的 `DSDT.dsl`。

## SMI 网关

固件把大量功能封装成 SMI 调用,统一入口在根作用域:

```asl
OperationRegion (SMI0, SystemIO, 0xB2, One)       // DSDT.dsl:37052
Field (SMI0, ByteAcc, NoLock, Preserve) { APMC, 8 }

Field (MNVS, AnyAcc, NoLock, Preserve)            // 参数块
{
    Offset (0xFC0),
    CMD, 8, ERR, 32, PAR0, 32, PAR1, 32, PAR2, 32, PAR3, 32
}

Method (SMI, 5, Serialized)                       // DSDT.dsl:37070
{
    Acquire (MSMI, 0xFFFF)
    CMD = Arg0;  ERR = One
    PAR0 = Arg1; PAR1 = Arg2; PAR2 = Arg3; PAR3 = Arg4
    APMC = 0xF5                                   // 触发 SMI
    While ((ERR == One)) { Sleep (One); APMC = 0xF5 }
    Local0 = PAR0
    Release (MSMI)
    Return (Local0)
}
```

`While (ERR == One)` 理论上无界,由 ACPICA 的 `AE_AML_LOOP_TIMEOUT`(默认 30 秒)
兜底。实测所有调用都在 20ms 内返回。

## EC 读写助手(功能组 0)

```asl
Method (RBEC, 1) { Return (SMI (Zero, 0x03, Arg0, Zero, Zero)) }   // DSDT.dsl:37106
Method (WBEC, 2) {         SMI (Zero, 0x04, Arg0, Arg1, Zero)  }   // DSDT.dsl:37111
Method (MBEC, 3) {         SMI (Zero, 0x05, Arg0, Arg1, Arg2)  }   // DSDT.dsl:37116
```

| 方法 | 语义 |
|---|---|
| `\RBEC(off)` | 返回 `EC[off]` |
| `\WBEC(off, val)` | `EC[off] = val` |
| `\MBEC(off, and, or)` | `EC[off] = (EC[off] & and) \| or`,在 SMM 内原子完成 |

**实测均可用**(功能组 0 在 OS 运行期已实现):

```
\RBEC 0x03  -> 0x44    ec_sys 读数 0x44   [16 ms]
\RBEC 0x30  -> 0x0     ec_sys 读数 0x00   [14 ms]
\RBEC 0x3A  -> 0x20    ec_sys 读数 0x20   [13 ms]
\RBEC 0x3B  -> 0x18    ec_sys 读数 0x18   [12 ms]

\MBEC 0x3B 0xFF 0x01   EC[0x3b] 0x18 -> 0x19   [13 ms]   全量 EC diff 仅此一字节
\MBEC 0x3B 0xFE 0x00   EC[0x3b] 0x19 -> 0x18   [18 ms]   全量 EC diff 仅此一字节
```

`\RBEC` 的实用价值:在没有 `CONFIG_ACPI_EC_DEBUGFS` 的发行版上读 EC。见
`tools/ec-read-acpi.sh`。

### `H8DR`:为什么这组助手在 Linux 下是死代码

```asl
Name (H8DR, Zero)                                 // DSDT.dsl:37043

Device (EC) {                                     // DSDT.dsl:20530
    Method (_REG, 2) {
        If ((Arg0 == 0x03)) { H8DR = Arg1 }       // EmbeddedControl region handler 就绪
    }
```

OS 一旦安装 EC 操作区域处理器,`H8DR` 变成 1。固件所有 `MBEC` / `WBEC` 调用点都在
`If (H8DR)` 的 `Else` 分支里,例如:

```asl
If (H8DR) { HUBS = One }                          // DSDT.dsl:21268
Else      { MBEC (0x3B, 0xFF, 0x10) }
```

Windows 和 Linux 都会安装该处理器,所以两者下 `H8DR` 都是 1,固件自己**永远不走**
这组 SMI 助手。它们是给不支持 EC 操作区域的老式 OS 的向后兼容路径。

## 音频接口(功能组 0x14 / 子功能 0x07)

```asl
Method (AUDC, 2) { Return (SMI (0x14, 0x07, Arg0, Arg1, Zero)) }   // DSDT.dsl:37386

Scope (HKEY) {                                                     // DSDT.dsl:54374
    Method (GSMS, 1) { Return (AUDC (Zero, Zero)) }
    Method (SSMS, 1) { Return (AUDC (One, (Arg0 & One))) }
    Method (SHDA, 1) {
        Local0 = Arg0
        If (((OSYS >= 0x07DF) && (Local0 == One))) { Local0 = 0x02 }
        Return (AUDC (0x02, (Local0 & 0x03)))
    }
}
```

这三个方法在固件内部**零调用者**,是纯粹面向 OS 驱动的接口。实测测绘结果:

| 方法 | 底层 | 实际操作 | 实测证据 |
|---|---|---|---|
| `GSMS(_)` | `AUDC(0,0)` | 读 `EC[0x30] bit6 = HMUT` | 静音时返回 `0x101`,否则 `0x100` |
| `SSMS(x)` | `AUDC(1,x)` | 写 `EC[0x30] bit6 = HMUT` | `SSMS 1` → `EC[0x30]` `0x00`→`0x40` |
| `SHDA(x)` | `AUDC(2,x)` | 写 `EC[0x03] bit5-6 = HAUM` | `AUDC 2 1` → HAUM `2`→`1` |
| — | `AUDC(2,3)` | 非法 | 返回 `0x80000000` |

`HMUT` 是控制台软静音(Fn+F1),`HAUM` 是 HD Audio 模式。`thinkpad_acpi` 已经在用
这两个寄存器(`TP_EC_AUDIO = 0x30`、`SAUM` 方法)。

**这套接口不碰功放硬静音位 `EC[0x3b] bit0`** —— 硬静音位置位后调用 `SSMS 0`,
全量 256 字节 EC 零变化。

## 其他 SMI 功能组

同一批封装(`DSDT.dsl:37386` 起)还有:

| 方法 | SMI | 用途(按命名推测) |
|---|---|---|
| `SYBC` | `0x14 / 0x08` | System battery control |
| `KBLS` | `0x14 / 0x09` | Keyboard backlight |
| `SSTI` / `SSTH` | `0x14 / 0x0A`,`0x0B` | 温度阈值 |
| `UBIS` | `0x15 / 0x00` | USB |
| `DIEH` | `0x16 / 0x00` | — |
| `OUTP` | `0x17` | — |
| `SREQ` | `0x18` | — |
| `SPMS` | `0x19` | — |
| `LVSS` | `0x1A` | — |

均未测试。

## EC 字段布局

见 [`FINDINGS.md` 第 3 节](FINDINGS.md)。要点:

| 偏移 | 位 | 名称 | 含义 |
|---|---|---|---|
| `0x03` | 5–6 | `HAUM` | HD Audio 模式(0–2) |
| `0x2F` | — | `HFSP` | 风扇状态 |
| `0x30` | 6 | `HMUT` | 控制台软静音 |
| `0x31` | 6 | `VPON` | — |
| `0x38` | 0–7 | `HB0S`/`HB0A` | 电池 0 电量 / 存在 |
| `0x3a` | 0 | `HCMU` | 唤醒时被 `OWAK` 清零 |
| **`0x3b`** | **0** | **(匿名)** | **功放硬静音 ← 本项目目标** |
| `0x3b` | 1 | `KBLT` | 键盘背光 |
| `0x3b` | 4 | `HUBS` | USB 端口供电 |
| `0x84`/`0x85` | — | — | 风扇转速(低/高字节) |
