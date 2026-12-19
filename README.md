# Helium for the Steam Frame

A build of the [Helium](https://helium.computer) browser for Valve's Steam
Frame headset (SteamOS, arm64), with the patches its video chip and SteamVR
need:

- video decoding on the Frame's chip (V4L2, the Iris driver), for AV1, HEVC,
  H.264 and VP9
- a change of the video's size without a garbled picture or a chip fault
- WebRTC's H.264 without a frame of delay
- a graphics process that survives SteamVR changing the screen's refresh rate
- WebXR through SteamVR ("Enter VR" on a page)

Helium itself brings uBlock Origin and ungoogled-chromium's privacy
defaults. This repository holds the patches as a series on top of Helium's
own, the build recipe, the installer for the headset and the nightly upkeep
that keeps the build current. Nothing of it is published.

## Status

Helium 0.23.4.1 with the seven patches, built on forge and installed on the
Frame (2026-12-19). Checked there: AV1, HEVC, H.264 and VP9 play on the
Iris decoder with the right picture, WebRTC with AV1 and H.264 went through
hundreds of size changes without a garbled picture, H.264 has no frame of
delay, WebRTC offers H.265 for receiving, uBlock blocks ads from the first
start, and "Enter VR" shows the page's picture in the headset at 72
frames a second. Known faults: a second VR session in the same browser
failed once (its VR process crashed), and a VP9 WebRTC stream right after
another one in the same page gets no pictures. Not checked yet: a change of
refresh rate, and receiving an H.265 WebRTC stream. The numbers are in `docs/verification.md`.

## What is where

| | |
|---|---|
| `patches/` | our series, each patch with a description. 0002 to 0004 are by mmis1000 from [chromium-webxr-steam-frame](https://github.com/mmis1000/chromium-webxr-steam-frame), 0005 to 0007 were written for this repository, 0008 (HEVC) was written here |
| `helium-linux.version` | the Helium release the recipe builds |
| `build/` | the build (`container/run.sh`, `build.sh`, `flags.frame.gn`), the patch check (`check-patches.py`), the upkeep (`upkeep.sh`) and the signed releases for the updater (`release.sh`) |
| `frame/` | the installer, launcher, version switch, updater and uninstaller for the headset |
| `tools/` | what the checks on the headset use: `cdp.py` and the test pages |
| `docs/building.md` | how to build, and how to move to a new Helium release by hand |
| `docs/headset.md` | how it is installed on the Frame, the launcher's flags, what Helium does differently there |
| `docs/upkeep.md` | the nightly task: what it does and what it leaves for a person |
| `docs/verification.md` | what was checked on the headset, with the numbers |

## In short

Build on an x86-64 Linux machine with podman (several hours the first time):

```sh
systemd-run --user --unit=helium-frame -p Nice=15 \
  bash -c 'build/container/run.sh >> ~/helium-frame/build.log 2>&1'
build/upkeep.sh keep ~/helium-frame/helium-frame-arm64.tar.xz
```

Install on the Frame, beside whatever browser is there:

```sh
scp ~/helium-frame/builds/ID/helium-frame-arm64.tar.xz steamos@FRAME:
scp -r frame steamos@FRAME:helium-frame-installer
ssh steamos@FRAME helium-frame-installer/install.sh helium-frame-arm64.tar.xz
```

It appears as "Helium" in the Steam library and the desktop menu, with its
own profile in `~/.config/helium-frame`. `~/.local/share/helium-frame/switch.sh --back`
returns to the version before. Asked in a terminal, the installer offers a
daily timer that installs new signed releases by itself
(`docs/headset.md`, Updates).

A new Helium release is built and put on the headset by the nightly upkeep
on forge (`docs/upkeep.md`). By hand, `build/check-patches.py RELEASE` says
in seconds whether the series still applies.

## License

The scripts in `frame/` are adapted from chromium-webxr-steam-frame by
saphid and stay under its BSD 3-Clause license (`frame/LICENSE`). The patches
change Chromium and are under
[Chromium's license](https://chromium.googlesource.com/chromium/src/+/main/LICENSE).
Helium is by imput, under its own licenses. This project is not affiliated
with imput, Google or Valve.
