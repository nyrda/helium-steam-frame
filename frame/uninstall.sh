#!/bin/bash
# Run on the Steam Frame to remove what frame/install.sh added: all versions
# in ~/helium-frame, the launcher, the menu entry, the update timer and the
# Steam library entry. The profile (~/.config/helium-frame: settings, cookies, history,
# extensions) is kept unless --remove-profile is given. Refused while Helium
# runs.
#
# install.sh keeps a copy of this script in ~/.local/share/helium-frame, so
# it works after the repository copy is gone. Adapted from frame/uninstall.sh
# of chromium-webxr-steam-frame (BSD 3-Clause, see LICENSE in this
# directory).
set -euo pipefail
# shellcheck source=common.sh
. "$(dirname "$(readlink -f "$0")")/common.sh"

remove_profile=false
case "$*" in
  '') ;;
  --remove-profile) remove_profile=true ;;
  *) echo "usage: $0 [--remove-profile]" >&2; exit 2 ;;
esac

if helium_running; then
  echo "Helium is running (pid $(helium_pids | tr '\n' ' ')). Close it first." >&2
  exit 3
fi

# HELIUM_FRAME_NO_STEAM=1 leaves the Steam library alone.
if [[ -z "${HELIUM_FRAME_NO_STEAM:-}" ]]; then
  python3 "$state/steam-shortcut.py" remove "$steam_name" "$state/steam-appid" ||
    echo "Could not remove the Steam library entry, delete \"$steam_name\" from the library by hand." >&2
fi
units=$HOME/.config/systemd/user
if [[ -f "$units/helium-frame-update.timer" ]]; then
  systemctl --user disable --now helium-frame-update.timer > /dev/null 2>&1 || true
  rm -f "${units:?}/helium-frame-update.timer" "${units:?}/helium-frame-update.service"
  systemctl --user daemon-reload
fi
rm -rf "${root:?}" "${state:?}"
rm -f "$launcher" "$desktop"
if $remove_profile; then
  rm -rf "$HOME/.config/helium-frame"
  echo "Helium and its profile removed."
else
  echo "Helium removed. The profile is still in ~/.config/helium-frame."
fi
