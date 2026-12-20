# Upkeep: a current Helium, every night

A scheduled task in T3 Code on forge (project helium-steam-frame) runs once a
night in a fresh session. It follows this document. The work itself is done
by `build/upkeep.sh`, so that what happens can be read in one place and run
by hand the same way.

## What a run does

`build/upkeep.sh run`, in this order:

1. It asks GitHub for the latest release of
   [imputnet/helium-linux](https://github.com/imputnet/helium-linux/releases)
   (no drafts, no prereleases). When the newest kept build is of that release
   it builds nothing and goes on with step 6.
2. When that release failed before with the same recipe (the same commit of
   this repository), it builds nothing. The failure waits for a person (see
   below). Steps 6 and 7 still run, for an older build that is not
   published or has not reached the headset yet.
3. `build/check-patches.py RELEASE` checks that `patches/series` applies to
   the files of the release's Chromium version, after Helium's own changes
   to them. A patch that does not apply ends the run.
4. It builds the new release with `build/container/run.sh` in the kept
   tree of the previous release. `build.sh` moves that tree aside, prepares
   the new release in a fresh tree as for a first build, copies only the
   files whose content differs into the kept tree and builds there, so only
   what changed is compiled. A new Chromium version brings a new PGO
   profile, and every object depends on it, so that still compiles
   everything. The old download goes. The run needs 30 GB free with a kept
   tree, 80 GB without one, and stops before the build if it does not have
   them.
5. It checks the archive with `build/upkeep.sh check` (see below), keeps it
   in `~/helium-frame/builds/ID` and removes all but the two newest kept
   builds. It commits the new release to `helium-linux.version` on `main`
   when the repository has no other changes, and removes build images of
   releases no longer kept.
6. It publishes the newest kept build as a release of
   [nyrda/helium-steam-frame](https://github.com/nyrda/helium-steam-frame/releases)
   (`build/upkeep.sh publish`), unless a release of that build exists.
   Only kept builds are published, and only checked builds are kept. It
   pushes `main` (with the commit of the pin), prepares the signed release
   with `build/release.sh`, and uploads it with `gh release create` as the
   latest release, its tag on the pushed commit and its notes from
   `build/release-notes.md`. Headsets with automatic updates pick it up
   within a day. When the repository has changes, is not on `main`, or the
   push or the upload fails, nothing is published and the next run tries
   again.
7. It puts the newest kept build on the headset (`build/upkeep.sh deliver`)
   when all of this holds:
   - the headset answers on ssh within 10 seconds
   - Helium was installed there with `frame/install.sh` (an update, never a
     first install)
   - that build is not there yet
   - Helium does not run there
   It copies the archive and `frame/` to `~/helium-frame/incoming`, checks
   the archive's hash and runs `frame/install.sh` with
   `HELIUM_FRAME_NO_STEAM=1` (the Steam library entry stays as it is). The
   new build becomes a new directory in `~/helium-frame/versions` beside
   the old one, and the launcher switches to it.
   `~/.local/share/helium-frame/switch.sh --back` on the headset turns the
   switch back.
8. It writes a report to `~/helium-frame/upkeep/reports/` and links it as
   `~/helium-frame/upkeep/last-report.md`.

A run never forces a patch (no fuzz, no partial apply), never skips a check
to get a build out, never starts the browser on the headset beyond
`helium --version`, never enters VR, never touches the Steam library and
publishes only builds that passed every check. The requests it makes to
outside services are the release query to GitHub's API, the downloads of
the Chromium and Helium sources and of Helium's PGO profile, the build
image's packages, and for a new build the push to GitHub and the upload of
the release.

## The checks of a build (no headset needed)

`build/upkeep.sh check ARCHIVE [RELEASE]`:

- the archive is intact and holds `FRAME-BUILD`, for the expected Helium
  release
- the archive and its `helium` are the ones the last build packed, by their
  hashes in `~/helium-frame/stage`. A link killed for lack of memory leaves an
  old binary behind, and this catches it
- the patches in `FRAME-BUILD` are `patches/series`, byte for byte
- `args.gn` holds every line of `build/flags.frame.gn`, and gn took
  `enable_openxr`, `use_v4l2_codec` and `use_av1_hw_decoder` as true and
  `use_vaapi` and `use_v4l2_stateless_av1_decoder` as false
- `helium` is an arm64 program with the V4L2 stateful decoder (strings only
  that decoder has, which Helium's own arm64 build lacks) and OpenXR in it
- the files the headset needs to start it are there, and uBlock Origin is
  bundled in `resources.pak`
- it notes shared libraries the new build needs and the one before did not

These checks do not show that the decoder or WebXR work. That needs the
headset, see `docs/verification.md`.

## The scheduled session

The prompt of the task points here. The session does this and nothing more:

1. Read this document.
2. Start the run niced, detached from the session:

   ```sh
   cd ~/dev/helium-steam-frame
   systemd-run --user --unit=helium-frame-upkeep --collect -p Nice=15 \
     build/upkeep.sh run
   ```

   If the unit exists already, a run is going on: wait for it instead of
   starting another.
3. Wait until the unit has ended. A run with a new release builds for
   several hours. Wait with a background command, for example
   `while systemctl --user is-active -q helium-frame-upkeep; do sleep 60; done`,
   and wait again if that command times out.
4. Read `~/helium-frame/upkeep/last-report.md` and report it in the thread:
   what was built, kept, published, put on the headset, with the numbers
   in it.
5. On a failure (a line with FAILED), report the reason from the report and
   the log it names. Leave it there. Do not change a patch, the recipe or
   the headset to make it pass, and do not start the run again.

## When a run failed

The release is written to `~/helium-frame/upkeep/failed/RELEASE` with the
reason. The following nights do not build it again as long as the recipe is
at the same commit. A person:

- for a patch that no longer applies: ports it, checks it with
  `build/check-patches.py RELEASE`, commits it. The next run builds.
- for a failed build: reads `~/helium-frame/upkeep/build-RELEASE.log`,
  fixes the cause and commits, or deletes the file in `failed/` to let the
  next run try again unchanged (for a cause outside the recipe, a full disk
  or a network fault).
- for a failed check: finds out why. A check is not loosened to let a build
  through.

## By hand

```sh
build/upkeep.sh status     # kept builds, latest release, versions on the headset
build/upkeep.sh publish    # step 6 alone, publishes the newest kept build if needed
build/upkeep.sh deliver    # step 7 alone, under the same conditions
build/upkeep.sh keep ~/helium-frame/helium-frame-arm64.tar.xz   # after a build by hand
```

`keep` checks against `~/helium-frame/stage`, so it is meant right after a
build. A build by hand runs as the unit `helium-frame` (see the README), and
an upkeep run does not start while that unit or the build container runs.
