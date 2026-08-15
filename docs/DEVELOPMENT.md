# Development

Background, build and test instructions for people working on this module —
or adapting it to another machine. The evidence behind every claim here is in
[`FINDINGS.md`](FINDINGS.md); this document assumes the conclusions and gets on
with the code.

## The defect

After a cold boot the Embedded Controller comes up with the speaker-amplifier
hard-mute bit set:

```
EC[0x3b] bit0 = 1
```

The bit sits at the very end of the audio path, behind the HDA codec. Linux
therefore sees a fully configured audio chain — the Realtek ALC257 is detected,
the pins are unmuted, ALSA and PipeWire report the sink as available — while the
amplifier after it is hard-muted. Headphones, Bluetooth and USB audio bypass
that amplifier and are unaffected.

The bit is **unnamed in the firmware**: the DSDT's `ECOR` field declaration
leaves it anonymous, so no AML method can reference it and no operating system
ever clears it. Firmware does clear it on resume from S3, which is why one
suspend/resume cycle brings the speakers back.

## How the module works

It registers a platform driver plus a platform device and runs the same routine
at two points:

- `.probe` — module load, i.e. boot
- `.resume` / `.thaw` / `.restore` — resume from S3 and from hibernation

The routine is a read-modify-write that touches only the target bit:

```c
ec_read(0x3b, &val);
if (val & BIT(0))
        ec_write(0x3b, val & ~BIT(0));
```

Preserving the other bits matters: byte `0x3b` also carries `KBLT` (keyboard
backlight), `HUBS` (USB port power) and other live flags.

`ec_read` and `ec_write` are `EXPORT_SYMBOL`ed by the kernel's ACPI EC driver.
Each access takes that driver's mutex, so the writes are serialised against
every other in-kernel EC user — `thinkpad_acpi`, the battery and thermal
drivers, ACPI `_Qxx` event handlers.

The sequence as a whole is *not* atomic. The window between the read and the
write is microseconds wide and is entered twice per boot, but byte `0x3b` does
carry live bits and the `_ON` / `_OFF` power resources that write `HUBS` may
fire during resume. If that ever causes an observable problem, the firmware's
`\MBEC` helper performs an atomic read-modify-write via SMI, and switching to it
means replacing exactly one function, `tpx14_clear_mute()`. See
[`FINDINGS.md`, section 5](FINDINGS.md) for why it was not chosen.

The module ships a DMI modalias, so udev coldplug loads it automatically. A
`modules-load.d` fragment is installed as a fallback — under `/usr/lib` by the
packages, since it is vendor configuration rather than something you edit, and
under `/etc` by `install.sh`, which is a local administrative action.

## Why not `ec_sys`

The `ec_sys` + systemd-oneshot approach — the one most people find first — works
on Debian-family distributions but hits two walls elsewhere:

1. **The module does not exist.** Neither Fedora nor RHEL enables
   `CONFIG_ACPI_EC_DEBUGFS`
   ([Red Hat Bugzilla #1943318](https://bugzilla.redhat.com/show_bug.cgi?id=1943318)
   has been open for years; Debian
   [explicitly enabled it](https://salsa.debian.org/kernel-team/linux/-/merge_requests/1182/commits)).
2. **Even where it exists, you may not write through it.** Secure Boot puts the
   kernel into `integrity` lockdown, where `LOCKDOWN_DEBUGFS` rejects writes to
   `/sys/kernel/debug/ec/ec0/io` with
   `debugfs access is restricted; see man kernel_lockdown.7`.

Meanwhile [`drivers/acpi/ec_sys.c`](https://github.com/torvalds/linux/blob/master/drivers/acpi/ec_sys.c)
is itself nothing more than a debugfs wrapper around `ec_read` / `ec_write`, so
this module makes **exactly the same kernel calls**, minus the debugfs layer
that RHEL blocks. Since Secure Boot requires signing an out-of-tree module
either way, signing this one is simpler than signing a rebuilt `ec_sys` and then
fighting lockdown.

## Module parameters

| Parameter | Default | Description |
|---|---|---|
| `force` | `false` | Skip the DMI allowlist |
| `ec_offset` | `0x3b` | EC RAM offset of the hard-mute byte |
| `ec_bit` | `0` | Bit index within that byte, 0-7 |

```bash
sudo modprobe thinkpad_x14_speaker_unmute ec_offset=0x3b ec_bit=0
```

To persist, write `/etc/modprobe.d/thinkpad-x14-speaker-unmute.conf`:

```
options thinkpad_x14_speaker_unmute ec_offset=0x3b ec_bit=0
```

`ec_offset` and `ec_bit` exist so a different machine can be probed without
recompiling. `force` bypasses the DMI allowlist and should only be combined with
them once you have established the correct offset on your own hardware — see
"Porting to another model" below.

## Building and testing

```bash
make                                    # build against the running kernel
sudo insmod ./thinkpad_x14_speaker_unmute.ko
sudo dmesg | tail
sudo rmmod thinkpad_x14_speaker_unmute
```

End-to-end self-test — it sets the hard-mute bit by hand, loads the module and
checks the bit was cleared. The speakers are muted for a few seconds and
restored afterwards:

```bash
sudo ./tools/verify.sh
```

It needs `ec_sys` to create the test condition, so it only runs on distributions
that ship the module. Elsewhere, rely on `dmesg` and on actually listening.

The resume path cannot be tested without suspending. Do it once by hand and look
for a second, `resume:`-prefixed line:

```bash
systemctl suspend
# ... wake the machine ...
sudo dmesg | grep thinkpad_x14
```

## Tools

| Script | Purpose |
|---|---|
| `tools/dump-acpi.sh` | Dump and disassemble this machine's own ACPI tables |
| `tools/ec-read-acpi.sh` | Read EC registers **without `ec_sys`**, through the firmware's `\RBEC` helper. The only ready-made way to inspect the EC on RHEL — still needs `acpi_call`. |
| `tools/verify.sh` | End-to-end test of the module's behaviour |

## Packaging

```bash
bash packaging/build-deb.sh     # needs debhelper, dh-dkms, dpkg-dev
bash packaging/build-rpm.sh     # needs rpm-build, rpmdevtools
```

Both write into `dist/`. Two things are easy to get wrong:

- `dh_dkms` only does anything if `debian/<package>.dkms` exists — that file is
  what points it at `dkms.conf`. Without it you get a package with no
  `dkms.conf` and no maintainer scripts, and no error.
- `dkms mkdeb` / `dkms mkrpm` were removed in dkms 3.x. The Debian package is
  built with the standard `dpkg-buildpackage` toolchain instead.

CI (`.gitlab-ci.yml`) runs only on tags: it lints, builds the `.deb` on
`debian:12` and the `.rpm` on `almalinux:9` and `fedora:41`, publishes to the
package registries and creates the release. Validate pipeline changes with
`glab ci lint .gitlab-ci.yml` before pushing. Release procedure and
distribution-channel setup are in [`RELEASING.md`](RELEASING.md).

## Repository layout

```
thinkpad_x14_speaker_unmute.c   the kernel module
Makefile                        out-of-tree build
dkms.conf                       DKMS registration
install.sh                      cross-distribution installer / uninstaller
uninstall.sh                    thin wrapper around install.sh --uninstall
.gitlab-ci.yml                  tag-triggered build, publish and release pipeline
debian/                         Debian packaging (dh-dkms)
packaging/*.spec                RPM packaging, also used by COPR
packaging/PKGBUILD              Arch packaging for the AUR
packaging/build-deb.sh          build the .deb into dist/
packaging/build-rpm.sh          build the .rpm and .src.rpm into dist/
docs/DEVELOPMENT.md             this file
docs/FINDINGS.md                investigation record, including refuted hypotheses
docs/acpi-interface-map.md      map of the firmware's ACPI audio and EC interfaces
docs/RELEASING.md               release checklist and distribution channel setup
tools/                          diagnostic and verification scripts
```

## Porting to another model

The DMI allowlist is not a formality. EC register layouts are specific to a
model and firmware version; the same offset on a different machine could be a
charge threshold, a fan target or something worse. If you have the same symptom
on another ThinkPad, establish the offset yourself before touching it:

1. Dump the tables with `tools/dump-acpi.sh` and find the EC's
   `OperationRegion` — either an `EmbeddedControl` region or, as here, a
   `SystemMemory` mirror. If it is a mirror, prove the mapping has no offset
   before trusting the field layout ([`FINDINGS.md`, section 3](FINDINGS.md)
   shows how the firmware's own double declaration settles it).
2. Diff a full 256-byte EC dump between the silent state and the working state
   (after a suspend/resume). Candidate bits are the ones that differ.
3. Toggle a candidate and listen. The effect is immediate and reversible.
4. Check the surrounding field names. An *unnamed* bit is a strong signal:
   named bits are usually driven by some ACPI method already.

Then load the module with `force=1 ec_offset=… ec_bit=…` to confirm before
adding a DMI entry.

## Upstream

As of August 2026 there is no upstream fix; every known workaround is
out-of-tree. The natural upstream form is a DMI quirk in
`drivers/platform/x86/thinkpad_acpi.c`, which already uses `ec_read` / `ec_write`
against EC bytes `0x2F` and `0x30` — one more bit is a small extension. Submit
to `platform-driver-x86@vger.kernel.org`.

Search queries for checking whether someone got there first are in
[`FINDINGS.md`, section 7](FINDINGS.md).
