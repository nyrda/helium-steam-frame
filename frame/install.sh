#!/bin/bash
# Run on the Steam Frame (Desktop Mode terminal or SSH), as the normal user:
#
#   frame/install.sh helium-frame-arm64.tar.xz [--no-switch]
#                    [--auto-update | --no-auto-update] [--update-url URL]
#
# Unpacks the build as a new version in ~/helium-frame/versions, beside the
# ones there already, and switches the launcher to it. Installs the
# `helium-frame` launcher in ~/.local/bin, a desktop menu entry and an entry
# "Helium" in the Steam library. Safe to run again.
#
# While Helium runs it does not switch: the launcher switches to the new
# version at Helium's next start. With --no-switch the new version waits
# until `~/.local/share/helium-frame/switch.sh ID`. It keeps the current and
# the previous version and removes older ones. It never starts the browser
# beyond `helium --version`, and it does not make Helium the default
# browser.
#
# Automatic updates: the first time it runs in a terminal it asks whether a
# daily timer (helium-frame-update.timer, a systemd user timer) should look
# for new versions and install them (update.sh). --auto-update and
# --no-auto-update answer the question beforehand or change the answer
# later. The update address comes from --update-url, else from the
# installation, else from update.conf beside this script.
#
# Adapted from frame/install.sh of chromium-webxr-steam-frame (BSD 3-Clause,
# see LICENSE in this directory).
set -euo pipefail

here=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=common.sh
. "$here/common.sh"

usage() {
  echo "usage: $0 helium-frame-arm64.tar.xz [--no-switch] [--auto-update | --no-auto-update] [--update-url URL]" >&2
  exit 2
}
archive='' switch=true auto='' update_url='' from_update=false
while (( $# )); do
  case $1 in
    --no-switch) switch=false ;;
    --auto-update) auto=yes ;;
    --no-auto-update) auto=no ;;
    --update-url) (( $# > 1 )) || usage; update_url=$2; shift ;;
    --update-url=*) update_url=${1#--update-url=} ;;
    # update.sh: no question, the answer given before stays.
    --from-update) from_update=true ;;
    -*) usage ;;
    *) archive=$1 ;;
  esac
  shift
done
[[ -n "$archive" && -f "$archive" ]] || usage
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
install -m 755 "$here/switch.sh" "$here/uninstall.sh" "$here/update.sh" "$here/steam-shortcut.py" "$state/"
install -m 644 "$here/common.sh" "$here/LICENSE" "$state/"
[[ ! -f "$here/release-key.pub" ]] || install -m 644 "$here/release-key.pub" "$state/"

if [[ $(version_of current) == "$id" ]]; then
  :
elif ! $switch; then
  echo "Not switched. To start this version: $state/switch.sh $id"
elif helium_running; then
  echo "$id" > "$state/pending"
  echo "Helium is running. It starts $id from its next start on."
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

# Automatic updates.
conf=$state/update.conf
units=$HOME/.config/systemd/user
service=helium-frame-update.service
timer=helium-frame-update.timer
conf_get() { sed -n "s/^$1=//p" "$2" 2>/dev/null || true; }
url=$update_url
[[ -n "$url" ]] || url=$(conf_get url "$conf")
[[ -n "$url" ]] || url=$(conf_get url "$here/update.conf")
before=$(conf_get auto "$conf")
if [[ -z "$auto" ]]; then
  if $from_update || [[ -n "$before" ]]; then
    auto=${before:-no}
  elif [[ -z "$url" || ! -f "$state/release-key.pub" ]]; then
    auto=no
  elif [[ -t 0 && -t 1 ]]; then
    read -r -p "Look for new versions of Helium once a day and install them? [Y/n] " answer
    case $answer in [nN]*) auto=no ;; *) auto=yes ;; esac
  else
    auto=no
  fi
fi
if [[ $auto == yes && ( -z "$url" || ! -f "$state/release-key.pub" ) ]]; then
  echo "No update address or release key, so no automatic updates." >&2
  auto=no
fi
printf 'url=%s\nauto=%s\n' "$url" "$auto" > "$conf"
if [[ $auto == yes ]]; then
  mkdir -p "$units"
  cat > "$units/$service" <<UNIT
[Unit]
Description=Look for a new version of Helium for the Steam Frame and install it
Wants=network-online.target
After=network-online.target

[Service]
Type=oneshot
Nice=10
IOSchedulingClass=idle
${HELIUM_FRAME_HOME:+Environment=HELIUM_FRAME_HOME=$HELIUM_FRAME_HOME}
ExecStart=$state/update.sh
UNIT
  cat > "$units/$timer" <<UNIT
[Unit]
Description=Look for a new version of Helium for the Steam Frame once a day

[Timer]
OnCalendar=daily
RandomizedDelaySec=1h
Persistent=true

[Install]
WantedBy=timers.target
UNIT
  systemctl --user daemon-reload
  if systemctl --user enable --now "$timer" > /dev/null 2>&1; then
    echo "Automatic updates on: $timer looks at $url once a day."
  else
    echo "Could not start $timer. Updates by hand: $state/update.sh" >&2
  fi
elif [[ -f "$units/$timer" ]]; then
  systemctl --user disable --now "$timer" > /dev/null 2>&1 || true
  rm -f "${units:?}/${timer:?}" "${units:?}/${service:?}"
  systemctl --user daemon-reload
  echo "Automatic updates off."
fi

echo "Done. Start Helium from the Steam library, or run: helium-frame URL"
