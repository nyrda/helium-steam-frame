#!/bin/bash
# Run on the Steam Frame (Desktop Mode terminal or SSH), as the normal user:
#
#   frame/install.sh helium-frame-arm64.tar.xz [--no-switch]
#
# Unpacks the build as a new version in ~/helium-frame/versions, beside the
# ones there already, and switches the launcher to it. Installs the
# `helium-frame` launcher in ~/.local/bin, a desktop menu entry and an entry
# "Helium" in the Steam library. Safe to run again.
#
# It does not switch while Helium runs, and not with --no-switch: then the
# new version waits until `~/.local/share/helium-frame/switch.sh ID`. After
# a switch it keeps the current and the previous version and removes older
# ones. It never starts the browser beyond `helium --version`, and it does
# not make Helium the default browser.
#
# Adapted from frame/install.sh of chromium-webxr-steam-frame (BSD 3-Clause,
# see LICENSE in this directory).
set -euo pipefail

here=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=common.sh
. "$here/common.sh"

archive='' switch=true
for arg in "$@"; do
  case $arg in
    --no-switch) switch=false ;;
    -*) echo "usage: $0 helium-frame-arm64.tar.xz [--no-switch]" >&2; exit 2 ;;
    *) archive=$arg ;;
  esac
done
[[ -n "$archive" && -f "$archive" ]] || { echo "usage: $0 helium-frame-arm64.tar.xz [--no-switch]" >&2; exit 2; }
[[ $(uname -m) == aarch64 ]] || { echo "This is for the Steam Frame (arm64), this machine is $(uname -m)." >&2; exit 1; }

# The version id: Helium's release and the time of the build, from the
# FRAME-BUILD file build/build.sh puts in the archive.
info=$(tar -xJOf "$archive" ./FRAME-BUILD) || { echo "$archive has no FRAME-BUILD, it is not a build of this recipe." >&2; exit 1; }
release=$(sed -n 's/^helium-linux: \([^ ]*\).*/\1/p' <<< "$info")
built=$(sed -n 's/^built: //p' <<< "$info")
[[ -n "$release" && -n "$built" ]] || { echo "FRAME-BUILD in $archive names no release or build time." >&2; exit 1; }
id=$release-$(date -u -d "$built" +%Y%m%dT%H%MZ)
dir=$root/versions/$id

mkdir -p "$root/versions"
if [[ -d "$dir" ]] && cmp -s "$dir/FRAME-BUILD" <(printf '%s\n' "$info"); then
  echo "$id is installed already."
else
  echo "Unpacking $id into $dir"
  rm -rf "$dir.part"
  mkdir -p "$dir.part"
  tar -xJf "$archive" -C "$dir.part"
  # The new build has to run at all before it counts as installed.
  "$dir.part/helium" --version
  rm -rf "$dir"
  mv "$dir.part" "$dir"
fi

mkdir -p "$HOME/.local/bin" "$state" "$(dirname "$desktop")"
install -m 755 "$here/helium-frame" "$launcher"
# Kept, so that switching and removing work after the repository copy is
# gone.
install -m 755 "$here/switch.sh" "$here/uninstall.sh" "$here/steam-shortcut.py" "$state/"
install -m 644 "$here/common.sh" "$here/LICENSE" "$state/"

if [[ $(version_of current) == "$id" ]]; then
  :
elif ! $switch; then
  echo "Not switched. To start this version: $state/switch.sh $id"
elif helium_running; then
  echo "Helium is running, so the launcher still starts $(version_of current)."
  echo "Close Helium, then run: $state/switch.sh $id"
else
  "$state/switch.sh" "$id"
fi

# Keep the current and the previous version and the one just installed,
# remove the rest unless it runs.
cur=$(version_of current) prev=$(version_of previous)
for old in "$root"/versions/*/; do
  old=$(basename "$old")
  [[ $old == "$cur" || $old == "$prev" || $old == "$id" ]] && continue
  if version_running "$old"; then
    echo "Keeping the old version $old, it runs."
  else
    echo "Removing the old version $old"
    rm -rf "${root:?}/versions/$old"
  fi
done

icon=$root/current/product_logo_256.png
cat > "$desktop" <<EOF
[Desktop Entry]
Type=Application
Name=Helium
GenericName=Web Browser
Comment=Helium with video decoding on the Frame's chip and WebXR through SteamVR
Exec=$launcher %U
Icon=$icon
Terminal=false
Categories=Network;WebBrowser;
StartupWMClass=helium
EOF

# HELIUM_FRAME_NO_STEAM=1 leaves the Steam library alone (the upkeep sets
# it, the entry starts the launcher, whose path never changes).
if [[ -z "${HELIUM_FRAME_NO_STEAM:-}" ]]; then
  if appid=$(python3 "$state/steam-shortcut.py" ensure "$steam_name" "$launcher" "$HOME" "$icon" "$state/steam-appid"); then
    echo "Steam library entry \"$steam_name\" ready (app id $appid)"
  else
    echo "Could not add the Steam library entry. In Desktop Mode, open Steam and use" >&2
    echo "Games > Add a Non-Steam Game to My Library, then pick Helium." >&2
  fi
fi

echo "Done. Start Helium from the Steam library, or run: helium-frame URL"
