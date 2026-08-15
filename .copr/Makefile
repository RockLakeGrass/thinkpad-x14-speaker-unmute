# COPR entry point.
#
# COPR's "make_srpm" build method clones this repository, then runs
#
#     make -f .copr/Makefile srpm outdir=<dir> spec=<path>
#
# inside a mock chroot. Everything the SRPM needs must therefore be produced
# from the checkout alone, with no network access.
#
# The spec's Source0 is a tarball that is staged at build time rather than
# committed, which is why plain "rpkg" or "make_srpm" against the bare spec
# would fail: it would look for a tarball that is not in the repository.
# packaging/build-rpm.sh does that staging, so this just calls it and moves
# the resulting SRPM where COPR expects it.

srpm:
	dnf install -y rpm-build rpmdevtools tar gzip sed make
	bash packaging/build-rpm.sh
	mkdir -p $(outdir)
	cp dist/*.src.rpm $(outdir)/

.PHONY: srpm
