#!/usr/bin/env bash
# Prepares a release of a kept build for the updater on the headset
# (frame/update.sh), on forge. It never uploads anything.
#
#   build/release.sh keygen              makes the signing key once and
#                                        writes frame/release-key.pub
#   build/release.sh [ID] [--url URL]    prepares ~/helium-frame/release/ID
#                                        from ~/helium-frame/builds/ID
#                                        (default: the newest kept build)
#
# The folder holds what update.sh fetches:
#
#   helium-frame.release            id, then the two files with their SHA-256
#   helium-frame.release.sig        ssh-keygen -Y sign of it, namespace
#                                   helium-frame-release
#   helium-frame-arm64.tar.xz       the build
#   helium-frame-installer.tar.gz   frame/ of the committed recipe, with
#                                   update.conf naming URL when given
#   Install-Helium-Frame.desktop    with URL only: a desktop entry that
#                                   fetches and installs the newest release
#                                   with a click (build/desktop-installer.py)
#
# Publishing it is a person's step, for example with
#   gh release create ID ~/helium-frame/release/ID/*
# and then URL is https://github.com/nyrda/helium-steam-frame/releases/latest/download.
#
# The private key stays in ~/.config/helium-frame-release, outside the
# repository. Whoever has it can make builds the headsets install.
set -euo pipefail

REPO=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
W=${HELIUM_FRAME_DIR:-$HOME/helium-frame}
KEYDIR=$HOME/.config/helium-frame-release
KEY=$KEYDIR/key
NS=helium-frame-release

keygen() {
  if [[ -f "$KEY" ]]; then
    echo "The key exists already: $KEY"
  else
    mkdir -p "$KEYDIR"
    chmod 700 "$KEYDIR"
    ssh-keygen -q -t ed25519 -N '' -C "$NS" -f "$KEY"
    echo "Made $KEY"
  fi
  cut -d' ' -f1,2 "$KEY.pub" > "$REPO/frame/release-key.pub"
  echo "Wrote frame/release-key.pub, commit it so that installers carry it."
}

prepare() {
  local id='' url='' build out tmp archive_sum installer_sum
  while (( $# )); do
    case $1 in
      --url) (( $# > 1 )) || { echo "--url needs an address" >&2; exit 2; }; url=$2; shift ;;
      --url=*) url=${1#--url=} ;;
      -*) echo "usage: $0 [keygen | ID] [--url URL]" >&2; exit 2 ;;
      *) id=$1 ;;
    esac
    shift
  done
  [[ -f "$KEY" ]] || { echo "No signing key, run: $0 keygen" >&2; exit 1; }
  cmp -s <(cut -d' ' -f1,2 "$KEY.pub") "$REPO/frame/release-key.pub" ||
    { echo "frame/release-key.pub is not the public half of $KEY." >&2; exit 1; }
  if [[ -z "$id" ]]; then
    id=$(ls -1 "$W/builds" 2>/dev/null | sort -V | tail -n 1 || true)
    [[ -n "$id" ]] || { echo "No kept build in $W/builds." >&2; exit 1; }
  fi
  build=$W/builds/$id
  [[ -f "$build/helium-frame-arm64.tar.xz" ]] || { echo "No kept build $build." >&2; exit 1; }
  (cd "$build" && sha256sum --quiet -c helium-frame-arm64.tar.xz.sha256)
  if git -C "$REPO" status --porcelain -- frame | grep -q .; then
    echo "frame/ has changes that are not committed. The installer is made from the commit." >&2
    exit 1
  fi

  out=$W/release/$id
  rm -rf "$out.part"
  mkdir -p "$out.part"
  tmp=$(mktemp -d)
  trap 'rm -rf "$tmp"' RETURN
  git -C "$REPO" archive HEAD frame | tar -x -C "$tmp"
  [[ -z "$url" ]] || printf 'url=%s\n' "$url" > "$tmp/frame/update.conf"
  tar -C "$tmp" --sort=name --owner=0 --group=0 --numeric-owner -czf "$out.part/helium-frame-installer.tar.gz" frame
  cp "$build/helium-frame-arm64.tar.xz" "$out.part/"
  archive_sum=$(sha256sum "$out.part/helium-frame-arm64.tar.xz" | cut -c1-64)
  installer_sum=$(sha256sum "$out.part/helium-frame-installer.tar.gz" | cut -c1-64)
  # Install-Helium-Frame.desktop: build/desktop-installer.py with the address
  # and the public key, a desktop entry that installs the newest release with
  # a click in Plasma. Only with an address to fetch from.
  if [[ -n "$url" ]]; then
    python3 -I - "$REPO/build/desktop-installer.py" "$out.part/Install-Helium-Frame.desktop" \
      "$url" "$(cat "$REPO/frame/release-key.pub")" <<'PY_DESKTOP'
import json, os, sys
script, target, url, key = sys.argv[1:]
with open(target, "w", encoding="ascii") as out:
    out.write("#!/usr/bin/env xdg-open\n"
              "[Desktop Entry]\n"
              "Type=Application\n"
              "Name=Install Helium for the Steam Frame\n"
              "Comment=Installs or updates Helium for the Steam Frame\n"
              "Icon=system-software-install\n"
              "Exec=python3 -c \"import sys;exec(''.join(l[2:] for l in open(sys.argv[1]) "
              "if l[:2]=='#>'))\" %k\n"
              "Terminal=false\n")
    out.write("#@" + json.dumps({"schema": 1, "url": url, "key": key.strip()}) + "\n")
    with open(script, encoding="ascii") as source:
        for line in source:
            out.write("#>" + line.rstrip("\n") + "\n")
os.chmod(target, 0o755)
PY_DESKTOP
  fi
  {
    echo "id: $id"
    echo "archive: helium-frame-arm64.tar.xz $archive_sum"
    echo "installer: helium-frame-installer.tar.gz $installer_sum"
    echo "recipe: $(git -C "$REPO" rev-parse HEAD)"
  } > "$out.part/helium-frame.release"
  ssh-keygen -q -Y sign -f "$KEY" -n "$NS" "$out.part/helium-frame.release"
  rm -rf "$out"
  mv "$out.part" "$out"
  echo "Prepared $out${url:+ for $url}:"
  ls -la "$out"
}

case ${1:-} in
  keygen) keygen ;;
  *) prepare "$@" ;;
esac
