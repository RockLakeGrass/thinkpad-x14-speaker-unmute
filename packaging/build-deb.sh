#!/bin/bash
# Build the source-only DKMS .deb into dist/.
#
# dkms 3.x dropped the `mkdeb` subcommand, so this uses the standard Debian
# toolchain: debhelper plus dh-dkms (pulled in through dh-sequence-dkms).
#
# Build dependencies: debhelper, dh-dkms, dpkg-dev, fakeroot.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

DKMS_VERSION=$(sed -n 's/^PACKAGE_VERSION="\(.*\)"/\1/p' src/dkms.conf)
DEB_VERSION=$(dpkg-parsechangelog -l debian/changelog -SVersion)

[ -n "$DKMS_VERSION" ] || { echo "could not read PACKAGE_VERSION from src/dkms.conf" >&2; exit 1; }

if [ "$DKMS_VERSION" != "$DEB_VERSION" ]; then
    echo "version mismatch: src/dkms.conf says ${DKMS_VERSION}, debian/changelog says ${DEB_VERSION}" >&2
    exit 1
fi

echo "==> building thinkpad-x14-speaker-unmute ${DEB_VERSION}"

# -b: binary only, no source package. -us -uc: unsigned; releases are verified
# through SHA256SUMS instead.
dpkg-buildpackage -b -us -uc

mkdir -p dist
mv -v ../*.deb dist/ 2>/dev/null || { echo "no .deb was produced" >&2; exit 1; }
rm -f ../*.buildinfo ../*.changes

echo "==> artefacts:"
ls -l dist
