#!/usr/bin/env bash
# Keeps a current build of Helium for the Steam Frame on forge and on the
# headset. docs/upkeep.md describes the procedure that the nightly task
# follows. In short, `build/upkeep.sh run`:
#
#   1. asks GitHub for the latest release of imputnet/helium-linux and stops
#      when the newest kept build is of that release already
#   2. checks that patches/series applies to it (build/check-patches.py)
#   3. builds the new release niced, with Helium's own flow and our series
#      (build/container/run.sh), in the kept tree of the previous release:
#      only what changed is compiled
#   4. checks the archive (no headset needed) and keeps it in builds/, with
#      the one before it, removing older ones
#   5. publishes the newest kept build as a GitHub release, once: pushes
#      main, prepares the signed release (build/release.sh) and uploads it
#   6. puts the newest kept build on the headset, as a new version beside the
#      old one, when the headset answers, Helium is installed there and does
#      not run
#   7. writes a report
#
# It never forces a patch, never skips a check, never starts the browser on
# the headset beyond `helium --version` and never enters VR. It publishes
# only builds that passed every check. A release that failed is not built
# again until the recipe changes.
#
#   build/upkeep.sh run              the whole procedure (start it niced, see docs/upkeep.md)
#   build/upkeep.sh latest           prints the latest release of helium-linux
#   build/upkeep.sh check ARCHIVE    the checks of step 4, for any archive
#   build/upkeep.sh keep ARCHIVE     check it and keep it in builds/
#   build/upkeep.sh publish          step 5 alone
#   build/upkeep.sh deliver          step 6 alone
#   build/upkeep.sh status           what is kept, what is on the headset
#
#   HELIUM_FRAME_DIR      work directory (default ~/helium-frame)
#   HELIUM_FRAME_HEADSET  ssh destination (default steamos@192.168.22.161)
#   HELIUM_FRAME_GITHUB   repository of the releases (default nyrda/helium-steam-frame)
set -euo pipefail

REPO=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
W=${HELIUM_FRAME_DIR:-$HOME/helium-frame}
BUILDS=$W/builds
U=$W/upkeep
HEADSET=${HELIUM_FRAME_HEADSET:-steamos@192.168.22.161}
GITHUB=${HELIUM_FRAME_GITHUB:-nyrda/helium-steam-frame}
RELEASE_URL=https://github.com/$GITHUB/releases/latest/download
ARCHIVE_NAME=helium-frame-arm64.tar.xz
# Free space a build of a new release needs, with the tree, the build and
# the download, in GB. The first build used about 70 (measured below).
NEED_GB=${HELIUM_FRAME_NEED_GB:-80}
# With the built tree of the previous release kept.
NEED_KEPT_GB=${HELIUM_FRAME_NEED_KEPT_GB:-30}
mkdir -p "$BUILDS" "$U/reports" "$U/failed"

REPORT=''
say() { echo "$*"; [[ -z "$REPORT" ]] || echo "$*" >> "$REPORT"; }
free_gb() { df --output=avail -BG "$W" | tail -n 1 | tr -dc 0-9; }
ssh_headset() { ssh -o BatchMode=yes -o ConnectTimeout=10 "$HEADSET" "$@"; }

# The latest release (no draft, no prerelease) of helium-linux.
latest() {
  curl -fsS --max-time 60 -A helium-frame-upkeep \
    https://api.github.com/repos/imputnet/helium-linux/releases/latest |
    python3 -c 'import json, sys; print(json.load(sys.stdin)["tag_name"])'
}

frame_build() { tar -xJOf "$1" ./FRAME-BUILD; }

# The version id of an archive, as frame/install.sh names it on the headset.
archive_id() {
  local info release built
  info=$(frame_build "$1")
  release=$(sed -n 's/^helium-linux: \([^ ]*\).*/\1/p' <<< "$info")
  built=$(sed -n 's/^built: //p' <<< "$info")
  echo "$release-$(date -u -d "$built" +%Y%m%dT%H%MZ)"
}

# Kept builds, oldest first.
kept() {
  local d
  for d in "$BUILDS"/*/; do
    d=$(basename "$d")
    [[ $d == '*' || $d == *.part ]] || echo "$d"
  done | sort -V
}
newest_kept() { kept | tail -n 1; }
release_of() { echo "${1%-*}"; }

# Strings only a build with the V4L2 stateful decoder has. Helium's own
# arm64 build has none of them.
V4L2_STRINGS=(
  "Failed to subscribe to V4L2_EVENT_SOURCE_CHANGE"
  "Failed dequeing an event"
)

# The checks that need no headset. Prints one line per check, returns 1
# when one fails. With RELEASE, the archive has to be of that release.
check() {
  local tmp rc=0
  [[ -f "$1" ]] || { say "check: no archive $1"; return 1; }
  tmp=$(mktemp -d)
  check_in "$tmp" "$@" || rc=$?
  rm -rf "$tmp"
  return "$rc"
}

check_in() {
  local tmp=$1 archive=$2 release=${3:-} failed=0 info name
  fail() { say "  FAILED: $*"; failed=$((failed + 1)); }
  ok() { say "  ok: $*"; }

  say "Checks of $(basename "$archive") ($(du -h "$archive" | cut -f1), sha256 $(sha256sum "$archive" | cut -c1-16)…)"
  if ! xz -t "$archive" 2>/dev/null; then fail "the archive is damaged"; return 1; fi
  tar -xJf "$archive" -C "$tmp"
  [[ -f "$tmp/FRAME-BUILD" ]] || { fail "no FRAME-BUILD in the archive"; return 1; }
  info=$(cat "$tmp/FRAME-BUILD")

  local got
  got=$(sed -n 's/^helium-linux: \([^ ]*\).*/\1/p' <<< "$info")
  if [[ -n "$release" && "$got" != "$release" ]]; then fail "it is Helium $got, not $release"; else ok "Helium $got, $(grep '^chromium:' <<< "$info")"; fi

  # The archive is the one the last build made, not an older one left over
  # (a link killed for lack of memory leaves the old binary in place).
  local stage_bin stage_arch
  stage_bin=$(sed -n 's/.*helium binary sha256 \([0-9a-f]*\)$/\1/p' "$W/stage" 2>/dev/null | tail -n 1)
  stage_arch=$(sed -n 's/.* DONE .* sha256 \([0-9a-f]*\)$/\1/p' "$W/stage" 2>/dev/null | tail -n 1)
  if [[ "$(sha256sum "$tmp/helium" | cut -c1-64)" == "$stage_bin" && "$(sha256sum "$archive" | cut -c1-64)" == "$stage_arch" ]]; then
    ok "it is what the last build packed ($(sed -n 's/^built: //p' <<< "$info"))"
  else
    fail "it is not what the last build packed according to $W/stage"
  fi

  # Our series, unchanged, and nothing else.
  local want have
  want=$(grep -v -e '^#' -e '^[[:space:]]*$' "$REPO/patches/series" | while read -r name; do
    echo "$(sha256sum "$REPO/patches/$name" | cut -c1-64)  $name"; done)
  have=$(sed -n '/^patches:/,/^args.gn:/p' <<< "$info" | sed -n 's/^  \([0-9a-f]\{64\}  .*\)/\1/p')
  if [[ "$want" == "$have" ]]; then ok "the series of $(wc -l <<< "$want") patches, as in the repository"; else fail "the patches in FRAME-BUILD differ from patches/series"; fi

  # Our build arguments are in args.gn, and gn took them (build.sh logs
  # what gn made of them in the stage file).
  local line arg val before_args=$failed
  while read -r line; do
    arg=${line%% *}; val=${line##* }
    grep -q "^  $arg = $val\$" <<< "$info" || fail "args.gn lacks $line"
  done < <(grep -v -e '^#' -e '^[[:space:]]*$' "$REPO/build/flags.frame.gn" | sed 's/ *= */ = /')
  for arg in enable_openxr use_v4l2_codec use_av1_hw_decoder; do
    [[ "$(grep "^$arg = " "$W/stage" 2>/dev/null | tail -n 1)" == "$arg = true" ]] || fail "gn did not set $arg = true"
  done
  for arg in use_vaapi use_v4l2_stateless_av1_decoder; do
    [[ "$(grep "^$arg = " "$W/stage" 2>/dev/null | tail -n 1)" == "$arg = false" ]] || fail "gn did not set $arg = false"
  done
  (( failed > before_args )) || ok "build arguments: OpenXR, V4L2 and AV1 on, VA-API off, as gn took them"

  # An arm64 binary with the V4L2 stateful decoder and OpenXR in it.
  if [[ "$(readelf -h "$tmp/helium" 2>/dev/null | sed -n 's/^ *Machine: *//p')" == AArch64 ]]; then ok "helium is an arm64 program"; else fail "helium is not an arm64 program"; fi
  local s missing=0
  for s in "${V4L2_STRINGS[@]}"; do grep -q -a -F "$s" "$tmp/helium" || missing=1; done
  if (( missing )); then fail "helium has no V4L2 stateful decoder in it"; else ok "the V4L2 stateful decoder is in it"; fi
  if grep -q -a -F OpenXR "$tmp/helium"; then ok "OpenXR is in it"; else fail "helium has no OpenXR in it"; fi

  # What the headset needs to start it.
  for name in helium chrome helium_crashpad_handler resources.pak icudtl.dat v8_context_snapshot.bin \
      libEGL.so libGLESv2.so libvulkan.so.1 locales/en-US.pak product_logo_256.png; do
    [[ -e "$tmp/$name" ]] || fail "$name is missing"
  done
  if grep -q -a -F uBlock "$tmp/resources.pak"; then ok "uBlock Origin is bundled"; else fail "uBlock Origin is not in resources.pak"; fi

  # Shared libraries it needs that the kept build before did not need: the
  # headset might not have them. Not a failure, frame/install.sh runs
  # `helium --version` before it switches, but worth a look.
  local before
  before=$(newest_kept)
  if [[ -n "$before" && -f "$BUILDS/$before/needed.txt" ]]; then
    readelf -d "$tmp/helium" | sed -n 's/.*(NEEDED).*\[\(.*\)\]/\1/p' | sort > "$tmp/needed.txt"
    local new
    new=$(comm -13 "$BUILDS/$before/needed.txt" "$tmp/needed.txt" | tr '\n' ' ')
    [[ -z "$new" ]] || say "  note: needs libraries $before did not: $new"
  fi
  (( failed == 0 ))
}

# Checks an archive and keeps it as builds/ID, then removes all but the two
# newest kept builds.
keep() {
  local archive=$1 release=${2:-} id dir
  check "$archive" "$release" || return 1
  id=$(archive_id "$archive")
  dir=$BUILDS/$id
  if [[ -d "$dir" ]]; then say "Kept already as $dir"; return 0; fi
  rm -rf "$dir.part"
  mkdir -p "$dir.part"
  cp "$archive" "$dir.part/$ARCHIVE_NAME"
  (cd "$dir.part" && sha256sum "$ARCHIVE_NAME" > "$ARCHIVE_NAME.sha256")
  frame_build "$archive" > "$dir.part/FRAME-BUILD"
  # readelf needs a file it can seek in, not a pipe.
  tar -xJOf "$archive" ./helium > "$dir.part/helium.tmp"
  readelf -d "$dir.part/helium.tmp" | sed -n 's/.*(NEEDED).*\[\(.*\)\]/\1/p' |
    sort > "$dir.part/needed.txt"
  rm -f "$dir.part/helium.tmp"
  mv "$dir.part" "$dir"
  say "Kept as $dir"
  local old
  for old in $(kept | head -n -2); do
    rm -rf "${BUILDS:?}/$old"
    say "Removed the kept build $old (two newer ones are kept)"
  done
}

# Publishes the newest kept build as a GitHub release, unless it is
# published already. Every kept build passed the checks of keep(). The
# recipe commit has to be public first, the release's tag points at it.
publish() {
  local id out
  id=$(newest_kept)
  [[ -n "$id" ]] || { say "Release: no kept build to publish."; return 0; }
  if gh release view "$id" -R "$GITHUB" > /dev/null 2>&1; then
    say "Release: $id is published."
    return 0
  fi
  if [[ -n "$(git -C "$REPO" status --porcelain)" || "$(git -C "$REPO" symbolic-ref -q --short HEAD)" != main ]]; then
    say "Release: the repository has changes or is not on main, so $id is not published. The next run tries again."
    return 1
  fi
  if ! out=$(git -C "$REPO" push -q origin main 2>&1); then
    sed 's/^/  | /' <<< "$out" | tee -a "${REPORT:-/dev/null}"
    say "Release: pushing main to $GITHUB failed, so $id is not published. The next run tries again."
    return 1
  fi
  if ! out=$("$REPO/build/release.sh" "$id" --url "$RELEASE_URL" 2>&1); then
    sed 's/^/  | /' <<< "$out" | tee -a "${REPORT:-/dev/null}"
    say "Release: build/release.sh failed for $id."
    return 1
  fi
  local info helium chromium notes rc=0
  info=$(cat "$BUILDS/$id/FRAME-BUILD")
  helium=$(sed -n 's/^helium-linux: \([^ ]*\).*/\1/p' <<< "$info")
  chromium=$(sed -n 's/^chromium: \([0-9]*\).*/\1/p' <<< "$info")
  notes=$(mktemp)
  sed -e "s/@HELIUM@/$helium/g" -e "s/@CHROMIUM@/$chromium/g" -e "s|@REPO@|$GITHUB|g" \
    "$REPO/build/release-notes.md" > "$notes"
  out=$(gh release create "$id" -R "$GITHUB" --target "$(git -C "$REPO" rev-parse HEAD)" --latest \
    --title "Helium $helium for the Steam Frame" --notes-file "$notes" "$W/release/$id"/* 2>&1) || rc=$?
  rm -f "$notes"
  if (( rc )); then
    sed 's/^/  | /' <<< "$out" | tee -a "${REPORT:-/dev/null}"
    say "Release: uploading $id failed (exit $rc). The next run tries again."
    gh release view "$id" -R "$GITHUB" > /dev/null 2>&1 &&
      say "  A release $id exists now, maybe incomplete: look at it before the next run."
    return 1
  fi
  say "Release: published $id, $out"
  # The kept builds' release folders, the archive in each is a copy.
  local old
  for old in "$W"/release/*/; do
    old=$(basename "$old")
    kept | grep -qx -- "$old" || rm -rf "${W:?}/release/$old"
  done
}

# Puts the newest kept build on the headset, if it may.
deliver() {
  local id
  id=$(newest_kept)
  [[ -n "$id" ]] || { say "Headset: no kept build to put on it."; return 0; }
  if ! ssh_headset true 2>/dev/null; then
    say "Headset: does not answer ($HEADSET), so whether it has $id is not known. The next run looks again."
    return 0
  fi
  if ! ssh_headset 'test -x ~/.local/bin/helium-frame && test -L ~/helium-frame/current'; then
    say "Headset: Helium is not installed there (frame/install.sh was never run, or it was removed). Nothing put on it."
    return 0
  fi
  local current
  current=$(ssh_headset 'basename "$(readlink ~/helium-frame/current)"')
  if ssh_headset "test -d ~/helium-frame/versions/$id"; then
    if [[ "$current" == "$id" ]]; then say "Headset: $id is installed and current."
    else say "Headset: $id is installed, but the launcher starts $current (switched back by hand, or the switch was refused while Helium ran)."; fi
    return 0
  fi
  if ssh_headset '~/.local/share/helium-frame/switch.sh --running' > /dev/null 2>&1; then
    say "Headset: Helium is running, nothing copied. $id waits for the next run."
    return 0
  fi
  say "Headset: installing $id beside $current"
  ssh_headset 'rm -rf ~/helium-frame/incoming && mkdir -p ~/helium-frame/incoming'
  scp -q -o BatchMode=yes "$BUILDS/$id/$ARCHIVE_NAME" "$HEADSET:helium-frame/incoming/"
  scp -q -r -o BatchMode=yes "$REPO/frame" "$HEADSET:helium-frame/incoming/"
  local out rc=0
  out=$(ssh_headset "cd ~/helium-frame/incoming && echo '$(cut -c1-64 "$BUILDS/$id/$ARCHIVE_NAME.sha256")  $ARCHIVE_NAME' | sha256sum -c --quiet &&
    HELIUM_FRAME_NO_STEAM=1 frame/install.sh $ARCHIVE_NAME" 2>&1) || rc=$?
  ssh_headset 'rm -rf ~/helium-frame/incoming' || true
  sed 's/^/  | /' <<< "$out" | tee -a "${REPORT:-/dev/null}"
  if (( rc )); then say "Headset: FAILED to install $id (exit $rc). The launcher still starts $current."; return 1; fi
  current=$(ssh_headset 'basename "$(readlink ~/helium-frame/current)"')
  if [[ "$current" == "$id" ]]; then say "Headset: $id installed and current. Back with ~/.local/share/helium-frame/switch.sh --back"
  else say "Headset: $id installed, the launcher still starts $current."; fi
}

status() {
  echo "Kept builds in $BUILDS:"
  kept | sed 's/^/  /'
  echo "Latest release of helium-linux: $(latest 2>/dev/null || echo unknown)"
  if ssh_headset true 2>/dev/null; then
    echo "On the headset:"
    ssh_headset '~/.local/share/helium-frame/switch.sh 2>/dev/null || echo "  not installed"' | sed 's/^/  /'
  else
    echo "The headset does not answer."
  fi
}

# Is another build running? The manual one runs as the unit helium-frame,
# both use the container helium-frame-build.
busy() {
  systemctl --user is-active -q helium-frame 2>/dev/null ||
    podman container exists helium-frame-build 2>/dev/null
}

run() {
  local started release recipe newest
  started=$(date -Is)
  REPORT=$U/reports/$(date +%Y-%m-%dT%H%M).md
  ln -sfn "reports/$(basename "$REPORT")" "$U/last-report.md"
  exec 9> "$U/lock"
  flock -n 9 || { say "Another upkeep run holds $U/lock. Nothing done."; return 0; }
  find "$U/reports" -name '*.md' -mtime +90 -delete
  say "# Upkeep of Helium for the Steam Frame, $started"
  say ""
  recipe=$(git -C "$REPO" rev-parse --short HEAD)

  if ! release=$(latest); then
    say "Could not ask GitHub for the latest release of helium-linux. Nothing built."
    publish || true
    deliver || true
    return 1
  fi
  newest=$(newest_kept)
  say "Latest Helium release: $release. Newest kept build: ${newest:-none}. Recipe: $recipe."

  if [[ -n "$newest" ]] && [[ "$(printf '%s\n%s\n' "$(release_of "$newest")" "$release" | sort -V | tail -n 1)" == "$(release_of "$newest")" ]]; then
    say "No new release. Nothing built."
    publish || true
    deliver || true
    return 0
  fi

  local marker=$U/failed/$release
  if [[ -f "$marker" ]] && [[ "$(sed -n 's/^recipe: //p' "$marker")" == "$recipe" ]]; then
    say "Helium $release failed before with this recipe and waits for a person:"
    sed -n 's/^reason: /  /p' "$marker" | tee -a "$REPORT"
    publish || true
    deliver || true
    return 1
  fi
  failed() {
    printf 'release: %s\nrecipe: %s\nwhen: %s\nreason: %s\n' "$release" "$recipe" "$(date -Is)" "$1" > "$marker"
    say "FAILED: $1"
    say "Left for a person. Not built again until the recipe changes (see docs/upkeep.md)."
    publish || true
    deliver || true
    return 1
  }

  if busy; then say "A build runs already (unit helium-frame or container helium-frame-build). Nothing done."; return 0; fi

  say ""
  say "## Patches"
  local out
  if ! out=$(python3 "$REPO/build/check-patches.py" "$release" 2>&1); then
    sed 's/^/  /' <<< "$out" | tee -a "$REPORT"
    failed "the series does not apply to Helium $release (build/check-patches.py)"; return 1
  fi
  sed 's/^/  /' <<< "$out" | tee -a "$REPORT"

  say ""
  say "## Build"
  # The built tree stays: build.sh prepares the new release in a fresh tree
  # beside it and copies only what changed into it, so only what changed is
  # compiled again. That needs about 30 GB free, a first build 80 GB. The old
  # download goes, the new release brings its own.
  local tree=$W/helium-linux/build need=$NEED_GB
  if [[ -d "$tree/src/out/Default" ]]; then
    need=$NEED_KEPT_GB
    say "The built tree of the previous release is kept, only what changed is compiled."
  fi
  rm -rf "$tree/download_cache"
  if (( $(free_gb) < need )); then
    failed "not enough disk: $(free_gb) GB free, the build needs $need GB"; return 1
  fi
  local log=$U/build-$release.log
  say "Building Helium $release, log in $log"
  local rc=0 t0=$SECONDS
  HELIUM_VERSION=$release "$REPO/build/container/run.sh" > "$log" 2>&1 || rc=$?
  if (( rc )); then
    say "  last lines of the log:"
    tail -n 15 "$log" | sed 's/^/  | /' | tee -a "$REPORT"
    if journalctl -k --since "$started" --no-pager 2>/dev/null | grep -qi 'out of memory'; then
      say "  The kernel killed a process for lack of memory during the build."
    fi
    failed "the build of Helium $release stopped with exit $rc after $(( (SECONDS - t0) / 60 )) minutes"; return 1
  fi
  say "Built in $(( (SECONDS - t0) / 60 )) minutes. $(free_gb) GB free."

  say ""
  say "## Checks"
  if ! keep "$W/$ARCHIVE_NAME" "$release"; then
    failed "a check of the build of Helium $release failed"; return 1
  fi

  # The pin follows the build, as a local commit, when the repository has
  # no other changes. The release step pushes it.
  if [[ -z "$(git -C "$REPO" status --porcelain)" && "$(git -C "$REPO" symbolic-ref -q --short HEAD)" == main ]]; then
    echo "$release" > "$REPO/helium-linux.version"
    git -C "$REPO" commit -q -m "Move to Helium $release" -- helium-linux.version
    say "Committed the pin helium-linux.version = $release ($(git -C "$REPO" rev-parse --short HEAD))."
  else
    say "The repository has changes or is not on main: the pin helium-linux.version stays, set it to $release by hand."
  fi

  # Build images of releases no longer kept.
  local image tag
  for image in $(podman images --format '{{.Repository}}:{{.Tag}}' | grep '^localhost/helium-frame-build:'); do
    tag=${image##*:}
    [[ "$tag" == "$release" ]] || kept | grep -q "^$tag-" || { podman rmi -f "$image" > /dev/null && say "Removed the build image $image"; }
  done

  say ""
  say "## Release"
  local published=0
  publish || published=$?

  say ""
  say "## Headset"
  deliver || return 1
  return "$published"
}

case "${1:-}" in
  run) run ;;
  latest) latest ;;
  check) [[ $# -ge 2 ]] || { echo "usage: $0 check ARCHIVE [RELEASE]" >&2; exit 2; }; check "$2" "${3:-}" ;;
  keep) [[ $# -ge 2 ]] || { echo "usage: $0 keep ARCHIVE [RELEASE]" >&2; exit 2; }; keep "$2" "${3:-}" ;;
  publish) publish ;;
  deliver) deliver ;;
  status) status ;;
  *) sed -n '2,/^set -euo/p' "$0" | sed '$d' | sed 's/^# \{0,1\}//'; exit 2 ;;
esac
