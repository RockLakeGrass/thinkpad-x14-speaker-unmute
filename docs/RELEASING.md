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

COPR is the exception. Its owner is a Fedora Account System name, not the GitLab
group, so the project lives at `rocklakegrass/thinkpad-x14-speaker-unmute` and
the README says so. Making the three names match would require requesting a FAS
group; the project can be moved into one later without breaking the GitLab side,
at the cost of changing the `dnf copr enable` line users have already run.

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

The project is `rocklakegrass/thinkpad-x14-speaker-unmute`. It is already set
up; this section records the configuration so it can be recreated or audited.

1. Chroots: `fedora-44-x86_64` and `epel-10-x86_64`. The package is `noarch`,
   so one architecture per chroot is enough.

   Fedora is the real target: this is Panther Lake hardware and needs a recent
   kernel. `epel-10` is a courtesy build for RHEL 10 users who have replaced the
   stock 6.12 kernel. There is deliberately no `epel-9` — that kernel cannot
   drive this machine.

   Use the `epel-*` chroots rather than the bare `rhel-*` ones: `dkms` lives in
   EPEL, so a `rhel-*` chroot cannot resolve the dependency.

   These chroots mirror the CI matrix, so a green `build:rpm` predicts a green
   COPR build. When Fedora branches, add the new chroot here and bump the image
   in `.gitlab-ci.yml` together.

2. Project settings that are not defaults:
   - **Enable internet access during builds**: on. `.copr/Makefile` installs its
     own build dependencies and clones this repository.
   - **Follow Fedora branching**: on.

3. The package, source type **SCM**:

   | Field | Value |
   |---|---|
   | Clone URL | `https://git.rlgspace.com/thinkpad-quirks/thinkpad-x14-speaker-unmute.git` |
   | Committish | *(empty)* |
   | Subdirectory | *(empty)* |
   | Spec File | `packaging/thinkpad-x14-speaker-unmute.spec` |
   | Build method | **`make_srpm`** |
   | Auto-rebuild | on |

   `make_srpm` is not optional. The spec's `Source0` names a tarball that
   `packaging/build-rpm.sh` stages at build time rather than one committed to
   the repository, so `rpkg` would fail looking for a file that is not there.
   `.copr/Makefile` exists for exactly this.

   Committish stays empty on purpose: the webhook payload carries the pushed
   ref, and a hard-coded value would pin every manual rebuild to one old tag.

4. The webhook, so releases build themselves.

   COPR normally works out which package a tag belongs to by parsing the tag
   name, which it expects in the form `PKGNAME-VERSION`. Our tags are `v1.0`, so
   that inference fails and the package name has to be appended to the webhook
   URL explicitly — with underscores:

   ```
   https://copr.fedorainfracloud.org/webhooks/gitlab/<ID>/<UUID>/thinkpad_x14_speaker_unmute/
   ```

   The base URL, including the numeric project `<ID>` and the secret `<UUID>`,
   is on the COPR project's **Settings → Integrations** page. The UUID is a
   credential — anyone holding it can trigger builds — and can be regenerated
   there if it leaks.

   On the GitLab side, under **Settings → Webhooks**, enable **Tag push events**
   only and clear **Push events**, which is ticked by default. Otherwise every
   push to `main` starts a COPR build.

   Push tags one at a time: GitLab does not fire the tag-push hook when a single
   push carries several new tags.

COPR's builders clone the clone URL anonymously over the public internet, which
is why the GitLab project has to stay public.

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

A local build proves less than it looks like it does: this workstation has the
packaging toolchain installed, so a build dependency missing from the CI image
still succeeds here. That is exactly how the `dh-sequence-dkms` gap reached a
tagged pipeline. To test what CI will actually see, build in the same clean
container:

```bash
docker run --rm -v "$PWD:/w:ro" debian:12 bash -c '
  cp -a /w /tmp/s && cd /tmp/s
  apt-get update -qq
  apt-get install -y -qq dkms dh-dkms debhelper dpkg-dev build-essential fakeroot
  bash packaging/build-deb.sh'
```

The same applies to `fedora:44` and `almalinux:10` for the RPMs.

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
4. `publish:deb-registry` — also pushes the `.deb` to GitLab's Debian registry,
   which is what gives Debian and Ubuntu users an `apt` repository rather than
   a file to download. See the notes below; the job is `allow_failure: true`,
   and the `.deb` is always reachable through the generic registry and the
   release page regardless.
5. `release` — creates the GitLab release, generating asset links from whatever
   was actually built rather than from hard-coded filenames.

#### The Debian registry, specifically

Three things about it are easy to get wrong, and all three return `404` rather
than something that points at the cause. The first tagged pipeline hit all
three at once:

- **The upload endpoint does not take a `JOB-TOKEN` header.** It wants basic
  auth with the literal username `gitlab-ci-token` and `$CI_JOB_TOKEN` as the
  password. The header form works only for the *distributions* API, which is
  why the job uses both styles a few lines apart.
- **A distribution has to exist before anything can be uploaded into it.** The
  job creates `$DEB_CODENAME` on every run and ignores the error when it is
  already there.
- **`distribution` and `component` must be given as query parameters** when
  uploading a bare `.deb`. Normally that metadata rides along in a `.changes`
  file, but `build-deb.sh` builds binary-only and deletes it.

Also worth knowing: the registry is behind a feature flag an administrator has
to enable, GitLab labels it an Experiment that "isn't ready for production use"
with known security vulnerabilities, and it is disabled outright in FIPS mode —
in which case these endpoints 404 no matter how the request is formed. That is
why the job may fail without blocking a release.

### 4. Afterwards

- Confirm COPR built the tag. The webhook fires on the tag push, so this should
  need no action; if nothing appears, check the GitLab webhook's delivery log
  before rebuilding by hand.
- Update the AUR `pkgver` and `sha256sums`, regenerate `.SRCINFO`, push.
- Confirm the installer permalink resolves:
  `https://git.rlgspace.com/thinkpad-quirks/thinkpad-x14-speaker-unmute/-/releases/v1.1/downloads/install.sh`
- Confirm the GitHub mirror picked up the tag.
