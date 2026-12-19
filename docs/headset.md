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
| `~/.local/share/helium-frame` | `switch.sh`, `update.sh`, `uninstall.sh` and what they need, `update.conf`, the release key, `pending` |
| `~/.config/systemd/user/helium-frame-update.*` | the daily update timer and its service, only with automatic updates |
| `~/.local/share/applications/helium-frame.desktop` | the entry in the desktop menu, "Helium" |
| Steam library | "Helium", a non-Steam shortcut to the launcher |

It runs `helium --version` of a new build before it counts as installed,
switches the launcher to it (not with `--no-switch`), and keeps the current
and the previous version, removing older ones. While Helium runs it does not
switch: it writes the version to `pending`, and the launcher switches to it
at Helium's next start. It does
not register Helium for web links and does not make it the default browser.
The user's Flatpak Chromium and the Chromium fork stay as they are.

The Steam library entry is added through the Steam client's local DevTools
port (127.0.0.1:8080), as the Chromium fork's installer does, so Steam does
not need a restart. If that fails, add the launcher by hand in Desktop Mode
with Games > Add a Non-Steam Game.

## Updates

Run in a terminal for the first time, the installer asks whether to look
for new versions once a day and install them. The answer is kept.
`--auto-update` and `--no-auto-update` give it beforehand or change it
later, `--update-url URL` sets where to look (otherwise the address the
installer came with).

With automatic updates a systemd user timer, `helium-frame-update.timer`,
runs `~/.local/share/helium-frame/update.sh` once a day, at a random time in
the first hour after midnight, or after the next start when the headset was
off. It needs no root. By hand:

```sh
~/.local/share/helium-frame/update.sh          # look and install now
cat ~/.local/share/helium-frame/update-last.txt
systemctl --user list-timers helium-frame-update.timer
```

What a run does:

1. Fetches `helium-frame.release` and its signature from the update address
   and checks the signature against `release-key.pub`, which came with the
   installer. Unsigned or otherwise signed: nothing changes.
2. Stops when the release is not newer than every installed version, or is
   installed already. A version chosen with `switch.sh --back` stays.
3. Fetches the build and the installer of the release and checks them
   against the SHA-256 in the signed manifest.
4. Installs with the installer of the release, without touching the Steam
   library entry. When Helium runs, the new version starts with Helium's
   next start.

A release whose files do not match its manifest, or whose installer fails,
is noted in `update-failed` and not fetched again until a newer one comes.
`rm ~/.local/share/helium-frame/update-failed` makes the next run try it
again.

The releases are made on forge with `build/release.sh` (see
`docs/building.md`). It prepares and signs them, it never uploads.

## Switching between versions

```sh
~/.local/share/helium-frame/switch.sh            # lists them, * is current
~/.local/share/helium-frame/switch.sh --back     # the version before
~/.local/share/helium-frame/switch.sh ID         # a given version
```

A switch is refused while Helium runs. A switch by hand replaces a pending
one. All versions share the profile.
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
