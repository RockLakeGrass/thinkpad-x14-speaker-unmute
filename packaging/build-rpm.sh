#!/bin/bash
# Build a noarch DKMS .rpm (and the SRPM) into dist/.
#
# The same spec file is what COPR builds from, so a failure here is a failure
# there too.
set -euo pipefail

PKG=thinkpad-x14-speaker-unmute
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
VER=$(sed -n 's/^PACKAGE_VERSION="\(.*\)"/\1/p' "${ROOT}/dkms.conf")
SPEC="${ROOT}/packaging/${PKG}.spec"

[ -n "$VER" ] || { echo "could not read PACKAGE_VERSION from dkms.conf" >&2; exit 1; }

SPEC_VER=$(rpmspec -q --qf '%{version}\n' "$SPEC" 2>/dev/null | head -1 || echo "")
if [ -n "$SPEC_VER" ] && [ "$SPEC_VER" != "$VER" ]; then
    echo "version mismatch: dkms.conf says ${VER}, spec says ${SPEC_VER}" >&2
    exit 1
fi

echo "==> building ${PKG} ${VER}"

TOP=$(mktemp -d)
trap 'rm -rf "$TOP"' EXIT
mkdir -p "${TOP}"/{SOURCES,SPECS,BUILD,RPMS,SRPMS}

# Tarball layout must match %autosetup's expectation: <name>-<version>/
STAGE="${TOP}/stage/${PKG}-${VER}"
mkdir -p "$STAGE"
cp -a "${ROOT}"/thinkpad_x14_speaker_unmute.c \
      "${ROOT}"/Makefile \
      "${ROOT}"/dkms.conf \
      "${ROOT}"/LICENSE \
      "${ROOT}"/README.md "$STAGE/"
mkdir -p "${STAGE}/docs"
cp -a "${ROOT}"/docs/*.md "${STAGE}/docs/"

tar -czf "${TOP}/SOURCES/${PKG}-${VER}.tar.gz" -C "${TOP}/stage" "${PKG}-${VER}"
cp "$SPEC" "${TOP}/SPECS/"

rpmbuild --define "_topdir ${TOP}" -ba "${TOP}/SPECS/$(basename "$SPEC")"

mkdir -p "${ROOT}/dist"
find "${TOP}/RPMS" "${TOP}/SRPMS" -name '*.rpm' -exec cp -v {} "${ROOT}/dist/" \;

echo "==> artefacts:"
ls -l "${ROOT}/dist"
