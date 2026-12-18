#!/usr/bin/env bash
# Runs build/build.sh in Helium's build environment with rootless podman. The
# image is made from helium-linux/docker/build.Dockerfile of the pinned
# release (Debian trixie), so the host needs git and podman only. Takes the
# variables of build.sh. The tree and the build stay in $HELIUM_FRAME_DIR
# (default ~/helium-frame) and belong to the calling user.
#
#   build/container/run.sh             # what build.sh does
#   build/container/run.sh bash        # a shell in the same environment
#
# On a machine that does other work too, start it niced and detached:
#
#   systemd-run --user --unit=helium-frame -p Nice=15 \
#     bash -c 'build/container/run.sh > ~/helium-frame/build.log 2>&1'
set -euo pipefail

REPO=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)
W=${HELIUM_FRAME_DIR:-$HOME/helium-frame}
mkdir -p "$W"
W=$(cd "$W" && pwd)
export HELIUM_FRAME_DIR=$W
TAG=${HELIUM_VERSION:-$(tr -d '[:space:]' < "$REPO/helium-linux.version")}
IMAGE=localhost/helium-frame-build:$TAG

"$REPO/build/fetch-helium.sh"
podman image exists "$IMAGE" ||
  podman build -t "$IMAGE" -f build.Dockerfile \
    --build-arg "UID=$(id -u)" --build-arg "GID=$(id -g)" "$W/helium-linux/docker"

[ $# -gt 0 ] || set -- /recipe/build/build.sh
tty=()
[ ! -t 0 ] || tty=(-it)
# The same paths and the same user inside and outside, so that the tree can
# be looked at and changed from either side.
exec podman run --rm --init "${tty[@]}" --name helium-frame-build \
  --userns=keep-id --pids-limit=-1 --oom-score-adj=500 \
  -v "$REPO:/recipe:ro" -v "$W:$W" -w "$W" \
  -e HELIUM_FRAME_DIR="$W" -e HELIUM_VERSION="$TAG" -e HELIUM_FRAME_STEPS \
  "$IMAGE" "$@"
