# thinkpad-x14g1-speaker-unmute

A small kernel module that fixes silent built-in speakers on the Lenovo ThinkPad
X14 Gen 1 under Linux, by clearing the EC's speaker-amplifier hard-mute bit at
boot and after every resume.

Unlike the common `ec_sys` + systemd-script workaround, this module does **not**
depend on debugfs. That makes it work on RHEL / Fedora / Rocky / AlmaLinux —
which do not ship `CONFIG_ACPI_EC_DEBUGFS` — and it stays compatible with Secure
Boot once signed.

## The problem

After a cold boot the built-in speakers are completely silent, even though:

- the Realtek ALC257 codec is detected;
- ALSA and PipeWire show the speakers as available and unmuted;
- headphones, Bluetooth and USB audio all work normally;
- a single suspend/resume cycle makes the speakers start working.

The cause is an EC speaker-amplifier hard-mute bit that survives a cold boot:

```
EC[0x3b] bit0 = 1
```

This bit sits at the very end of the audio path, after the HDA codec. Linux
therefore sees a perfectly configured audio chain whose final amplifier happens
to be hard-muted. The bit is **unnamed in the firmware** — no ACPI method
references it — so no operating system ever clears it. Firmware only clears it
on resume from S3, which is why suspending once fixes the sound.

Full analysis in [`docs/FINDINGS.md`](docs/FINDINGS.md).

## Supported hardware

| | |
|---|---|
| Model | Lenovo ThinkPad X14 Gen 1 |
| Verified BIOS | `R39ET27W (1.09)` |
| Verified machine | `21XMA000CD` (community reports match on `21XM0006CD` / BIOS 1.07) |

The module carries a DMI allowlist (`LENOVO` + `ThinkPad X14 Gen 1`) and
**refuses to load on anything else**.

> **Do not use this blindly on other models.** EC register layouts are specific
> to a model and firmware version. The same offset on a different machine could
> be a fan speed, a charge threshold, or anything else. To adapt this to another
> model, do your own differential analysis first — the method is documented in
> [`docs/FINDINGS.md`](docs/FINDINGS.md).

## Installation

### Debian / Ubuntu

```bash
sudo apt install dkms build-essential linux-headers-$(uname -r)
sudo ./install.sh
```

### RHEL / Fedora / Rocky / AlmaLinux

```bash
# dkms lives in EPEL on RHEL-family distributions
sudo dnf install epel-release          # skip on Fedora
sudo dnf install dkms gcc make kernel-devel-$(uname -r)
sudo ./install.sh
```

### Secure Boot

With Secure Boot enabled, out-of-tree modules must be signed. DKMS signs the
module with its own MOK automatically; you only need to enrol the public key
once:

```bash
sudo mokutil --import /var/lib/dkms/mok.pub
# choose a one-time password, reboot, then pick "Enroll MOK" in the blue
# MokManager screen and enter that password
```

On Ubuntu the key is usually at `/var/lib/shim-signed/mok/MOK.der`. `install.sh`
detects the Secure Boot state and points at the right path.

### Without DKMS

```bash
sudo ./install.sh --no-dkms
```

Builds and installs for the running kernel only. You must re-run it after every
kernel upgrade.

## Verifying

```bash
sudo dmesg | grep x14g1
```

Expected output:

```
x14g1_speaker_unmute: boot: EC[0x3b] 0x19 -> 0x18, speaker amplifier unmuted
```

If the bit was already clear — for example right after a resume — you get:

```
x14g1_speaker_unmute: boot: EC[0x3b]=0x18, bit0 already clear
```

An end-to-end self-test is included. It mutes the speakers for a few seconds and
restores them afterwards, and needs `ec_sys`, so it only runs on distributions
that ship it:

```bash
sudo ./tools/verify.sh
```

## Module parameters

| Parameter | Default | Description |
|---|---|---|
| `force` | `false` | Skip the DMI allowlist. **Only use this once you have confirmed the offset yourself.** |
| `ec_offset` | `0x3b` | EC RAM offset of the hard-mute byte |
| `ec_bit` | `0` | Bit index within that byte, 0-7 |

```bash
sudo modprobe x14g1_speaker_unmute force=1 ec_offset=0x3b ec_bit=0
```

To persist, write `/etc/modprobe.d/x14g1-speaker-unmute.conf`:

```
options x14g1_speaker_unmute ec_offset=0x3b ec_bit=0
```

## Uninstalling

```bash
sudo ./uninstall.sh
```

## How it works

The module registers a platform driver plus a platform device and runs the same
routine at two points:

- `.probe` — module load, i.e. boot
- `.resume` / `.thaw` / `.restore` — resume from S3 and from hibernation

The routine is a read-modify-write that touches only the target bit:

```c
ec_read(0x3b, &val);
if (val & BIT(0))
        ec_write(0x3b, val & ~BIT(0));
```

Preserving the other bits matters: byte `0x3b` also holds `KBLT` (keyboard
backlight), `HUBS` (USB port power) and other live flags.

`ec_read` and `ec_write` are exported by the kernel's ACPI EC driver
(`EXPORT_SYMBOL`). Each access takes that driver's mutex, so the writes are
serialised against every other in-kernel EC user — `thinkpad_acpi`, the battery
and thermal drivers, ACPI `_Qxx` event handlers.

The module ships a DMI modalias, so udev coldplug loads it automatically;
`install.sh` also drops a `/etc/modules-load.d/` entry as a fallback.

## Why not `ec_sys`

The `ec_sys` approach works fine on Debian-family distributions but hits two
walls on RHEL-family ones:

1. **The module does not exist.** Neither Fedora nor RHEL enables
   `CONFIG_ACPI_EC_DEBUGFS`
   ([Red Hat Bugzilla #1943318](https://bugzilla.redhat.com/show_bug.cgi?id=1943318)
   has been open for years; Debian
   [explicitly enabled it](https://salsa.debian.org/kernel-team/linux/-/merge_requests/1182/commits)).
2. **Even if it did, you could not write through it.** Secure Boot puts the
   kernel into `integrity` lockdown, where `LOCKDOWN_DEBUGFS` rejects writes to
   `/sys/kernel/debug/ec/ec0/io` with
   `debugfs access is restricted; see man kernel_lockdown.7`.

Meanwhile [`drivers/acpi/ec_sys.c`](https://github.com/torvalds/linux/blob/master/drivers/acpi/ec_sys.c)
is itself nothing more than a debugfs wrapper around `ec_read` / `ec_write`. So
this module performs **exactly the same kernel calls** as the `ec_sys` approach,
minus the intermediate debugfs layer that RHEL blocks.

Since Secure Boot requires signing an out-of-tree module either way, it is
simpler to sign this one than to sign a rebuilt `ec_sys` and then fight lockdown.

## Tools

| Script | Purpose |
|---|---|
| `tools/dump-acpi.sh` | Dump and disassemble the machine's own ACPI tables |
| `tools/ec-read-acpi.sh` | Read EC registers **without `ec_sys`**, through the firmware's `\RBEC` helper. The only ready-made way to inspect the EC on RHEL (still needs `acpi_call`). |
| `tools/verify.sh` | End-to-end test of the module's behaviour |

## Repository layout

```
x14g1_speaker_unmute.c        the kernel module
Makefile                      out-of-tree build
dkms.conf                     DKMS packaging
install.sh                    install via DKMS or direct build, with Secure Boot guidance
uninstall.sh                  removal
docs/FINDINGS.md              full investigation record, including refuted hypotheses
docs/acpi-interface-map.md    map of the firmware's ACPI audio and EC interfaces
tools/                        diagnostic and verification scripts
```

## Upstream status

As of August 2026 there is no upstream fix for this; every known fix is
out-of-tree. The natural upstream form is a DMI quirk in
`drivers/platform/x86/thinkpad_acpi.c` — that driver already uses `ec_read` /
`ec_write` against EC bytes `0x2F` and `0x30`, so one more bit is a natural
extension.

Search queries and submission target are documented in
[`docs/FINDINGS.md`, section 7](docs/FINDINGS.md).

## Risk

This module writes one bit to the Embedded Controller. The EC governs power,
thermals and charging; writing to it carelessly can put a machine into a state
that needs a full power cycle to recover from. For this particular bit:

- its location is backed by several independent lines of evidence
  ([`docs/FINDINGS.md`](docs/FINDINGS.md), section 3);
- the effect is reversible — setting and clearing it toggles sound in real time;
- a DMI allowlist prevents it from touching other models;
- the write preserves every other bit in the byte.

Even so, **only use this on a ThinkPad X14 Gen 1**.

## License

GPL-2.0-or-later. See [`LICENSE`](LICENSE).
