#!/usr/bin/env bash
# Builds Helium for the Steam Frame: Helium's own build flow for linux arm64
# (cross-compiled on x86-64), with the patches of patches/series on top and
# the build arguments of build/flags.frame.gn.
#
# It needs Helium's build environment (Debian trixie with the packages of
# helium-linux/docker/build.Dockerfile). build/container/run.sh starts it in
# that environment with rootless podman, which is the way to run it:
#
#   build/container/run.sh > ~/helium-frame/build.log 2>&1
#
# Everything is kept in $HELIUM_FRAME_DIR (default ~/helium-frame):
#
#   helium-linux/              imputnet/helium-linux at helium-linux.version
#   helium-linux/build/src     the Chromium tree with Helium's and our patches
#   helium-linux/build/src/out/Default   the build
#   helium-frame-arm64.tar.xz  the result, for frame/install.sh
#   stage                      one line for every milestone
#
# About 60 GB of disk and several hours for the first build. Running it again
# goes on where it stopped. After a change of a patch it takes the old series
# out of the tree, applies the new one and builds what changed.
#
# A new Helium release does not start from nothing either. The built tree is
# moved aside, the new release is prepared in a fresh tree exactly as for a
# first build, and only the files whose content differs are copied into the
# kept tree. Unchanged files keep their times, so the build redoes only what
# changed, and the build output and the ThinLTO cache stay. A new PGO profile
# (a new Chromium version) still compiles everything, since every object
# depends on it.
#
#   HELIUM_FRAME_STEPS  steps to run, in order (default "prepare build package")
#   HELIUM_VERSION      a release of helium-linux other than the pinned one
set -euo pipefail

REPO=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
W=${HELIUM_FRAME_DIR:-$HOME/helium-frame}
STEPS=${HELIUM_FRAME_STEPS:-prepare build package}
mkdir -p "$W"
W=$(cd "$W" && pwd)
export HELIUM_FRAME_DIR=$W

stage() { echo "$(date -Is) $*" | tee -a "$W/stage"; }
# Stops before the disk is full.
guard() {
  local avail
  avail=$(df --output=avail -BG "$W" | tail -n 1 | tr -dc 0-9)
  if [ "$avail" -lt 12 ]; then stage "ABORT: only ${avail}G free for $W"; return 3; fi
}

# Helium's build functions and the paths they use (_src_dir, _out_dir, ...).
helium() {
  "$REPO/build/fetch-helium.sh"
  export ARCH=arm64
  # shellcheck disable=SC1091
  . "$W/helium-linux/scripts/shared.sh"
  setup_environment
}

# git apply on the tree: a patch goes in whole or not at all, after a check,
# and without fuzz. The tree lies inside the helium-linux checkout, where git
# apply would skip every path outside build/src and pass any check, so git
# must not look for a repository above the tree. GNU patch is not used: it
# takes a hunk with less context after than before for one at the end of the
# file, and patches/0003 has such a hunk.
tree_git() {
  ( cd "$_src_dir" &&
    GIT_CEILING_DIRECTORIES=$(dirname "$_src_dir") &&
    export GIT_CEILING_DIRECTORIES &&
    git apply --check "$@" &&
    git apply "$@" )
}

# Our series on top of Helium's. A copy of every applied patch is kept beside
# the tree. When the series differs from the copies, the copies are taken out
# again in reverse order and the series is applied anew.
frame_patches() {
  local applied=$_build_dir/frame-patches name
  local -a series=() old=()
  mapfile -t series < <(grep -v -e '^#' -e '^[[:space:]]*$' "$REPO/patches/series")
  [ ! -f "$applied/series" ] || mapfile -t old < "$applied/series"

  local same=true
  [ "${series[*]}" = "${old[*]}" ] || same=false
  for name in "${old[@]}"; do
    cmp -s "$REPO/patches/$name" "$applied/$name" || same=false
  done
  if $same && [ -f "$applied/series" ]; then
    stage "patches: the series is applied (${#series[@]})"
    return
  fi

  local i
  for (( i = ${#old[@]} - 1; i >= 0; i-- )); do
    tree_git -R "$applied/${old[i]}"
    rm "$applied/${old[i]}"
    if (( i > 0 )); then printf '%s\n' "${old[@]:0:i}" > "$applied/series"; else : > "$applied/series"; fi
    stage "patches: took out ${old[i]}"
  done

  mkdir -p "$applied"
  : > "$applied/series"
  for name in "${series[@]}"; do
    tree_git "$REPO/patches/$name"
    cp "$REPO/patches/$name" "$applied/$name"
    echo "$name" >> "$applied/series"
    stage "patches: applied $name"
  done
}

# Helium's arguments, with ours in place of the lines that have the same name.
gn_args() {
  write_gn_args > /dev/null
  local ours=$REPO/build/flags.frame.gn name
  for name in $(sed -n 's/^\([a-z0-9_]\+\) *=.*/\1/p' "$ours"); do
    sed -i "/^$name *=/d" "$_out_dir/args.gn"
  done
  grep -v -e '^#' -e '^[[:space:]]*$' "$ours" >> "$_out_dir/args.gn"
}

# What the tree was prepared from.
source_id() {
  echo "helium-linux $(git -C "$_root_dir" describe --tags) ($(git -C "$_root_dir" rev-parse HEAD)), helium $(git -C "$_main_repo" rev-parse HEAD), chromium $(cat "$_main_repo/chromium_version.txt")"
}

prepare() {
  helium
  guard
  local kept=$_build_dir/src.kept want have
  want=$(source_id)
  have=$(cat "$_src_dir/.frame-source" 2>/dev/null || true)
  stage "prepare: $want"

  if [ -d "$kept" ]; then
    stage "prepare: a fresh tree was being made beside the kept one, starting it again"
    rm -rf "$_src_dir"
  elif [ -e "$_src_dir/.downloaded.stamp" ] && [ "$have" != "$want" ]; then
    if [ -d "$_out_dir" ]; then
      stage "prepare: the tree is of ${have:-an unknown source}, its build is kept and a fresh tree is made beside it"
      mv "$_src_dir" "$kept"
    else
      # Prepared, never built: nothing in it is worth keeping.
      stage "prepare: removing the unbuilt tree of ${have:-an unknown source}"
      rm -rf "$_src_dir" "$_build_dir/frame-patches" "$_namesubs_cache"
    fi
  fi
  if [ -d "$kept" ]; then
    # They describe the kept tree. The fresh one gets its own.
    rm -rf "$_build_dir/frame-patches" "$_namesubs_cache"
    local avail
    avail=$(df --output=avail -BG "$W" | tail -n 1 | tr -dc 0-9)
    if [ "$avail" -lt 25 ]; then stage "ABORT: only ${avail}G free, a fresh tree beside the kept one needs 25G"; return 3; fi
  fi

  # Helium's scripts/build.sh, without its removal of out/ before every build.
  fetch_sources false false
  # Written once the source is unpacked, so that an interrupted prepare goes
  # on in the same tree and one for another release is recognised.
  [ -f "$_src_dir/.frame-source" ] || echo "$want" > "$_src_dir/.frame-source"
  guard
  apply_patches
  apply_domsub
  helium_substitution
  helium_apply_translations
  helium_version
  helium_resources
  frame_patches

  # The profile Helium's own arm64 builds are optimised with. Fetched once
  # for a tree: another profile would compile everything anew.
  if [ ! -f "$_src_dir/.frame-pgo.stamp" ]; then
    stage "$(fetch_pgo_profile true | tail -n 1)"
    touch "$_src_dir/.frame-pgo.stamp"
  fi

  if [ -d "$kept" ]; then
    # No -t: a file with the same content keeps the time it has in the kept
    # tree. A changed file gets the time of the copy, newer than its objects.
    stage "prepare: copying what changed into the kept tree"
    guard
    local changed
    changed=$(rsync -rlpD --checksum --delete --exclude=/out/ --itemize-changes \
                "$_src_dir/" "$kept/" | grep -c . || true)
    rm -rf "$_src_dir"
    mv "$kept" "$_src_dir"
    stage "prepare: $changed files and folders changed, added or removed"
  fi

  gn_args
  stage "gn gen"
  gn_gen
  local arg
  for arg in enable_openxr use_v4l2_codec use_vaapi use_av1_hw_decoder use_v4l2_stateless_av1_decoder; do
    (cd "$_src_dir" && ./buildtools/linux64/gn args out/Default --short --list=$arg)
  done | tee -a "$W/stage"
}

build() {
  helium
  cd "$_src_dir"
  stage "build"
  ( while sleep 600; do guard || { pkill -u "$(id -u)" -f "(siso|ninja).*out/Default"; exit 3; }; done ) &
  local watch=$! rc=0
  SISO_PATH="$_src_dir/third_party/siso/cipd/siso" \
    "$_src_dir/third_party/depot_tools/autoninja.py" -C "$_out_dir" chrome || rc=$?
  kill "$watch" 2>/dev/null || true
  [ "$rc" = 0 ] || { stage "build FAILED with $rc"; return "$rc"; }
  stage "built $(ls -la --time-style=long-iso "$_out_dir/helium")"
}

package() {
  helium
  local out=$W/package archive=$W/helium-frame-arm64.tar.xz file strip
  stage "package"
  rm -rf "$out"
  mkdir -p "$out/locales"
  # What Helium's own archive holds, without chromedriver. The build makes
  # no xdg-mime or xdg-settings, and Helium's archive lacks them too.
  for file in $(grep -v '^chromedriver$' "$_root_dir/package/runtime-files.txt"); do
    case $file in
      xdg-mime|xdg-settings) [ -e "$_out_dir/$file" ] || continue ;;
    esac
    cp -r "$_out_dir/$file" "$out/"
  done
  cp "$_out_dir/locales/"*.pak "$out/locales/"
  ln -s helium "$out/chrome"

  strip=$_src_dir/third_party/llvm-build/Release+Asserts/bin/llvm-strip
  [ -x "$strip" ] || strip=$(command -v llvm-strip || true)
  if [ -n "$strip" ]; then
    for file in "$out"/*; do
      if [ -f "$file" ] && [ ! -L "$file" ] && [ "$(head -c 4 "$file" | tr -d '\0')" = $'\x7fELF' ]; then
        "$strip" "$file"
      fi
    done
  else
    stage "package: no llvm-strip, the binaries keep their symbol tables"
  fi

  {
    echo "Helium for the Steam Frame"
    echo "helium-linux: $(git -C "$_root_dir" describe --tags) ($(git -C "$_root_dir" rev-parse HEAD))"
    echo "helium: $(git -C "$_main_repo" rev-parse HEAD)"
    echo "chromium: $(cat "$_main_repo/chromium_version.txt")"
    echo "recipe: $(git -C "$REPO" rev-parse HEAD 2>/dev/null || echo unknown)$(git -C "$REPO" status --porcelain 2>/dev/null | grep -q . && echo ' with changes')"
    echo "built: $(date -u -Is -r "$_out_dir/helium")"
    echo "patches:"
    (cd "$_build_dir/frame-patches" && sha256sum $(cat series) | sed 's/^/  /')
    echo "args.gn:"
    sed 's/^/  /' "$_out_dir/args.gn"
  } > "$out/FRAME-BUILD"

  tar -C "$out" -cf - . | xz -T0 -6 > "$archive.part"
  mv "$archive.part" "$archive"
  (cd "$W" && sha256sum "$(basename "$archive")" > "$archive.sha256")
  stage "DONE $(ls -la --time-style=long-iso "$archive") sha256 $(cut -c1-64 "$archive.sha256")"
  stage "helium binary sha256 $(sha256sum "$out/helium" | cut -c1-64)"
}

for step in $STEPS; do
  case $step in
    prepare|build|package) "$step" ;;
    *) echo "unknown step: $step" >&2; exit 2 ;;
  esac
done
