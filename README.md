# thinkpad-x14-speaker-unmute

**English** · [简体中文](README.zh-CN.md)

> ## Deprecated — fixed in BIOS 1.10
>
> **Update your BIOS instead of installing this.** Lenovo fixed the defect in
> BIOS version 1.10; the firmware now clears the bit itself, so this module has
> nothing left to do.
>
> Download it from
> [Lenovo's driver page](https://think.lenovo.com.cn/support/driver/driverdetail.aspx?DEditid=161949),
> then remove this module if you installed it:
>
> ```bash
> sudo apt purge thinkpad-x14-speaker-unmute-dkms   # Debian / Ubuntu
> sudo dnf remove thinkpad-x14-speaker-unmute       # Fedora / RHEL
> sudo bash install.sh --uninstall                  # installer script
> ```
>
> The repository stays up for anyone still on BIOS 1.09 or earlier, and because
> the investigation in [`docs/FINDINGS.md`](docs/FINDINGS.md) documents how the
> EC register was located — which may help someone facing a similar defect on
> another machine. It is no longer maintained.

The built-in speakers of the Lenovo ThinkPad X14 Gen 1 are silent under Linux
after a cold boot, on **BIOS 1.09 and earlier**. This kernel module fixes it.

Everything else works — headphones, Bluetooth, USB audio — and a single
suspend/resume cycle makes the speakers come back. The cause is a mute bit in
the Embedded Controller that nothing ever clears at boot. The module clears it,
at load time and after every resume.

## Supported hardware

| | |
|---|---|
| Model | Lenovo ThinkPad X14 Gen 1 |
| Affected BIOS | 1.09 and earlier |
| Fixed in BIOS | **1.10** — upgrade instead of using this |
| Verified on | `21XMA000CD`, BIOS `R39ET27W (1.09)` |
| Also reported | `21XM0006CD`, BIOS 1.07 |

The module refuses to load on anything else.

> **Do not use this on other models.** It writes to an Embedded Controller
> register. EC layouts are specific to a model and firmware version, and the
> same offset on another machine could be a charge threshold or a fan speed.

### A note on distributions

This is Panther Lake hardware, so it needs a recent kernel. Fedora and current
Ubuntu / Debian releases are the sensible choices, and are what the packages
target.

An `.el10` package is built as well, but only for people running RHEL 10 (or
Rocky / AlmaLinux 10) who have **replaced the stock kernel** with a newer one —
the 6.12 kernel RHEL 10 ships does not support this machine. There is no `.el9`
package: that kernel cannot drive this hardware at all.

## Install

All of the options below install the same DKMS module, so it is rebuilt
automatically on kernel upgrades. Pick whichever suits your distribution.

### Packages

Grab the `.deb` or `.rpm` from the
[releases page](https://git.rlgspace.com/thinkpad-quirks/thinkpad-x14-speaker-unmute/-/releases)
(`SHA256SUMS` is published alongside them):

```bash
# Fedora
sudo dnf install ./thinkpad-x14-speaker-unmute-1.0.1-1.fc44.noarch.rpm

# Debian / Ubuntu
sudo apt install ./thinkpad-x14-speaker-unmute-dkms_1.0.1_all.deb
```

`dkms` is required. On Fedora it is in the main repositories; on RHEL 10 it
comes from EPEL (`sudo dnf install epel-release`).

### COPR (Fedora)

```bash
sudo dnf copr enable rocklakegrass/thinkpad-x14-speaker-unmute
sudo dnf install thinkpad-x14-speaker-unmute
```

Also carries an EPEL 10 build for the RHEL 10 case described above.

### Installer script (Arch, openSUSE, anything else)

This is the route for Arch — there is no AUR package. It detects `apt`, `dnf`,
`pacman` or `zypper`, installs the build dependencies and registers the module
with DKMS, so it is rebuilt on kernel upgrades just like the packages are.

```bash
curl -fsSLO https://git.rlgspace.com/thinkpad-quirks/thinkpad-x14-speaker-unmute/-/releases/v1.0.1/downloads/install.sh
less install.sh
sudo bash install.sh
```

The one-liner works too, at the usual cost of running code you have not read:

```bash
curl -fsSL https://git.rlgspace.com/thinkpad-quirks/thinkpad-x14-speaker-unmute/-/releases/v1.0.1/downloads/install.sh | sudo bash
```

| Flag | Effect |
|---|---|
| `--no-dkms` | Build for the running kernel only; re-run after each kernel upgrade |
| `--uninstall` | Remove the module, the DKMS entry and the boot-time config |
| `--force` | Install on hardware outside the allowlist — see the warning above |

If you would rather install this from the AUR, open an issue saying so. Nobody
has asked yet, and that is the only thing keeping it unpackaged.

### From source

```bash
git clone https://git.rlgspace.com/thinkpad-quirks/thinkpad-x14-speaker-unmute
cd thinkpad-x14-speaker-unmute
sudo ./install.sh
```

### Secure Boot

With Secure Boot enabled, out-of-tree modules must be signed. DKMS signs the
module with its own key automatically; you only need to enrol the public key
once:

```bash
sudo mokutil --import /var/lib/dkms/mok.pub
# pick a one-time password, reboot, choose "Enroll MOK" in the blue MokManager
# screen, and enter that password
```

On Ubuntu the key is usually `/var/lib/shim-signed/mok/MOK.der`. `install.sh`
detects the Secure Boot state and points at the right path.

With Secure Boot disabled there is nothing to do, and `dmesg` will carry a
`module verification failed` line — see [Troubleshooting](#troubleshooting).

## Check that it worked

The speakers should work after a reboot. To confirm:

```bash
sudo dmesg | grep thinkpad_x14
```

```
thinkpad_x14_speaker_unmute: boot: EC[0x3b] 0x19 -> 0x18, speaker amplifier unmuted
```

If the bit was already clear — for instance right after a resume — the message
reads `EC[0x3b]=0x18, bit0 already clear` instead. Both are fine.

## Uninstall

```bash
sudo apt purge thinkpad-x14-speaker-unmute-dkms   # Debian / Ubuntu
sudo dnf remove thinkpad-x14-speaker-unmute       # Fedora / RHEL
sudo bash install.sh --uninstall                  # installer script
```

After a reboot the speakers revert to being silent.

## Troubleshooting

**No `thinkpad_x14` lines in `dmesg`.** The module did not load. Check
`sudo modprobe thinkpad_x14_speaker_unmute` — with Secure Boot on, an unenrolled
key gives `Key was rejected by service`, and `journalctl -k | grep Lockdown`
confirms it.

**`dmesg` says `module verification failed: signature and/or required key
missing`.** Harmless, and expected when Secure Boot is off. The module *is*
signed — `modinfo thinkpad_x14_speaker_unmute | grep signer` shows the
signature. What is missing is a key to check it against: MOK keys are loaded
into the kernel by shim, and shim only does that when Secure Boot is enabled,
so with it off the kernel has no trusted keys at all. It logs the warning, marks
itself tainted, and loads the module anyway. Turning Secure Boot on is what
makes the existing signature count; nothing else needs fixing.

**Still silent, but `dmesg` says "unmuted".** Then the mute is somewhere else:
check the ALSA mixer (`alsamixer`) and the output device selected in your
desktop's sound settings.

**Sound works, but is lost after suspend.** Please open an issue with
`sudo dmesg | grep thinkpad_x14` from after the resume.

## Documentation

- [`docs/DEVELOPMENT.md`](docs/DEVELOPMENT.md) — how the module works, building,
  testing, packaging, module parameters, repository layout
- [`docs/FINDINGS.md`](docs/FINDINGS.md) — the full investigation: root cause,
  evidence, the hypotheses that were refuted, and why this approach was chosen
- [`docs/acpi-interface-map.md`](docs/acpi-interface-map.md) — map of the
  firmware's ACPI audio and EC interfaces
- [`docs/RELEASING.md`](docs/RELEASING.md) — release checklist

## Acknowledgements

The `EC[0x3b] bit0` offset was first identified by
[hasukuyuki/Thinkpadx14-gen1-speaker-fix](https://github.com/hasukuyuki/Thinkpadx14-gen1-speaker-fix),
which clears the bit with `ec_sys` and a systemd unit. That project is where
this one started; the analysis behind the offset is its work.

This is a rewrite as a kernel module rather than a different discovery. It
exists because `ec_sys` is a debugfs interface: Fedora and RHEL do not build
`CONFIG_ACPI_EC_DEBUGFS` at all, and where it does exist, Secure Boot's
`integrity` lockdown rejects writes through it. Dropping debugfs also brings
resume handling into the driver instead of a service, and shortens the
read-modify-write window from milliseconds to microseconds. The kernel calls
underneath are the same `ec_read` / `ec_write` pair either way.

Also useful:

- The [Arch Linux forum thread](https://bbs.archlinux.org/viewtopic.php?id=313510)
  reporting the same symptom on the same model and HDA subsystem ID, which
  confirmed this is a firmware defect rather than one faulty machine.

## License

GPL-2.0-or-later. See [`LICENSE`](LICENSE).
