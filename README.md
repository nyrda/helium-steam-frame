# Helium for the Steam Frame

An unofficial build of the [Helium](https://helium.computer) browser (by imput, based on ungoogled-chromium) for Valve's Steam Frame VR headset, with hardware video decoding. AV1, HEVC (H.265), and H.264 play on the headset's video decoder instead of the CPU (VP9 too), and pages can enter VR through SteamVR. This project is not affiliated with imput, Google, or Valve.

Helium's own arm64 Linux build is built for VA-API and decodes video in software on the Frame, whose Qualcomm chip (Iris video decoder driver and Adreno 750 GPU) uses V4L2. This build decodes on the chip, fixes what goes wrong there, and comes with a launcher that turns on Chromium's OpenXR support. This repository holds the Chromium patches, the reproducible build recipe, the headset installer, and the test records.

## Install

On the Steam Frame, open a terminal (Konsole in Desktop Mode, or over SSH) and run:

```sh
curl -LO https://github.com/nyrda/helium-steam-frame/releases/latest/download/helium-frame-arm64.tar.xz
curl -LO https://github.com/nyrda/helium-steam-frame/releases/latest/download/helium-frame-installer.tar.gz
tar -xzf helium-frame-installer.tar.gz
frame/install.sh helium-frame-arm64.tar.xz
```

No root or `sudo` is needed. Everything goes below the home directory: each build in `~/helium-frame/versions/ID`, symlinks `~/helium-frame/current` and `~/helium-frame/previous`, the launcher at `~/.local/bin/helium-frame`, and Helium's own profile in `~/.config/helium-frame`. The installer adds an entry named "Helium" to the Steam library and the desktop menu. Helium does not become the default browser and sits beside any other browser. Steam does not need a restart. If the Steam entry does not appear, add `~/.local/bin/helium-frame` in Desktop Mode with Games > Add a Non-Steam Game.

The installer asks once whether to look for new versions daily. Answering yes installs a systemd user timer that downloads new releases, checks their signature (ed25519, with the public key shipped as [frame/release-key.pub](frame/release-key.pub)) and their SHA-256, and never downgrades. While Helium is open it waits and switches at Helium's next start. Pass `--auto-update` or `--no-auto-update` to answer the question beforehand or change it later. Each release also carries `helium-frame.release` and `helium-frame.release.sig` for the updater. A manual install does not need them.

To roll back to the previous build or remove the installation:

```sh
~/.local/share/helium-frame/switch.sh --back
~/.local/share/helium-frame/uninstall.sh
```

See [docs/headset.md](docs/headset.md) for launcher flags, update details, and how Helium behaves on the Frame.

## What works

Checked on a Steam Frame with Helium 0.23.4.1 (Chromium 159) in December 2026. Some of the earlier checks ran before `0008` was added, which changes only HEVC. Full measurements and test details are in [docs/verification.md](docs/verification.md).

- **Hardware video decoding on Iris:** AV1, HEVC (requires `0008`), H.264, and VP9 at 1080p60 play on `V4L2VideoDecoder` with 0 or 1 dropped frames out of about 367 in 6 seconds, and decoded pictures match H.264 when compared.
- **WebRTC resolution changes:** AV1 and H.264 went through 444 resolution changes across 12 runs at 30 and 60 fps with 0 garbled pictures. Earlier runs passed 79 changes each for AV1, H.264, and VP9 with 0 garbled pictures.
- **Low-delay WebRTC H.264:** at 5 fps, median delay is 34 ms, matching VP9 (32 ms). A held-back frame would add 200 ms.
- **WebXR:** "Enter VR" opens an `immersive-vr` session at 72 frames per second and 1728 x 1728 per eye, with the page's picture visible in the headset.
- **Ad blocking:** uBlock Origin (bundled with Helium) blocks ads from the first start.
- **WebRTC H.265 receive:** WebRTC advertises H.265 (Main and Main 10) for receiving. Receiving a live stream has not been tested because Chromium on Linux cannot send H.265, so it requires an external sender.

## Known issues

- A second WebXR session in the same browser failed once: the browser's VR process (`XRDeviceService`) crashed and the session showed nothing until Helium was restarted. It is not yet known whether this happens every time.
- A VP9 WebRTC stream that follows another VP9 stream in the same page gets no pictures. AV1, H.264, and VP9 video files are not affected.
- Patch `0007` (refresh rate changes) has not been re-tested on this build.

## Patches

The series below is maintained on top of Helium's own patches and is not part of Chromium or Helium. Each patch lives in its own file in [patches/](patches/) with a description at the top and is listed in [patches/series](patches/series). During a build, each patch is checked and applied with `git apply` so it goes in whole or not at all and never with fuzz. Running `build/check-patches.py` reports in seconds whether the series still applies to a new Helium release.

Patches `0002`, `0003`, and `0004` are by mmis1000 from [chromium-webxr-steam-frame](https://github.com/mmis1000/chromium-webxr-steam-frame) (commit `2d3616973df2`). Patches `0005` through `0008` were written for this repository.

| # | Patch | What it fixes on the Frame | Author |
|---|---|---|---|
| [0002](patches/0002-v4l2-stateful-set-coded-size.patch) | Pass coded size to the V4L2 input queue | Lets the Iris driver allocate input buffers instead of rejecting 0 x 0 sessions | mmis1000 |
| [0003](patches/0003-v4l2-stateful-av1-build.patch) | Build stateful AV1 without the stateless request API | Compiles stateful AV1 (`AV01`) for Iris against Linux sysroots lacking stateless AV1 headers | mmis1000 |
| [0004](patches/0004-v4l2-stateful-skip-empty-capture.patch) | Skip empty `CAPTURE` buffers | Stops AV1 video blinking and inflated frame counts from Iris's empty buffers | mmis1000 |
| [0005](patches/0005-v4l2-stateful-resolution-change.patch) | Keep stateful decoder stopped across resolution changes | Stops garbled frames, stalls, and blocked writes on size changes, and fixes GPU memory growth | This repository |
| [0006](patches/0006-v4l2-stateful-h264-low-delay.patch) | Decode low-delay H.264 without waiting for the next frame | Removes the one-frame delay on WebRTC H.264 streams | This repository |
| [0007](patches/0007-vulkan-recreate-out-of-date-swapchain.patch) | Recreate out-of-date Vulkan swapchains | Prevents GPU process crashes and lost WebGL when refresh rate changes shrink the window | This repository |
| [0008](patches/0008-v4l2-stateful-hevc.patch) | Decode HEVC in the stateful V4L2 decoder | Enables hardware HEVC playback instead of rejecting every buffer | This repository |

**0002 — Pass coded size to the V4L2 input queue.** Chromium configured the stateful decoder's compressed input queue (`OUTPUT` in V4L2 terms) with a 0 x 0 size. The Steam Frame's Iris driver checks the session size before allocating input buffers and refused them. This patch passes the stream's coded size instead.

**0003 — Build stateful AV1 without the stateless request API.** Turning on V4L2 hardware AV1 in Chromium pulls in the stateless AV1 delegate, its request controls, and the stateless AV1 format, whose kernel definitions the Linux sysroot does not have. This patch adds the `use_v4l2_stateless_av1_decoder` build argument (defaulting to Chromium's prior behavior) so setting it to `false` omits the stateless path while keeping the stateful `AV01` path that Iris uses, and supplies the AV1 profile constants missing from older sysroot headers. It is paired with `use_v4l2_codec = true`, `use_av1_hw_decoder = true`, and `use_v4l2_stateless_av1_decoder = false` in [build/flags.frame.gn](build/flags.frame.gn).

**0004 — Skip empty `CAPTURE` buffers.** Iris returns empty `CAPTURE` buffers between the pictures of an AV1 stream. Chromium showed them with whatever pixels the buffer held before, making the video blink and pushing decoded and dropped frame counts too high. This patch recycles empty `CAPTURE` buffers without displaying them, while `LAST` buffer handling still runs first.

**0005 — Keep the stateful decoder stopped across resolution changes.** Outside a flush, a `CAPTURE` buffer flagged `LAST` marks the end of the old size, but Chromium took it for the end of a flush and answered with `V4L2_DEC_CMD_START`. Iris then kept decoding into the old-size `CAPTURE` buffers until Chromium allocated the new ones, producing garbled pictures, no pictures at all, or memory writes that the kernel had to block. This patch marks the resolution change as soon as its event arrives, hands out the remaining frames of the old size, starts the `CAPTURE` queue anew with the new format, and sends `START` only at the end of a flush. It also keeps a single event wait active at a time instead of queuing a new wait (about 1 KB each) on every `Decode()`, which grew the GPU process by 7.9 MB per minute at 120 frames per second.

**0006 — Decode low-delay H.264 without waiting for the next frame.** The stateful decoder finds the end of an H.264 frame from the start of the next one. For WebRTC that delays every picture by one frame, and the last picture of a still scene is never shown. This patch passes the pipeline's `low_delay` hint through `VideoDecoderPipeline` to the decoder and, when set, treats each H.264 buffer as a complete frame.

**0007 — Recreate out-of-date Vulkan swapchains.** On the Steam Frame, every change of the headset's refresh rate causes gamescope to reset a larger X screen to its own output size, shrinking the window. The GPU process presents to a child window that it resizes only in `VulkanSurfaceX11::Reshape()`, so a frame presented in between receives `VK_ERROR_OUT_OF_DATE_KHR` from gamescope's Vulkan layer. Chromium reported every present error as `SWAP_FAILED`, marking the context lost and ending the GPU process, which left pages without WebGL until the browser was restarted. This patch reports an out-of-date swapchain as `SWAP_NAK_RECREATE_BUFFERS` so the frame is redrawn in full, recreates the swapchain in `SkiaOutputDeviceVulkan::BeginPaint()`, and finishes cleanup before trying once more if the old swapchain still owns the window's surface (`VK_ERROR_NATIVE_WINDOW_IN_USE_KHR`).

**0008 — Decode HEVC in the stateful V4L2 decoder.** The stateful decoder listed HEVC among its supported configurations, so pages were told HEVC plays and the platform decoder was selected, but the decoder then refused every HEVC buffer as an unsupported codec before any frame reached the driver. This patch hands HEVC buffers to the driver the same way VP9 and AV1 are handled. Both `FFmpegDemuxer` and the Media Source MP4 parser supply one whole frame per buffer in Annex B with parameter sets before every key frame, which matches what the Iris driver takes, and input buffer sizing, resolution changes, and output formats need no HEVC-specific handling.

## Building

Building requires an x86-64 Linux machine with `git`, rootless `podman`, and about 80 GB of free disk space. The recipe follows Helium's own build flow and container image to cross-compile arm64 as an official build with ThinLTO and Helium's PGO profile.

The first build took 3 h 37 min on 16 threads. Updating to a later Helium release on the same Chromium version compiles only what changed (a test run took about 5 minutes), while a new Chromium version requires a full build again.

Run from the repository root:

```sh
mkdir -p ~/helium-frame
systemd-run --user --unit=helium-frame -p Nice=15 \
  bash -c 'build/container/run.sh >> ~/helium-frame/build.log 2>&1'
```

Once the build finishes, check and keep the archive:

```sh
build/upkeep.sh keep ~/helium-frame/helium-frame-arm64.tar.xz
```

Releases are made with [build/release.sh](build/release.sh), which signs and prepares the release assets locally and does not upload them. See [docs/building.md](docs/building.md) for the build steps, manual Helium upgrades, and signed release creation.

### Installing your own build

Copy the archive and `frame/` to the Steam Frame and run [frame/install.sh](frame/install.sh) as the normal user:

```sh
scp ~/helium-frame/builds/ID/helium-frame-arm64.tar.xz steamos@FRAME:
scp -r frame steamos@FRAME:helium-frame-installer
ssh steamos@FRAME helium-frame-installer/install.sh helium-frame-arm64.tar.xz
```

## Keeping up with Helium

[build/upkeep.sh](build/upkeep.sh) tracks Helium's stable releases, checks that the patch series applies, builds new releases, validates the resulting archive, and keeps the two newest builds. See [docs/upkeep.md](docs/upkeep.md) for details.

## What is where

| Path | Contents |
|---|---|
| `patches/` | `series` and the seven Chromium patches (`0002` to `0008`), each with its description |
| `helium-linux.version` | Pinned Helium release built by the recipe |
| `build/` | Build script (`build.sh`), container runner (`container/run.sh`), GN flags (`flags.frame.gn`), Helium fetcher (`fetch-helium.sh`), patch checker (`check-patches.py`), upkeep automation (`upkeep.sh`), and signed release packager (`release.sh`) |
| `frame/` | Headset installer (`install.sh`), launcher (`helium-frame`), Steam shortcut helper (`steam-shortcut.py`), version switcher (`switch.sh`), updater (`update.sh`), uninstaller (`uninstall.sh`), shared helpers (`common.sh`), `release-key.pub`, and `LICENSE` |
| `tools/` | DevTools test harness (`cdp.py`) and media/WebXR test pages (`media/`) |
| [docs/building.md](docs/building.md) | Build environment, patch application, manual release updates, and signed releases |
| [docs/headset.md](docs/headset.md) | Headset install layout, automatic updates, version switching, launcher flags, and Helium behavior on the Frame |
| [docs/upkeep.md](docs/upkeep.md) | Automated upkeep workflow and offline build checks |
| [docs/verification.md](docs/verification.md) | Measurements and test records from the Steam Frame |

## License

This repository's own files (build scripts, tools, and documentation) are under the 0BSD license, see [LICENSE](LICENSE). The scripts in `frame/` adapted from [chromium-webxr-steam-frame](https://github.com/mmis1000/chromium-webxr-steam-frame) stay under its BSD 3-Clause license ([frame/LICENSE](frame/LICENSE)). The patches modify Chromium and are under [Chromium's license](https://chromium.googlesource.com/chromium/src/+/main/LICENSE). Helium is by imput under its own licenses (GPL-3.0 for Helium's own parts). The binaries are a build of Helium and Chromium and carry their licenses.
