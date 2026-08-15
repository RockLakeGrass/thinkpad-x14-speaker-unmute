%global module_name thinkpad_x14_speaker_unmute

Name:           thinkpad-x14-speaker-unmute
Version:        1.0.1
Release:        1%{?dist}
Summary:        Clear the EC speaker-amplifier hard-mute bit on the ThinkPad X14 Gen 1

License:        GPL-2.0-or-later
URL:            https://git.rlgspace.com/thinkpad-quirks/thinkpad-x14-speaker-unmute
Source0:        %{name}-%{version}.tar.gz

BuildArch:      noarch

Requires:       dkms >= 2.2
Requires:       gcc
Requires:       make
Requires(post):  dkms
Requires(preun): dkms

%description
On the Lenovo ThinkPad X14 Gen 1 the Embedded Controller comes out of a cold
boot with the speaker amplifier hard-mute bit set (EC RAM 0x3b, bit 0). That
bit is unnamed in the firmware and no ACPI method clears it, so the built-in
speakers stay silent even though the codec, the pins and the mixer are all
configured correctly.

This package installs a small DKMS kernel module that clears the bit at boot
and after every resume, using the kernel's own ACPI EC accessors. Unlike the
ec_sys workaround it needs no debugfs, so it works on distributions built
without CONFIG_ACPI_EC_DEBUGFS and stays compatible with Secure Boot once the
module is signed.

The module carries a DMI allowlist and refuses to load on other models.

%prep
%autosetup

%install
install -d -m 0755 %{buildroot}%{_usrsrc}/%{name}-%{version}
install -m 0644 src/%{module_name}.c %{buildroot}%{_usrsrc}/%{name}-%{version}/
install -m 0644 src/Makefile         %{buildroot}%{_usrsrc}/%{name}-%{version}/
install -m 0644 src/dkms.conf        %{buildroot}%{_usrsrc}/%{name}-%{version}/

install -d -m 0755 %{buildroot}%{_prefix}/lib/modules-load.d
echo %{module_name} > %{buildroot}%{_prefix}/lib/modules-load.d/%{name}.conf

%post
dkms add -m %{name} -v %{version} --rpm_safe_upgrade || :
dkms build -m %{name} -v %{version} || :
dkms install -m %{name} -v %{version} --force || :
# Loading fails by design on hardware outside the allowlist, and under Secure
# Boot before the MOK is enrolled. Neither should fail the package install.
modprobe %{module_name} >/dev/null 2>&1 || :

%preun
if [ $1 -eq 0 ]; then
    modprobe -r %{module_name} >/dev/null 2>&1 || :
    dkms remove -m %{name} -v %{version} --all --rpm_safe_upgrade || :
fi

%files
%license LICENSE
%doc README.md README.zh-CN.md docs/DEVELOPMENT.md docs/FINDINGS.md docs/acpi-interface-map.md
%{_usrsrc}/%{name}-%{version}/
%{_prefix}/lib/modules-load.d/%{name}.conf

%changelog
* Sat Aug 15 2026 Hanming Wang <hanming.wang@rlgspace.com> - 1.0.1-1
- install.sh: stop /etc/os-release from overwriting the script's own VERSION,
  which made the DKMS install fail on every distribution
- Add a Chinese README and credit the original ec_sys fix
- Drop the unmaintained AUR PKGBUILD; Arch users use install.sh

* Sat Aug 15 2026 Hanming Wang <hanming.wang@rlgspace.com> - 1.0-1
- Initial release
