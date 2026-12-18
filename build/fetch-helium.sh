#!/usr/bin/env bash
# Puts imputnet/helium-linux, with imputnet/helium as its submodule, at the
# release named in helium-linux.version into $HELIUM_FRAME_DIR/helium-linux.
# build.sh and container/run.sh both call it. It changes nothing when the
# checkout is at that release already.
set -euo pipefail

REPO=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
W=${HELIUM_FRAME_DIR:-$HOME/helium-frame}
TAG=${HELIUM_VERSION:-$(tr -d '[:space:]' < "$REPO/helium-linux.version")}
dir=$W/helium-linux

mkdir -p "$W"
[ -d "$dir/.git" ] || git clone -q https://github.com/imputnet/helium-linux.git "$dir"

want=$(git -C "$dir" rev-parse -q --verify "refs/tags/$TAG^{commit}" 2>/dev/null || true)
if [ -z "$want" ]; then
  git -C "$dir" fetch -q --tags origin
  want=$(git -C "$dir" rev-parse -q --verify "refs/tags/$TAG^{commit}") ||
    { echo "fetch-helium: helium-linux has no release $TAG" >&2; exit 1; }
fi

if [ "$(git -C "$dir" rev-parse HEAD)" != "$want" ]; then
  # Helium's patches are applied to the unpacked tree once and cannot be
  # taken out of it again, so a tree belongs to the release it was made for.
  if [ -e "$dir/build/src/.downloaded.stamp" ]; then
    echo "fetch-helium: $dir/build/src was prepared for another Helium release." >&2
    echo "Remove it (rm -rf $dir/build/src) and run the build again for $TAG." >&2
    exit 1
  fi
  git -C "$dir" checkout -q --detach "$want"
fi
git -C "$dir" submodule update -q --init

echo "helium-linux $TAG, helium $(git -C "$dir/helium-chromium" rev-parse --short HEAD), Chromium $(cat "$dir/helium-chromium/chromium_version.txt")"
