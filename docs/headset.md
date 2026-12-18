# On the headset

## Installing

Copy the archive and `frame/` to the Frame and run the installer there, as
the normal user, without sudo:

```sh
scp ~/helium-frame/builds/ID/helium-frame-arm64.tar.xz steamos@FRAME:
scp -r frame steamos@FRAME:helium-frame-installer
ssh steamos@FRAME helium-frame-installer/install.sh helium-frame-arm64.tar.xz
```

The installer puts everything below the home directory:

| Where | What |
|---|---|
| `~/helium-frame/versions/ID` | one unpacked build each, ID is the Helium release and the time of the build, for example `0.23.4.1-20261219T0130Z` |
| `~/helium-frame/current` | link to the version the launcher starts |
| `~/helium-frame/previous` | link to the version before |
| `~/.config/helium-frame` | the profile, shared by all versions |
| `~/.local/bin/helium-frame` | the launcher |
| `~/.local/share/helium-frame` | `switch.sh`, `uninstall.sh` and what they need |
| `~/.local/share/applications/helium-frame.desktop` | the entry in the desktop menu, "Helium" |
| Steam library | "Helium", a non-Steam shortcut to the launcher |

It runs `helium --version` of a new build before it counts as installed,
switches the launcher to it unless Helium runs (or `--no-switch` is given),
and keeps the current and the previous version, removing older ones. It does
not register Helium for web links and does not make it the default browser.
The user's Flatpak Chromium and the Chromium fork stay as they are.

The Steam library entry is added through the Steam client's local DevTools
port (127.0.0.1:8080), as the Chromium fork's installer does, so Steam does
not need a restart. If that fails, add the launcher by hand in Desktop Mode
with Games > Add a Non-Steam Game.

## Switching between versions

```sh
~/.local/share/helium-frame/switch.sh            # lists them, * is current
~/.local/share/helium-frame/switch.sh --back     # the version before
~/.local/share/helium-frame/switch.sh ID         # a given version
```

A switch is refused while Helium runs. All versions share the profile.
Going back from a newer Chromium to an older one with the same profile can
warn or lose settings that are new, so going back is meant for the version
just before.

## Removing

```sh
~/.local/share/helium-frame/uninstall.sh                   # keeps the profile
~/.local/share/helium-frame/uninstall.sh --remove-profile
```

## The launcher

`~/.local/bin/helium-frame` starts `~/helium-frame/current/helium` with:

| Flag | Why |
|---|---|
| `--user-data-dir=~/.config/helium-frame` | a profile of its own |
| `--enable-features=OpenXR,AcceleratedVideoDecoder,Vulkan,AudioVideoTracks` | WebXR through SteamVR, the V4L2 decoder, decoded pictures kept on the GPU, the sound of a video a VR viewer hides |
| `--disable-features=VulkanFromANGLE,DefaultANGLEVulkan` | separate Vulkan devices for Skia and ANGLE, WebGL could not import the decoder's pictures otherwise |
| `--use-gl=angle --use-angle=vulkan` | ANGLE on Vulkan (Turnip on the Adreno 750) |
| `--ozone-platform=x11` | gamescope's X display, where each window is a panel |
| `--no-default-browser-check` | no question about the default browser |
| `--password-store=basic` | no keyring prompt that cannot be seen in the headset |

The browser takes only the last `--enable-features` and `--disable-features`
it is given, so the launcher adds the features of its own arguments to these
instead of passing them on. It drops Steam's `gameoverlayrenderer.so` from
`LD_PRELOAD`, which crashes the zygote. `HELIUM_FRAME_HOME` and
`HELIUM_FRAME_PROFILE` move the versions and the profile, for tests.

The launcher, the installer and `steam-shortcut.py` are adapted from
`frame/` of chromium-webxr-steam-frame by saphid, under the BSD 3-Clause
license in `frame/LICENSE`.

## What Helium does differently on the Frame

- **The first start opens Helium's onboarding** ("Meet Helium") as a tab.
  The launcher does not pass `--no-first-run`, which would skip it. There the
  user chooses between "Use defaults", which turns Helium's services on, and
  "Configure". The services fetch updates of uBlock's filter lists, extension
  downloads, the spelling dictionaries and Helium's update notice through
  Helium's servers. Without them the ad blocking still works with the filter
  lists bundled in the build (see `docs/verification.md`).
- **WebRTC uses the default interface only.** Helium sets the IP handling
  policy `default_public_interface_only`. Normal calls through a server are
  not affected. A connection between two parts of the same machine without a
  STUN server gets no candidates, which is why the test profile for the
  decoder checks sets `webrtc.ip_handling_policy` to `default`.
- **SteamVR knows Helium by its own name**, `system.generated.openxr.helium 159.`
  (the Chromium fork is `chromium 159.`). The two do not take each other's
  VR room. The name has the major version in it, so SteamVR's per-app
  settings for Helium start afresh with every major Chromium version, as
  they do for Chromium.
- **The user agent says `X11; Linux x86_64`** like Helium on every Linux
  machine. Sites see a desktop Linux browser.
- **Saved passwords**: Helium has no password manager. `--password-store=basic`
  only means that cookies are encrypted with a fixed key, not one from a
  keyring.
- **No updates of its own.** Helium on Linux shows a notice of a new release
  at most. New builds come from the nightly upkeep on forge
  (`docs/upkeep.md`).
