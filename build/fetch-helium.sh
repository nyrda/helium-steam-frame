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
  # A tree prepared for another release stays: build.sh sees from its
  # .frame-source that it is of another release, prepares a fresh tree
  # beside it and copies what changed into it.
  git -C "$dir" checkout -q --detach "$want"
fi
git -C "$dir" submodule update -q --init

echo "helium-linux $TAG, helium $(git -C "$dir/helium-chromium" rev-parse --short HEAD), Chromium $(cat "$dir/helium-chromium/chromium_version.txt")"
