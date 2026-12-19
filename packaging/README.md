# Packaging Ain Imager (fork builds)

This directory packages a branch of this fork, by default `sky-map-overlay`,
as version `3.2-0+skymap1`:

- **Linux:** `.deb` packages for amd64 and arm64 are built in Docker and
  published as a GPG-signed apt repository on GitHub Pages.
- **macOS:** a `.dmg` is built on a Mac and installed through a Homebrew tap
  cask. macOS has no apt.

Upstream's packaging is reused. The Docker build runs the repository's own
`debian/` directory and `scripts/builddeb.sh`, the same way
`scripts/build_in_docker.sh` does. The macOS build runs `macos_deploy.sh`.

**Run the `packaging/...` scripts from the root of your `indigo_imager`
checkout** (for example `cd ~/indigo_imager`), not from the apt repository
clone (`~/ain-apt`) or the tap repository. The `packaging/...` and `dist/...`
paths are relative to that root. The apt repository clone is only passed to
the scripts as an argument.

## Why not a Launchpad PPA

Launchpad builds signed *source* packages on its own servers. It builds only
for Ubuntu, and its builders have no network access. Ain Imager build-depends
on `indigo3`, which exists only in upstream's GitHub Pages repository
(`indigo-astronomy.github.io/indigo_ppa`), not on Launchpad. A PPA would
therefore first need INDIGO itself packaged as a Launchpad source package, and
INDIGO bundles vendor SDK binaries. The Docker-built `.deb`s go into a
self-hosted signed repository instead. Upstream ships the same way, except
that upstream's repository is unsigned.

## Packages and versions

| | |
|---|---|
| Package | `ain-imager-indigo3` (built against INDIGO 3, `Depends: indigo3 (>= ...)`) |
| Version | `3.2-0+skymap1`, which sorts above upstream's `3.2-0`; since `4.0-0+skymap5` based on upstream's 4.0-0 |
| INDIGO | from `4.0-0+skymap5` on, also `indigo3 3.0-12~ain1`, built from INDIGO master (see below) |
| Built on | Debian 12 bookworm, like upstream's `indigo3` packages |
| Tested on | Debian 12, Debian 13, Ubuntu 24.04, Ubuntu 26.04 (amd64 and arm64) |

Upstream's repository also has an `ain-imager-indigo3` package, and users
add both repositories. The install steps therefore pin `ain-imager-indigo3`
to this repository (`Pin-Priority: 900` on `o=ain-apt`). Without the pin, a
newer upstream release (`3.2-1`, `3.3-0`) would replace this build on the
next `apt upgrade`. With it, users stay on this build until you publish the
next one; to ship upstream's changes, merge the upstream tag and rebuild as
`<upstream-version>+skymap1`.

## Linux: build the `.deb`s

Requires Docker with buildx. On an Apple Silicon Mac, amd64 builds run under
emulation.

```bash
packaging/apt/build_debs.sh                       # sky-map-overlay, amd64 + arm64 -> dist/debs/
packaging/apt/build_debs.sh -a arm64              # one architecture
packaging/apt/build_debs.sh -r master -v 3.2-0    # another ref / version
```

The source comes from the committed ref (`git archive`), so uncommitted
changes are not packaged.

Each package depends on at least the `indigo3` it was compiled against
(`indigo3 (>= <version>)`): `libindigo_client.so` has no shlibs file, so
`dpkg-shlibdeps` cannot add that itself.

## Linux: INDIGO newer than upstream's packages

When the branch needs INDIGO that upstream has not published yet (since
`4.0-0+skymap5`: the scheduler needs INDIGO master's Scheduler Agent, which
`indigo3 3.0-11` lacks), build `indigo3` from your INDIGO checkout and
publish it in this repository next to Ain Imager:

```bash
packaging/apt/build_indigo_debs.sh               # ./indigo (your ~/indigo), amd64 + arm64 -> dist/indigo-debs/
INDIGO_APT_SOURCE="deb [trusted=yes] http://host.docker.internal:8765/local-indigo ./" \
  packaging/apt/build_debs.sh -v 4.0-0+skymap5    # build Ain Imager against it
packaging/apt/update_repo.sh ~/ain-apt dist/indigo-debs/indigo3_*.deb dist/debs/*skymap5*.deb
```

`build_indigo_debs.sh` follows INDIGO's own `tools/build_debs.sh` and adds
a pre-release marker to the version: build 12 becomes `3.0-12~ain1`. That
sorts above upstream's `3.0-11`, so `apt upgrade` installs it, and below
upstream's own `3.0-12`, so apt moves to upstream's package once it is
published. Users' `sources.list` does not change. They do run a development
INDIGO, the server and drivers included, until then.

To build Ain Imager against it, `build_debs.sh` needs an apt source that
has the new `indigo3` (and `indigo-astrometry`, which it depends on), given
as `INDIGO_APT_SOURCE`. For example, put the new `indigo3_*.deb` files and
upstream's `indigo-astrometry` packages in a directory, index it with
`dpkg-scanpackages . > Packages`, and serve it with
`python3 -m http.server 8765 --bind 127.0.0.1` from its parent directory.

## Linux: one-time repository setup (you run these)

1. Create a signing key. gpg asks for a passphrase. The user ID only labels
   the key; it does not have to contain an email address.

   ```bash
   brew install gnupg
   gpg --quick-generate-key "Ain apt repository" ed25519 sign 3y
   gpg --list-secret-keys --keyid-format long "Ain apt repository"
   ```

   Back up the secret key offline. If it is lost, you cannot sign updates
   that existing users' keyrings accept.

2. On GitHub, create an empty public repository `rohan5sep/ain-apt`. Then,
   under **Settings → Pages**, choose **Deploy from a branch**, `main`,
   `/ (root)`.

3. Clone it:

   ```bash
   git clone https://github.com/rohan5sep/ain-apt.git ~/ain-apt
   ```

## Linux: publish a release (you run the last two steps)

```bash
cd ~/indigo_imager                               # your indigo_imager checkout
packaging/apt/build_debs.sh
packaging/apt/update_repo.sh ~/ain-apt dist/debs/*.deb
packaging/apt/test_install.sh ~/ain-apt          # optional: clean-container test, see below
```

```bash
packaging/apt/sign_repo.sh ~/ain-apt <KEY-ID>
```

```bash
cd ~/ain-apt && git add -A && git commit -m "ain-imager-indigo3 3.2-0+skymap1" && git push
```

`update_repo.sh` copies the packages into `pool/` and regenerates
`dists/stable/` with `apt-ftparchive` in a container. It removes the old
signatures, so sign after every update. `sign_repo.sh` writes `InRelease`,
`Release.gpg` and the public keys `ain-apt.gpg` and `ain-apt.asc`. Old
versions stay in `pool/` until you delete them; each Ain Imager release adds
about 25 MB, each `indigo3` build about 130 MB (amd64 + arm64), and GitHub
Pages sites are limited to 1 GB. GitHub also refuses files over 100 MiB,
which is why `build_indigo_debs.sh` repacks the `indigo3` packages with
`xz -9e`.

Repository layout:

```
ain-apt/
  .nojekyll
  ain-apt.gpg  ain-apt.asc
  dists/stable/{Release,InRelease,Release.gpg}
  dists/stable/main/binary-{amd64,arm64}/Packages{,.gz}
  pool/main/a/ain-imager-indigo3/ain-imager-indigo3_3.2-0+skymap1_{amd64,arm64}.deb
  pool/main/i/indigo3/indigo3_3.0-12~ain1_{amd64,arm64}.deb      (when built from source)
```

After the first push, check that Pages serves the files:

```bash
curl -fsSI https://rohan5sep.github.io/ain-apt/dists/stable/InRelease
```

```bash
curl -fsSI "https://rohan5sep.github.io/ain-apt/pool/main/a/ain-imager-indigo3/ain-imager-indigo3_3.2-0%2Bskymap1_arm64.deb"
```

## Install (Linux)

These instructions are for Debian 12+ and Ubuntu 24.04+ on amd64 or arm64.
Ain Imager comes from this repository. `indigo3` comes from whichever
repository has the higher version: this one while it carries a build newer
than upstream's, otherwise upstream's. `indigo-astrometry` always comes from
upstream's.

```bash
sudo apt-get install -y ca-certificates curl
sudo install -d -m 0755 /etc/apt/keyrings
echo 'deb [trusted=yes] https://indigo-astronomy.github.io/indigo_ppa/ppa indigo main' | sudo tee /etc/apt/sources.list.d/indigo.list
curl -fsSL https://rohan5sep.github.io/ain-apt/ain-apt.gpg | sudo tee /etc/apt/keyrings/ain-apt.gpg >/dev/null
echo 'deb [signed-by=/etc/apt/keyrings/ain-apt.gpg] https://rohan5sep.github.io/ain-apt stable main' | sudo tee /etc/apt/sources.list.d/ain-apt.list
printf 'Package: ain-imager-indigo3\nPin: release o=ain-apt\nPin-Priority: 900\n' | sudo tee /etc/apt/preferences.d/ain-apt.pref
sudo apt-get update
sudo apt-get install ain-imager-indigo3
```

The upstream INDIGO line uses `trusted=yes` because upstream does not sign
its repository; these are upstream's own instructions. Only this
repository's line is signature-checked.

The `preferences.d` file keeps `ain-imager-indigo3` on this repository's
build even when upstream publishes a higher version. It does not downgrade:
on a machine that already has a newer upstream build installed, install this
one explicitly with `sudo apt-get install ain-imager-indigo3=3.2-0+skymap1`.
To follow upstream again, delete `/etc/apt/preferences.d/ain-apt.pref`.

## Clean-container install test

```bash
packaging/apt/test_install.sh dist/apt-repo                     # all images, amd64 + arm64
ARCHES=arm64 packaging/apt/test_install.sh dist/apt-repo ubuntu:24.04
```

The test signs a copy of the repository with a throwaway key made inside a
container, using `sign_repo.sh`. It then serves the copy over HTTP on a
private Docker network and, in fresh Debian 12/13 and Ubuntu 24.04/26.04
images, runs the install steps above, pin included. Each binary in the
package must resolve all its libraries, start headless
(`QT_QPA_PLATFORM=offscreen`) and still be running when `timeout` stops it.

The test then adds a stand-in for a newer upstream release
(`ain-imager-indigo3` 99.0-0 from another repository). With the pin, apt
must keep this build. With the pin removed, apt must pick 99.0-0, which
shows that the pin is what holds this build.

The test installs the newest `indigo3` of both repositories. Re-running it
against your published repository directory after an INDIGO update therefore
shows whether the existing build still starts with the new INDIGO.
`INDIGO_APT_SOURCE` points the test at another copy of upstream's repository,
for example a local one when upstream's is slow from inside Docker.

## macOS: Homebrew tap

Build on an Apple Silicon Mac. You need Homebrew `qt@5`, `autoconf`,
`automake` and `libtool`, and INDIGO built in the checkout that `./indigo`
links to.

```bash
packaging/homebrew/build_dmg.sh
```

This writes `dist/macos/AinImager-3.2-0-skymap1-arm64.dmg`, containing
`ain_imager.app`, `ain_viewer.app` and `ain_platesolver.app` with Qt and
`libindigo_client` bundled. It also writes `dist/macos/ain-imager.rb`, the
cask with the dmg's sha256 and minimum macOS version filled in. A `+` in the
version becomes `-` in file and tag names.

Publishing (you run these):

1. Create a release with tag `3.2-0-skymap1` on `rohan5sep/ain-apt` (the
   apt repository, which also hosts the macOS downloads) and attach the
   `.dmg` under exactly that file name. The cask downloads
   `https://github.com/rohan5sep/ain-apt/releases/download/<tag>/<file>`, so
   publish the release; a draft's file cannot be downloaded. Use the GitHub
   web UI, or with the `gh` CLI:

   ```bash
   gh release create 3.2-0-skymap1 dist/macos/AinImager-3.2-0-skymap1-arm64.dmg --repo rohan5sep/ain-apt --title "Ain Imager 3.2-0+skymap1"
   ```

   Release files do not count toward the GitHub Pages size limit.
   `build_dmg.sh -R owner/repo` renders the cask for a different release
   repository.

2. Create a public repository `rohan5sep/homebrew-ain`, add
   `dist/macos/ain-imager.rb` as `Casks/ain-imager.rb`, and push it. For
   later versions, copy the newly rendered cask over it and push again.

Users install with:

```bash
brew trust --cask rohan5sep/ain/ain-imager
```

```bash
brew tap rohan5sep/ain
```

```bash
brew install --cask ain-imager
```

The `brew trust` step is required. Homebrew refuses to load a cask from a
third-party tap until it is trusted ("Refusing to load cask ... from untrusted
tap"). Trusting the one cask, rather than the whole tap with
`brew trust --tap rohan5sep/ain`, keeps anything else later added to the tap
untrusted. To remove it all again:

```bash
brew uninstall --cask ain-imager && brew untrust --cask rohan5sep/ain/ain-imager && brew untap rohan5sep/ain
```

Limits of the macOS build:

- **macOS 27 (Golden Gate) or later, Apple Silicon only.** `macdeployqt`
  bundles Homebrew's own libraries next to Qt (glib, gettext's libintl,
  pcre2, libpng, zstd, xz). Homebrew builds those for the macOS version of
  its bottles, so the minimum follows the newest one bundled: 26 for
  `3.2-0+skymap1`, 27 since gettext 1.0. `build_dmg.sh` reads it from the
  binaries and the cask declares it. Supporting older macOS needs Qt from
  the Qt online installer instead of Homebrew, as upstream's
  `MACDEPLOYQT=~/Qt/6.x/...` default does. Intel Macs need an x86_64 build.
- **Not notarized.** The apps are ad-hoc signed, not signed with an Apple
  Developer ID, so Gatekeeper blocks the first launch from Finder. The cask's
  caveats tell users how to allow it. Signing with a Developer ID and
  notarizing (`xcrun notarytool`) removes that step and requires a paid
  Apple Developer account.
- **INDIGO version.** `libindigo_client.dylib` is taken from the local
  INDIGO build in `./indigo`, not from a released INDIGO.
- **Three apps.** As in upstream's `macos_deploy.sh`, the dmg contains
  `ain_imager`, `ain_viewer` and `ain_platesolver`, but not
  `ain_guidelog_viewer`.
