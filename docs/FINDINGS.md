# Investigation record

This document records the path from "the speakers are silent" to the chosen fix,
including the hypotheses that turned out to be wrong. Every conclusion below was
verified against the firmware of an actual ThinkPad X14 Gen 1 (`21XMA000CD`,
BIOS `R39ET27W (1.09)`).

## 1. Machine identification

| Item | Value |
|---|---|
| DMI vendor / version | `LENOVO` / `ThinkPad X14 Gen 1` |
| BIOS | `R39ET27W(1.09 )` |
| HDA controller | `8086:e428` |
| Codec | Realtek ALC257 (`0x10ec0257`) |
| HDA subsystem ID | `0x17aa513d` |

An [Arch Linux forum thread](https://bbs.archlinux.org/viewtopic.php?id=313510)
reports the identical symptom on the same model and subsystem ID
(`21XM0006CD`, BIOS 1.07), so this is a model-level firmware defect rather than a
one-off.

## 2. Root cause

After a cold boot the EC comes up with the speaker-amplifier hard-mute bit set:

```
EC[0x3b] bit0 = 1
```

The bit sits at the very end of the audio path, after the HDA codec. Everything
on the Linux side therefore looks correct — the codec is detected, pins are
unmuted, ALSA and PipeWire report the sink as available — while no sound comes
out. Headphones, Bluetooth and USB audio bypass this amplifier and are
unaffected.

Firmware clears the bit on resume from S3, which is why the speakers start
working after a single suspend/resume cycle.

## 3. EC field layout and offset calibration

The DSDT declares a mirror of EC RAM under `\_SB.PC00.LPCB.EC`:

```asl
OperationRegion (ECOR, SystemMemory, 0xFE0B0A00, 0x0100)
Field (ECOR, ByteAcc, NoLock, Preserve)
{
    ...
    Offset (0x36),
    HWAC,   16,      // 0x36-0x37
    HB0S,   7,       // 0x38 bit0-6  battery 0 charge
    HB0A,   1,       // 0x38 bit7
    HB1S,   7,       // 0x39
    HB1A,   1,
    HCMU,   1,       // 0x3a bit0
        ,   2,
    OVRQ,   1, DCBD, 1, DCWL, 1, DCWW, 1, HB1I, 1,
        ,   1,       // 0x3b bit0   <-- target bit, unnamed
    KBLT,   1,       // 0x3b bit1   keyboard backlight
    BTPW,   1, FNKC, 1, HUBS, 1, BDPW, 1, BDDT, 1, HUBB, 1,
    ...
}
```

**Key finding: `EC[0x3b] bit0` has no name anywhere in the firmware.** Without a
name, no ACPI method can reference it — which is exactly why nothing ever clears
it. A full-table search confirms that the only ACPI code writing byte `0x3b` is
`HUBS = One/Zero` (`DSDT.dsl:21270/21283`), and ACPI field writes are
`Preserve`-semantics read-modify-writes that leave bit 0 alone.

### Proving the mirror has zero offset

`ECOR` is a SystemMemory mirror, so the layout above is only usable once the
mirror is shown to be aligned with the EC address space. `SSDT24` declares the
same register twice and settles it:

```asl
OperationRegion (ECSI, EmbeddedControl, Zero, 0x0100)
Field (ECSI, ...) { Offset (0x50), EMPR, 8 }            // EC address space 0x50

OperationRegion (ECSM, SystemMemory, 0xFE0B0A50, 0x30)  // 0xFE0B0A00 + 0x50
```

Firmware treats those two as the same register, so mirror base `0xFE0B0A00`
corresponds to EC offset `0x00` — a 1:1 mapping with no shift.

Corroborating evidence: `HFSP` sits at `ECOR 0x2F` and `HMUT` at `ECOR 0x30
bit6`, matching `thinkpad_acpi`'s `TP_EC_FAN_STATUS = 0x2F` and `TP_EC_AUDIO =
0x30` (mute bit 6); and in a raw `ec_sys` dump `0x84/0x85 = 0x0af0` = 2800 RPM,
a plausible fan speed.

### Empirical confirmation

```
bad state  EC[0x3b] = 0x19   (bit0 = 1, silent)
good state EC[0x3b] = 0x18   (bit0 = 0, audible)
```

Setting and clearing the bit toggles sound in real time; verified repeatedly.

## 4. Refuted hypotheses

### 4.1 Hypothesis: the Windows driver calls the firmware's HKEY audio interface

The DSDT contains a group of methods that are **defined but never called from
within the firmware** — the classic signature of an OS-driver-facing API:

```asl
Method (AUDC, 2) { Return (SMI (0x14, 0x07, Arg0, Arg1, Zero)) }

Scope (HKEY) {
    Method (GSMS, 1) { Return (AUDC (Zero, Zero)) }
    Method (SSMS, 1) { Return (AUDC (One, (Arg0 & One))) }
    Method (SHDA, 1) { ... Return (AUDC (0x02, (Local0 & 0x03))) }
}
```

Testing each of them with `acpi_call` mapped the interface completely:

| Method | Underlying | Register actually touched |
|---|---|---|
| `GSMS(_)` | `AUDC(0,0)` | **reads** `EC[0x30] bit6 = HMUT` (console soft mute) |
| `SSMS(x)` | `AUDC(1,x)` | **writes** `EC[0x30] bit6 = HMUT` |
| `SHDA(x)` | `AUDC(2,x)` | **writes** `EC[0x03] bit5-6 = HAUM`, values 0-2 |
| — | `AUDC(2,3)` | invalid, returns `0x80000000` |

Measurements:

- `SSMS 1` → `EC[0x30]`: `0x00` → `0x40`, and `GSMS` then returns `0x101`
- `SSMS 0` → `EC[0x30]`: `0x40` → `0x00`, `GSMS` returns `0x100`
- `AUDC 2 1` → `EC[0x03]`: `0x45` → `0x25`, i.e. HAUM goes from 2 to 1
- with the hard-mute bit set, `SSMS 0` produced **zero change across all 256 EC
  bytes**

**Conclusion: this interface governs the soft mute (`HMUT`) and the HD Audio mode
(`HAUM`) and never touches the amplifier hard-mute bit. Hypothesis refuted.**

Incidentally, `thinkpad_acpi` already drives the same registers — the upstream
[PATCH v5 thinkpad-acpi: Improve hardware volume controls](https://platform-driver-x86.vger.kernel.narkive.com/NP1UaUae/patch-v5-thinkpad-acpi-improve-hardware-volume-controls)
uses `TP_EC_AUDIO_MUTESW_MSK` and the `SAUM` method, which are this `HMUT` and
`HAUM`.

### 4.2 Hypothesis: `_OSI` branching sends Windows and Linux down different paths

The DSDT does set `OSYS` / `WIN8` / `LNUX` from `_OSI`, but Linux answers true to
`Windows 2001` through `Windows 2015` and false to `"Linux"` by default, giving:

```
OSYS = 0x07DF (Windows 2015),  WIN8 = 1,  LNUX = 0
```

which is identical to Windows 10/11 (this machine's `/proc/cmdline` carries no
`acpi_osi` override). **The difference is not caused by OSI branching.
Hypothesis refuted.**

## 5. Evaluating the `\MBEC` alternative

The firmware exposes generic EC accessors at root scope:

```asl
Method (RBEC, 1) { Return (SMI (Zero, 0x03, Arg0, Zero, Zero)) }        // read
Method (WBEC, 2) {         SMI (Zero, 0x04, Arg0, Arg1, Zero)  }        // write
Method (MBEC, 3) {         SMI (Zero, 0x05, Arg0, Arg1, Arg2)  }        // read-modify-write
```

`\MBEC(0x3B, 0xFE, 0x00)` clears the target bit. Measured:

| Call | `EC[0x3b]` | Duration |
|---|---|---|
| `\MBEC 0x3B 0xFF 0x01` | `0x18` → `0x19` | 13 ms |
| `\MBEC 0x3B 0xFE 0x00` | `0x19` → `0x18` | 18 ms |

A full 256-byte EC diff shows **only byte `0x3b` changing** — no side effects.
`\RBEC` reads at four offsets matched `ec_sys` exactly.

**This path works, but was not adopted. Reasons below.**

### `\MBEC` is not what Windows uses

"Use the official method" is a tempting principle, but the evidence points the
other way:

1. **`H8DR` inverts the expectation.** Every `MBEC` call site in the firmware
   sits in an `Else` branch:

   ```asl
   If (H8DR) { HUBS = One }                  // direct EC field write
   Else      { MBEC (0x3B, 0xFF, 0x10) }     // SMI fallback
   ```

   `H8DR` is set to 1 by `EC._REG(3, 1)`, which fires once the OS installs an
   EmbeddedControl region handler. Windows has done that since Windows 2000, so
   `H8DR` is 1 under Windows too and the firmware never takes the `MBEC` branch
   there either. **`MBEC` is a backward-compatibility path for operating systems
   without EC operation-region support.**

2. **A Windows driver can barely reach it.** `IOCTL_ACPI_EVAL_METHOD` evaluates a
   four-character method name **relative to the ACPI device node that receives
   the IRP**, and `\MBEC` lives at root scope, under no device.

3. **A driver wanting an SMI would just issue one.** `MBEC` amounts to filling a
   parameter block and executing `out 0xB2, 0xF5`; an OEM kernel driver can do
   that in three lines without going through the ACPI interpreter.

**What Windows actually does remains unknown.** The cheapest way to find out:
download Lenovo's driver package, unpack it, and run
`strings -a *.sys | grep -xE "MBEC|WBEC|RBEC|SSMS|GSMS|SHDA|SAUM"`. Because
`IOCTL_ACPI_EVAL_METHOD` carries the method name as four bytes of plain ASCII, a
hit identifies the driver and the call site immediately. This does not require a
Windows installation.

## 6. Option comparison and selection

| Aspect | A: `ec_write()` (chosen) | B: `\MBEC` | C: SSDT override | D: `ec_sys` + script |
|---|---|---|---|---|
| Verified on this machine | yes | yes | not tested | yes (original fix) |
| Works on RHEL family | yes | yes | no (Secure Boot blocks ACPI table upgrade) | **no** (no `CONFIG_ACPI_EC_DEBUGFS`) |
| Secure Boot compatible | yes (MOK-signed) | yes (MOK-signed) | no | no (lockdown blocks debugfs writes) |
| Covers resume | yes | yes | no (`_INI` runs once) | yes (systemd) |
| Atomic read-modify-write | no | yes | — | no |
| Serialised with kernel EC driver | yes (`ec->mutex`) | no | — | yes |
| Upstream acceptability | high | none (OEM-private method) | none | none |

**Why A:**

1. The write path inside `ec_sys` *is* `ec_write()` (see
   [`drivers/acpi/ec_sys.c`](https://github.com/torvalds/linux/blob/master/drivers/acpi/ec_sys.c)),
   so option A issues **the same kernel call** as the
   [original `ec_sys` fix](https://github.com/hasukuyuki/Thinkpadx14-gen1-speaker-fix)
   and merely changes how it is triggered. Relative to the status quo it is pure
   subtraction: no debugfs dependency, no lockdown conflict, no shell processes,
   and the read-modify-write window shrinks from milliseconds to microseconds.
2. `ec_write()` is a path the kernel maintains. `\MBEC` is dead code under Linux,
   so Lenovo has no reason to regression-test it; a future BIOS could break it
   silently and nobody would notice.
3. The end goal is a fix in `thinkpad_acpi`, and upstream will only accept
   `ec_read` / `ec_write` — never a call into an undocumented OEM root-scope
   method. Choosing A now aligns with that.

**Known trade-off in option A:** there is a window between `ec_read` and
`ec_write`, and byte `0x3b` also holds live bits such as `KBLT` and `HUBS`. The
`_ON` / `_OFF` power resources at `DSDT.dsl:21268/21281` write `HUBS` and **may
fire during resume**. The window is microseconds wide and occurs twice per boot,
but it is not purely theoretical. Should this ever cause an observable problem,
switching to option B means replacing a single function, `tpx14_clear_mute()`.

## 7. Resolution: fixed in BIOS 1.10

Lenovo fixed this in firmware. BIOS 1.10 clears the bit itself, so on updated
machines there is nothing left for an operating system to do:

<https://think.lenovo.com.cn/support/driver/driverdetail.aspx?DEditid=161949>

That makes a kernel-side fix unnecessary, and no upstream patch was submitted.
The search below found nothing when it was run — 50001 archived messages by
subject, and message bodies across the most recent 800 — so as far as the
mailing list goes this defect was never discussed upstream at all.

```
https://lore.kernel.org/platform-driver-x86/?q=dfn:thinkpad_acpi.c+AND+s:speaker
https://lore.kernel.org/all/?q=nq:"17aa"+AND+nq:"513d"
https://lore.kernel.org/all/?q=nq:"X14 Gen 1"
```

lore's web search is behind bot protection and returns 403 to scripts; the open
git archive works instead:

```bash
git clone --depth=1 --bare https://lore.kernel.org/platform-driver-x86/0 pdx86-0.git
cd pdx86-0.git && git fetch --deepen=50000
git log --all --oneline -i --grep="thinkpad.*speaker"
```

What a `thinkpad_acpi` quirk would have looked like is recorded in
[`DEVELOPMENT.md`](DEVELOPMENT.md), in case the same route is ever useful for a
different machine.

## 8. Reproducing

```bash
sudo ./tools/dump-acpi.sh          # dump and disassemble this machine's ACPI tables
sudo ./tools/ec-read-acpi.sh       # read key EC registers without ec_sys
sudo ./tools/verify.sh             # end-to-end test of the module
```
