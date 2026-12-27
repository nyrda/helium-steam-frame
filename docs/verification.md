# What was verified

On the Steam Frame (SteamOS 0.5.11, build 20261201.6121205, kernel 7.2.0,
Adreno 750 with Mesa Turnip), checked through the browser itself: its
DevTools port on loopback, `chrome://gpu` data (`SystemInfo.getInfo`), the
Media domain (what `chrome://media-internals` shows), WebRTC statistics and
what the page read back from its own pictures. Nothing of SteamVR's picture
or of the cameras was captured. The tools are in `tools/`.

## Helium's own arm64 build, as a baseline (2026-12-19)

`helium-0.23.4.1-arm64_linux.tar.xz` from the helium-linux release, signature
good (Helium's key BE67 7C19 89D3 5EAB 2C5F 26C9 3516 01AD 01D6 378E), run
with the launcher's flags from `~/helium-frame-test` and a test profile.

| | Result |
|---|---|
| Starts under gamescope | yes, as a panel |
| Flags reach the browser | all, unchanged (`SystemInfo.getInfo` command line) |
| Graphics | ANGLE on Vulkan 1.4, Turnip Adreno 750, GPU compositing, WebGL, WebGPU |
| Hardware decoders listed | none (Helium's build has VA-API, the Frame has none) |
| H.264 1080p60 | FFmpegVideoDecoder (software), 0 of 362 dropped |
| VP9 1080p60 | VpxVideoDecoder (software), 0 of 367 dropped |
| AV1 1080p60 | Dav1dVideoDecoder (software), 0 of 365 dropped |
| `isSessionSupported("immersive-vr")` | true |
| Name in SteamVR | `system.generated.openxr.helium 159.` |
| WebRTC loopback, 1080p and 720p in turn, 30 a second | H.264, VP9 and AV1, 0 garbled of 8 changes each (software) |
| WebRTC H.264, canvas to screen | p50 64 ms, p95 101 ms |

A WebXR session did not start while nobody wore the headset: SteamVR left
standby for 5 s when the browser connected and went back to it, and
`requestSession` did not resolve.

### Ad blocking

uBlock Origin 1.77.4 is bundled as a component and runs from the first
start. Its default lists (EasyList, EasyPrivacy, the uBlock lists, Peter
Lowe's, URLhaus, Helium's own) were compiled from the copies in the build,
without Helium's services and before the onboarding. From a tab on
example.com, `tools/media/adcheck.js`:

| Request | Result |
|---|---|
| pagead2.googlesyndication.com adsbygoogle.js | neutered (uBlock's stand-in) |
| www.googletagmanager.com gtag.js | neutered |
| www.google-analytics.com analytics.js | neutered |
| securepubads.g.doubleclick.net gpt.js | neutered |
| static.doubleclick.net ad_status.js | neutered |
| connect.facebook.net fbevents.js | blocked |
| example.org | loaded |

From a page on 127.0.0.1 the same requests loaded, so the check needs a real
site. Why uBlock lets them through there was not looked into.

## Our build (2026-12-19)

Built on forge from recipe 911170b (packed with ef7e8b1, which changed only
the packing): Helium 0.23.4.1 with the six patches. Compiling took 3 h 37 min
(95300 steps, niced, 16 threads), no process was killed for memory. The tree
with the build takes 27 GB plus 3.9 GB of download cache, the archive
110 MB. `build/upkeep.sh check` passed all of its checks. The V4L2 strings it
looks for are in our `helium` and not in Helium's own.

Installed with `frame/install.sh` as `0.23.4.1-20261219T0219Z`, then run
with the launcher and a test profile (a copy of the baseline's).

| | Result |
|---|---|
| `helium --version` on the headset | Helium 0.23.4.1 (Chromium 159.0.8154.112), no missing library |
| Graphics | Vulkan on, GPU compositing, video decoding enabled |
| Hardware decoders listed | none: `SystemInfo.getInfo` does not list V4L2's on Linux, what plays is below |
| H.264 1080p60 | V4L2VideoDecoder (platform decoder), 0 of 364 dropped |
| VP9 1080p60 | V4L2VideoDecoder, 1 of 367 dropped |
| AV1 1080p60 | V4L2VideoDecoder, 1 of 368 dropped |
| Decoder device | the GPU process holds `/dev/video22` (the Iris decoder) while a video plays, and none before |
| `isSessionSupported("immersive-vr")` | true |
| WebRTC loopback, 1080p and 720p in turn every 0.8 s, 30 a second, 64 s | H.264, VP9 and AV1: 79 changes each, 0 garbled, 0 bad of 1678, 1728 and 1798 pictures, 0 dropped, `/dev/video22` held |
| WebRTC delay, canvas to screen, 30 a second | H.264 p50 65 ms p95 102 ms, VP9 p50 60 ms, AV1 p50 64 ms (one misread timestamp in the AV1 run, the page now leaves those out) |
| WebRTC delay, 720p, 5 a second | H.264 p50 34 ms p95 47 ms, VP9 p50 32 ms p95 45 ms |
| Ad blocking on example.com | as in the baseline: five scripts neutered, fbevents blocked, example.org loaded |

At 5 pictures a second one frame held in the decoder would add 200 ms. H.264
stays as fast as VP9, so 0006 does what it should.

### A fault of the video firmware

After the runs above, in the same browser, one VP9 run at 720p and 30 a
second showed 1 decoded frame and 586 dropped, the next 0 decoded and 591
dropped, and the one after it was normal again (585 pictures, p50 43 ms).
The kernel logged `qcom-iris aa00000.video-codec: received system error of
type 0x5000003` twice in those runs (03:31:51 and 03:32:11 on the headset)
and powered the video unit up again. A little before, at 03:31:08, the system
Python that read a result crashed with SIGSEGV and the kernel logged `BUG:
Bad rss-counter state ... Comm:bash`. Neither message appears in the 29 hours
of kernel log before these runs. Whether our build causes the firmware fault
or only meets it, and whether the kernel's message belongs to it, is not
known. Chromium's own V4L2 path was not tried for comparison.

### HEVC

The first build (six patches) tells pages that HEVC plays: `canPlayType`
answers "probably" for `hvc1` and `hev1` and Media Source accepts them. It
then fails at once (`PIPELINE_ERROR_DECODE`, 0 frames) because Chromium's
stateful V4L2 decoder refuses every HEVC buffer (`NOTIMPLEMENTED`). 0008
hands HEVC to the driver like VP9 and AV1. A separate test program measured
the chip decoding HEVC through V4L2 outside any browser on 2026-12-17 (2240 x
1260 at 144 a second, 1.5 ms p50 from queue to picture), so the chip and its
driver can do it.

The build with 0008 (`0.23.4.1-20261219T0253Z`) was then run in a window
with the launcher and the test profile:

| | Result |
|---|---|
| HEVC Main 1080p60 (x265, `hvc1` in MP4) | V4L2VideoDecoder (platform decoder), 0 of 366 dropped, no error |
| AV1, H.264, VP9 1080p60 | V4L2VideoDecoder, 1, 1 and 0 of 367 dropped |
| Decoder device during HEVC | the GPU process holds `/dev/video22` (`/dev/video-dec0`), none before |
| Pictures, frame at 2.5 s against H.264's | HEVC differs by 0.59 of 255 on average (26 of 20736 pixels by more than 40), AV1 by 0.83, VP9 by 0.87 |
| `RTCRtpReceiver.getCapabilities("video")` | H265 `profile-id=1` (Main) and `profile-id=2` (Main 10), `level-id=180`, besides VP9, H264 and AV1 |
| `RTCRtpSender.getCapabilities("video")` | VP8, H264, AV1, VP9: no H265 |
| Kernel log during all of it | empty |

Tried headless first, because the headset was thought to be in use: there
HEVC, AV1 and H.264 all stopped after a few frames with
`PIPELINE_ERROR_DISCONNECTED` and a crash each time, and the gamescope
Vulkan layer logged "Gamescope WSI Layer Error" 89 times. Headless is no
test of decoding on the Frame.

Helium has started this build since 2026-12-19 04:20. The first one is
`previous`.

### Repeated WebRTC runs

With the 0008 build, in one page, kernel log checked after every run:

- 6 rounds of AV1 then H.264, 30 s each, 1080p and 720p in turn every
  0.8 s, at 30 and 60 a second in turn: 12 runs, 444 changes, 0 garbled,
  0 bad pictures, 0 dropped, 1200 to 1800 decoder interrupts a run, delay
  p50 60 to 71 ms.
- 720p only, 20 s at 5 then 20 s at 30 a second, twice each for AV1 and
  H.264: 8 runs, 0 bad pictures, 0 dropped.
- The same for VP9: the run at 30 a second right after the one at 5 got
  no picture, twice (0 and 2 frames decoded of about 588). VP9 at 30 a
  second after an H.264 run was normal (596 pictures), the next VP9 run
  failed again.

So a VP9 WebRTC stream that follows another VP9 stream in the same page
gets no pictures. AV1 and H.264 never did. VP9 file playback is not
affected. This time the kernel logged nothing: the firmware fault seen in
the first runs is not needed for the stall. Not looked into further, VP9 is
second to AV1, HEVC and H.264 here.

WebRTC: Chromium offers H.265 for receiving when the GPU process reports an
HEVC decoder (`WebRtcAllowH265Receive` is on by default, `rtc_use_h265`
follows the HEVC build flag). It has no H.265 encoder on Linux, so a
loopback test in one page cannot send H.265. Receiving needs a sender from
outside the browser.

### WebXR with somebody wearing the headset

With the 0008 build (`0.23.4.1-20261219T0253Z`), launcher and test profile,
`tools/media/xr.html`, 2026-12-19 about 05:45, while the user's own Helium
ran beside it with its own profile:

| | Result |
|---|---|
| `isSessionSupported("immersive-vr")` | true |
| First session, dark grey, 20 s | started after about 6 s, 1442 frames, 72 a second (median 13.9 ms, p95 14.0 ms), 2 views, framebuffer 3456 x 1728 (1728 x 1728 an eye), opaque, ended cleanly |
| Seen by the wearer | "nothing": the dark grey cannot be told from no picture |
| Second session in the same browser, after a reload of the page | started, 0 frames, ended by itself. The browser's XRDeviceService process crashed at the request (crashpad wrote no dump) and a new one started |
| After a restart of the browser, 4 colours over the whole view, 5 s each | 1441 frames, all with a pose, 72 a second, no crash |
| Seen by the wearer | "the rotating colors" |

So entering VR works, and the picture reaches the headset. A second
session in the same browser did not: see below.

### The controllers' buttons (0009)

`tools/media/buttons.html`, 2026-12-22 at 03:41, with a build of the series
up to 0009 in an install folder and a profile of its own. The wearer pressed
every button on a checklist shown in VR.

| Check | Result |
|---|---|
| SteamVR's log | default binding for `frame_controller` created and loaded for Helium, no remapping from `oculus_touch` |
| `inputSource.profiles`, both hands | `valve-steam-frame`, `generic-trigger-squeeze-thumbstick` |
| Gamepad, both hands | `xr-standard`, 10 buttons, 4 axes, tracked pointer |
| Buttons | 18 of 18 seen with no other index on that hand |
| Order of the presses | A, B, X, Y as 4, 5, 6, 7 and D-pad down, right, left, up as 4, 5, 6, 7 |
| Menu and view | arrive at index 9, the session goes on |
| Trigger and grip | `select` and `squeeze` events on both hands |

Once the right grip (1) came with the stick click (3) for 0.1 s. The stick
click had already been seen alone, so this was most likely the hand closing
on the grip. The page knows only the index. The wearer confirmed that every
button they pressed lit the row with its name.

The page did not record the values of the sticks or where the hands point.
SteamVR's binding has both sticks, the grip poses and the aim poses in it.
Chromium's OpenXR code has no haptics, so there was nothing to check.

### The click of the grips (0010)

2026-12-27, with the build 0.23.4.1-20261227T0000Z (the series up to 0010)
installed on the headset.

| Check | Result |
|---|---|
| Paths SteamVR accepts for `frame_controller_valve` | `squeeze/click` and `squeeze/touch`. It refuses `squeeze/force` and a made-up path |
| The click in a WebXR page, index 10 | left and right both arrive and act, confirmed by the wearer |
| Strength without a click | index 1 reached 1.00 in two squeezes that did not click, so it cannot stand for the click |

0010 does not bind `squeeze/touch`. `tools/media/buttons.html` has a row for
the click since then, but was not pressed through again, so the record of
every button above is the one of 0009.

### Not verified yet

- All 20 buttons in one run of `tools/media/buttons.html` with 0010.

- The values of the sticks and the pointing with 0009 and 0010, in a page.
- A WebRTC stream in H.265: Chromium on Linux cannot send one, so it needs
  a sender from outside.
- A second WebXR session in the same browser. Once it failed with a crash
  of the XRDeviceService process. Whether that happens every time, or only
  after a reload of the page, was not tried yet.
- A change of the refresh rate during a session (0007): it changes a setting
  of the headset and was not done without asking.

## Desktop installer (2026-12-20)

`Install-Helium-Frame.desktop` from the release, downloaded on the Frame in
Desktop Mode and opened from the Downloads folder by its owner. Plasma asked
before it ran the file and marked it executable. With 0.23.4.1-20261219T0253Z
installed, the installer offered Reinstall and ran `frame/install.sh` on the
downloaded release:

| Check | Result |
|---|---|
| Install log | "0.23.4.1-20261219T0253Z is installed already", Steam entry "Helium" ready |
| Versions | current and previous unchanged |
| `update.conf` | address set to the GitHub releases, the earlier "no" to automatic updates kept |
| zenity | present at `/usr/bin/zenity` |
| Temporary files | none left in `/tmp` |

A first install on a Frame without Helium has not been tried. On forge, with
a stand-in for zenity, the same file downloaded and checked the release, and
a copy with another key refused it before the download.
