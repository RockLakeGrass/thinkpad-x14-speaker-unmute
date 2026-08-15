# Releasing

The canonical repository is the self-hosted GitLab instance at
`git.rlgspace.com`; GitHub is a push mirror. Releases are built by
`.gitlab-ci.yml`, which runs only when a tag is pushed.

    git@git.rlgspace.com:thinkpad-quirks/thinkpad-x14-speaker-unmute.git

## One-time setup

### Namespaces

The GitLab group and the GitHub organisation are both `thinkpad-quirks`; that
name and the `git.rlgspace.com` host are already baked into `README.md`,
`install.sh`, the spec, the `PKGBUILD`, `debian/control` and `debian/copyright`.

`install.sh` honours `TPX14_NAMESPACE` and `TPX14_GIT_HOST` from the
environment, so a fork or a staging instance can be tested without editing the
script.

COPR is the exception. Its owner is a Fedora Account System name, not the
GitLab group, so the README carries a separate `FAS-USER` placeholder that must
be filled in once the COPR project exists. Making the three match would require
requesting a FAS group, which is not worth the wait for a first release; the
project can be moved into a group later without breaking the GitLab side.

### Runner

Every job carries `tags: [linux, docker, amd64]` through the `default:` block in
`.gitlab-ci.yml`. That is not cosmetic: untagged jobs on this instance land on
arm64 runners, and while the packages themselves are `noarch`/`all`, the RPM
dist tag and the DKMS build environment both come from the builder.

The runner needs to pull `debian:12`, `fedora:44`, `almalinux:10` and
`registry.gitlab.com/gitlab-org/release-cli`. If the runner cannot reach
`registry.gitlab.com`, mirror the `release-cli` image locally and point the
`release` job at the mirror.

Validate changes to the pipeline before pushing:

```bash
glab ci lint .gitlab-ci.yml
```

### GitLab group and GitHub organisation

1. On `git.rlgspace.com`: **+ → New group**, path `thinkpad-quirks`, then
   create the `thinkpad-x14-speaker-unmute` project inside it. Visibility must
   be **Public** — COPR's builders and `makepkg` on users' machines clone
   anonymously.
2. On GitHub: create an organisation named `thinkpad-quirks` and an empty
   repository inside it.

### GitHub mirror

GitLab pushes to GitHub, not the other way round, so GitLab stays the single
place where tags are created.

1. On GitHub, create a fine-grained personal access token with
   `Contents: read and write` on the mirror repository.
2. On GitLab: **Settings → Repository → Mirroring repositories**.
3. Add `https://github.com/thinkpad-quirks/thinkpad-x14-speaker-unmute.git`,
   direction **Push**, password = the GitHub token, and tick **Mirror branches
   and tags**.

The mirror only carries the git history — release artefacts live in the GitLab
package registry. Either point GitHub visitors at `git.rlgspace.com` for
downloads, or attach the `.deb` and `.rpm` to a GitHub release as well.

### COPR

1. Create a project at <https://copr.fedorainfracloud.org>.
2. Add build targets: `fedora-44-x86_64` and `epel-10-x86_64`. The package is
   `noarch`, so one architecture per chroot is enough.

   Fedora is the real target: this is Panther Lake hardware and needs a recent
   kernel. `epel-10` is a courtesy build for RHEL 10 users who have replaced the
   stock 6.12 kernel. There is deliberately no `epel-9` — that kernel cannot
   drive this machine.

   Use the `epel-*` chroots rather than the bare `rhel-*` ones: `dkms` lives in
   EPEL, so a `rhel-*` chroot cannot resolve the dependency.

   These chroots mirror the CI matrix, so a green `build:rpm` predicts a green
   COPR build. When Fedora branches, add the new chroot here and bump the image
   in `.gitlab-ci.yml` together.
3. Add a package with source type **SCM**:
   - clone URL: `https://git.rlgspace.com/thinkpad-quirks/thinkpad-x14-speaker-unmute`
   - committish: the tag you want to build
   - spec file: `packaging/thinkpad-x14-speaker-unmute.spec`
   - build method: `rpkg` or `make_srpm`, whichever the project defaults to.

COPR's builders clone that URL anonymously over the public internet, which is
why the project has to stay public.

COPR builds the same spec that CI does, so a green `build:rpm` job is a good
predictor of a green COPR build.

### AUR

1. Register at <https://aur.archlinux.org> and upload an SSH public key.
2. `git clone ssh://aur@aur.archlinux.org/thinkpad-x14-speaker-unmute-dkms.git`
3. Copy in `packaging/PKGBUILD`, then:

   ```bash
   updpkgsums                       # fill in sha256sums
   makepkg --printsrcinfo > .SRCINFO
   git add PKGBUILD .SRCINFO && git commit && git push
   ```

The AUR PKGBUILD downloads the release tarball from `git.rlgspace.com`, so
`makepkg` on a user's machine fetches it anonymously — another reason the
project stays public.

`sha256sums` is currently `SKIP`; replace it with the real checksum of the
release tarball before publishing, so users are not trusting an unverified
download.

## Cutting a release

### 1. Bump the version in all five places

The pipeline cross-checks the first three and fails the `lint` or `build` stage
on a mismatch, but the last two are only caught by a human.

| File | Field |
|---|---|
| `src/dkms.conf` | `PACKAGE_VERSION` |
| `packaging/thinkpad-x14-speaker-unmute.spec` | `Version:` and a `%changelog` entry |
| `debian/changelog` | a new stanza (native versioning, so `1.1`, not `1.1-1`) |
| `install.sh` | `VERSION` |
| `packaging/PKGBUILD` | `pkgver` |

Also bump `MODULE_VERSION` in `src/thinkpad_x14_speaker_unmute.c`, and update the
version in the README's example filenames.

### 2. Test locally

```bash
make -C src && sudo ./tools/verify.sh   # module behaviour
shellcheck -S warning install.sh uninstall.sh tools/*.sh packaging/*.sh
glab ci lint .gitlab-ci.yml             # pipeline config
bash packaging/build-deb.sh             # needs debhelper, dh-dkms, dpkg-dev
bash packaging/build-rpm.sh             # needs rpm-build, rpmdevtools
```

Then install and remove the resulting packages once, to exercise the maintainer
scripts:

```bash
sudo apt install ./dist/*.deb && sudo apt purge thinkpad-x14-speaker-unmute-dkms
```

### 3. Tag and push

```bash
git tag -a v1.1 -m "v1.1"
git push origin main --tags
```

The pipeline then:

1. `lint` — shellcheck, spec parse, and a check that the tag matches
   `src/dkms.conf` and the spec.
2. `build:deb` on `debian:12`, `build:rpm` on `fedora:44` and `almalinux:10`.
3. `publish:generic` — uploads every artefact plus `install.sh` and
   `SHA256SUMS` to the generic package registry.
4. `publish:deb-registry` — also pushes the `.deb` to GitLab's Debian registry.
   That registry is enabled on this instance but is still an experimental
   GitLab feature, so the job is `allow_failure: true`; the `.deb` is always
   reachable through the generic registry and the release page.
5. `release` — creates the GitLab release, generating asset links from whatever
   was actually built rather than from hard-coded filenames.

### 4. Afterwards

- Trigger a COPR rebuild against the new tag.
- Update the AUR `pkgver` and `sha256sums`, regenerate `.SRCINFO`, push.
- Confirm the installer permalink resolves:
  `https://git.rlgspace.com/thinkpad-quirks/thinkpad-x14-speaker-unmute/-/releases/v1.1/downloads/install.sh`
- Confirm the GitHub mirror picked up the tag.
