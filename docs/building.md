# Building

The build is Helium's own build flow for linux arm64, from
[imputnet/helium-linux](https://github.com/imputnet/helium-linux) at the
release in `helium-linux.version`, with `patches/series` applied on top and
the arguments of `build/flags.frame.gn` added to Helium's. Helium's flow
cross-compiles on x86-64 as an official build with ThinLTO and the PGO
profile Helium's own arm64 releases are optimised with. Nothing of that is
changed here.

## Requirements

An x86-64 Linux machine with git and rootless podman, about 80 GB of free
disk and a few hours. 16 threads and 31 GB of memory were enough on forge.
`build/container/run.sh` builds an image from Helium's own
`docker/build.Dockerfile` (Debian trixie) of the pinned release and runs
`build/build.sh` in it. The host needs nothing else, which is how it runs on
NixOS.

## Running it

```sh
mkdir -p ~/helium-frame
systemd-run --user --unit=helium-frame -p Nice=15 \
  bash -c 'build/container/run.sh >> ~/helium-frame/build.log 2>&1'
```

Run it from the repository. The niced unit keeps the machine usable for
other work. Milestones go to `~/helium-frame/stage`, everything to the log.
Running it again goes on where it stopped.

`build/build.sh` runs three steps, `prepare build package`
(`HELIUM_FRAME_STEPS` picks some of them):

- **prepare** fetches helium-linux and its helium-chromium submodule
  (`build/fetch-helium.sh`), downloads and unpacks the Chromium tarball,
  applies Helium's patches, its domain and name substitution, then our
  series, fetches Helium's PGO profile and runs `gn gen`. It logs what gn
  made of the five arguments that matter for the Frame (`enable_openxr`,
  `use_v4l2_codec`, `use_vaapi`, `use_av1_hw_decoder`,
  `use_v4l2_stateless_av1_decoder`).
- **build** compiles the `chrome` target with Helium's siso and stops when
  less than 12 GB of disk are left.
- **package** puts the files of Helium's own archive (without chromedriver)
  into `~/helium-frame/helium-frame-arm64.tar.xz`, strips them and adds
  `FRAME-BUILD`: the releases, the commit of this recipe, the time of the
  build, the hashes of the patches and the whole `args.gn`.

After a build, check that the archive is new before using it. A link killed
for lack of memory leaves the old binary in place.
`build/upkeep.sh keep ~/helium-frame/helium-frame-arm64.tar.xz` does that
check among others and keeps the archive in `~/helium-frame/builds`.

## The series

`patches/series` lists our patches in order. Each one is a single file with
a description at the top. The first three are by mmis1000, from
[chromium-webxr-steam-frame](https://github.com/mmis1000/chromium-webxr-steam-frame),
and name the commit they come from.

`build/build.sh` applies them with `git apply`, each one checked first, so
that a patch goes in whole or not at all and never with fuzz. It keeps a
copy of every applied patch beside the tree. When the series changes it takes
the old copies out again in reverse order and applies the new series, so a
change of a patch needs no new tree and only a short rebuild.

`build/check-patches.py [RELEASE]` checks in seconds, without a tree, that
the series applies to a Helium release: it downloads the files the series
changes at that release's Chromium tag, applies Helium's own patches and
domain substitution to them and then our series. It names the patches of
Helium that touch the same files. For 0.23.4.1 there are none, and two of
the files are in Helium's domain substitution (no line of ours is affected).

## Moving to a new Helium release by hand

The nightly upkeep does this by itself (see `docs/upkeep.md`). By hand:

1. `build/check-patches.py NEW_RELEASE`. If a patch fails, port it first: the
   description says what it does, `git apply --reject` in a scratch tree from
   the check shows where.
2. Write the release to `helium-linux.version` and commit.
3. Build as below. The built tree stays: `build/build.sh` sees from
   `build/src/.frame-source` that it is of another release, moves it to
   `build/src.kept`, prepares the new release in a fresh tree, copies the
   files whose content differs into the kept tree (rsync by checksum,
   without times) and builds there. Unchanged files keep their times, so
   only what changed is compiled, and the ThinLTO cache stays. It needs
   25 GB free for the fresh tree. An interrupted run starts the fresh tree
   again and keeps `src.kept`. Measured with the 0.23.4.1 tree marked as
   another source: fresh tree 3 min, copy 2 min (35 files and folders
   differed), build 1 step in 6.5 s, the same `helium` binary to the byte.
   The old download can go:

   ```sh
   rm -rf ~/helium-frame/helium-linux/build/download_cache
   ```
4. Build as above, then keep it and install it on the headset.

## Releases for the updater

`build/release.sh` turns a kept build into a release that `frame/update.sh`
on a headset can install. It prepares and signs, it never uploads.

```sh
build/release.sh keygen                    # once: the signing key
build/release.sh ID --url URL              # ~/helium-frame/release/ID
```

The key is an ed25519 ssh key in `~/.config/helium-frame-release`, outside
the repository. Its public half is `frame/release-key.pub`, and installers
carry it. Whoever has the private key can make builds that headsets
install, so it stays on forge.

A release folder holds the build, the installer (`frame/` of the committed
recipe, with `update.conf` naming URL), `helium-frame.release` (the version
id and the SHA-256 of both) and its signature. With an address it also holds
`Install-Helium-Frame.desktop`, a desktop entry of 13 KB made from
`build/desktop-installer.py` with the address and the public key. Opened on
the Frame, it fetches the newest release the way the updater does and runs
its installer, with zenity dialogs instead of a terminal. Published as the files of a
GitHub release, URL is
`https://github.com/nyrda/helium-steam-frame/releases/latest/download`.
Publishing is a person's step:

```sh
build/release.sh ID --url https://github.com/nyrda/helium-steam-frame/releases/latest/download
gh release create ID ~/helium-frame/release/ID/* --title "Helium ID for the Steam Frame"
```


## Disk

The first build of 0.23.4.1 used these on forge. Compiling took 3 h 37 min
with 16 threads at nice 15:

| | Size |
|---|---|
| Chromium tarball in `download_cache` | 3.9 GB |
| Unpacked and patched tree | 16 GB |
| Tree with the finished build | 27 GB, of which `out/Default` 15 GB |
| Build image | about 2 GB |
| Archive | 110 MB |
