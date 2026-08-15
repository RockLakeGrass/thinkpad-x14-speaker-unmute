# Firmware ACPI interface map

ThinkPad X14 Gen 1 / BIOS `R39ET27W (1.09)`. Line numbers refer to the `DSDT.dsl`
produced by `sudo ./tools/dump-acpi.sh`.

## The SMI gateway

The firmware wraps a large amount of functionality behind SMI calls, all going
through a single root-scope entry point:

```asl
OperationRegion (SMI0, SystemIO, 0xB2, One)       // DSDT.dsl:37052
Field (SMI0, ByteAcc, NoLock, Preserve) { APMC, 8 }

Field (MNVS, AnyAcc, NoLock, Preserve)            // parameter block
{
    Offset (0xFC0),
    CMD, 8, ERR, 32, PAR0, 32, PAR1, 32, PAR2, 32, PAR3, 32
}

Method (SMI, 5, Serialized)                       // DSDT.dsl:37070
{
    Acquire (MSMI, 0xFFFF)
    CMD = Arg0;  ERR = One
    PAR0 = Arg1; PAR1 = Arg2; PAR2 = Arg3; PAR3 = Arg4
    APMC = 0xF5                                   // raise the SMI
    While ((ERR == One)) { Sleep (One); APMC = 0xF5 }
    Local0 = PAR0
    Release (MSMI)
    Return (Local0)
}
```

`While (ERR == One)` is unbounded in principle, backstopped by ACPICA's
`AE_AML_LOOP_TIMEOUT` (30 seconds by default). In practice every call measured
returned within 20 ms.

## EC accessors (function group 0)

```asl
Method (RBEC, 1) { Return (SMI (Zero, 0x03, Arg0, Zero, Zero)) }   // DSDT.dsl:37106
Method (WBEC, 2) {         SMI (Zero, 0x04, Arg0, Arg1, Zero)  }   // DSDT.dsl:37111
Method (MBEC, 3) {         SMI (Zero, 0x05, Arg0, Arg1, Arg2)  }   // DSDT.dsl:37116
```

| Method | Semantics |
|---|---|
| `\RBEC(off)` | returns `EC[off]` |
| `\WBEC(off, val)` | `EC[off] = val` |
| `\MBEC(off, and, or)` | `EC[off] = (EC[off] & and) \| or`, atomic inside SMM |

**All verified working** — function group 0 is implemented at OS runtime:

```
\RBEC 0x03  -> 0x44    ec_sys reads 0x44   [16 ms]
\RBEC 0x30  -> 0x0     ec_sys reads 0x00   [14 ms]
\RBEC 0x3A  -> 0x20    ec_sys reads 0x20   [13 ms]
\RBEC 0x3B  -> 0x18    ec_sys reads 0x18   [12 ms]

\MBEC 0x3B 0xFF 0x01   EC[0x3b] 0x18 -> 0x19   [13 ms]   full EC diff: this byte only
\MBEC 0x3B 0xFE 0x00   EC[0x3b] 0x19 -> 0x18   [18 ms]   full EC diff: this byte only
```

Practical value of `\RBEC`: reading EC registers on distributions built without
`CONFIG_ACPI_EC_DEBUGFS`. See `tools/ec-read-acpi.sh`.

### `H8DR`: why these accessors are dead code under Linux

```asl
Name (H8DR, Zero)                                 // DSDT.dsl:37043

Device (EC) {                                     // DSDT.dsl:20530
    Method (_REG, 2) {
        If ((Arg0 == 0x03)) { H8DR = Arg1 }       // EmbeddedControl handler ready
    }
```

`H8DR` becomes 1 as soon as the OS installs an EC operation-region handler. Every
`MBEC` and `WBEC` call site in the firmware sits in the `Else` branch of an
`If (H8DR)`, for example:

```asl
If (H8DR) { HUBS = One }                          // DSDT.dsl:21268
Else      { MBEC (0x3B, 0xFF, 0x10) }
```

Both Windows and Linux install that handler, so `H8DR` is 1 under either, and the
firmware itself **never** uses these SMI accessors. They exist as a
backward-compatibility path for operating systems lacking EC operation-region
support.

## Audio interface (function group 0x14 / subfunction 0x07)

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

These three have **no callers inside the firmware** — they are a pure
OS-driver-facing API. Measured behaviour:

| Method | Underlying | Effect | Evidence |
|---|---|---|---|
| `GSMS(_)` | `AUDC(0,0)` | reads `EC[0x30] bit6 = HMUT` | returns `0x101` when muted, `0x100` otherwise |
| `SSMS(x)` | `AUDC(1,x)` | writes `EC[0x30] bit6 = HMUT` | `SSMS 1` → `EC[0x30]` `0x00`→`0x40` |
| `SHDA(x)` | `AUDC(2,x)` | writes `EC[0x03] bit5-6 = HAUM` | `AUDC 2 1` → HAUM `2`→`1` |
| — | `AUDC(2,3)` | invalid | returns `0x80000000` |

`HMUT` is the console soft mute (Fn+F1); `HAUM` is the HD Audio mode.
`thinkpad_acpi` already drives both (`TP_EC_AUDIO = 0x30`, the `SAUM` method).

**This interface does not touch the amplifier hard-mute bit `EC[0x3b] bit0`** —
with that bit set, calling `SSMS 0` produced zero change across all 256 EC bytes.

## Other SMI function groups

The same block of wrappers (from `DSDT.dsl:37386`) also contains:

| Method | SMI | Purpose (inferred from the name) |
|---|---|---|
| `SYBC` | `0x14 / 0x08` | system battery control |
| `KBLS` | `0x14 / 0x09` | keyboard backlight |
| `SSTI` / `SSTH` | `0x14 / 0x0A`, `0x0B` | temperature thresholds |
| `UBIS` | `0x15 / 0x00` | USB |
| `DIEH` | `0x16 / 0x00` | — |
| `OUTP` | `0x17` | — |
| `SREQ` | `0x18` | — |
| `SPMS` | `0x19` | — |
| `LVSS` | `0x1A` | — |

None were tested.

## EC field layout

See [`FINDINGS.md`, section 3](FINDINGS.md). Summary:

| Offset | Bits | Name | Meaning |
|---|---|---|---|
| `0x03` | 5-6 | `HAUM` | HD Audio mode (0-2) |
| `0x2F` | — | `HFSP` | fan status |
| `0x30` | 6 | `HMUT` | console soft mute |
| `0x31` | 6 | `VPON` | — |
| `0x38` | 0-7 | `HB0S`/`HB0A` | battery 0 charge / present |
| `0x3a` | 0 | `HCMU` | cleared by `OWAK` on resume |
| **`0x3b`** | **0** | **(unnamed)** | **amplifier hard mute — this project's target** |
| `0x3b` | 1 | `KBLT` | keyboard backlight |
| `0x3b` | 4 | `HUBS` | USB port power |
| `0x84`/`0x85` | — | — | fan speed (low/high byte) |
