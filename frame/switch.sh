#!/bin/bash
# Run on the Steam Frame to choose which installed version of Helium the
# launcher starts. install.sh keeps a copy in ~/.local/share/helium-frame.
#
#   switch.sh            lists the versions, * marks the current one
#   switch.sh ID         switches to versions/ID
#   switch.sh --back     switches back to the version before
#   switch.sh --running  exits 0 and prints the process ids if Helium runs
#
# A switch is refused while Helium runs, close it first. The profile stays
# the same. A profile used by a newer Chromium than the one switched to may
# warn or lose settings that are new, so going back is meant for the
# version just before.
set -euo pipefail
# shellcheck source=common.sh
. "$(dirname "$(readlink -f "$0")")/common.sh"

usage() { echo "usage: $0 [ID | --back | --running]" >&2; exit 2; }
[[ $# -le 1 ]] || usage

list() {
  local cur prev dir id
  cur=$(version_of current)
  prev=$(version_of previous)
  [[ -d "$root/versions" ]] || { echo "nothing installed in $root"; return; }
  for dir in "$root"/versions/*/; do
    id=$(basename "$dir")
    [[ $id != *.part ]] || continue
    if [[ $id == "$cur" ]]; then printf '* %s\n' "$id"
    elif [[ $id == "$prev" ]]; then printf '  %s (previous)\n' "$id"
    else printf '  %s\n' "$id"; fi
  done
}

switch_to() {
  local id=$1 cur
  [[ -n "$id" && -x "$root/versions/$id/helium" ]] || { echo "No version $id in $root/versions." >&2; exit 1; }
  cur=$(version_of current)
  if [[ $id == "$cur" ]]; then echo "$id is current already."; return; fi
  if helium_running; then
    echo "Helium is running (pid $(helium_pids | tr '\n' ' ')). Close it and switch again." >&2
    exit 3
  fi
  [[ -z "$cur" ]] || set_link previous "$cur"
  set_link current "$id"
  echo "Helium now starts $id${cur:+ (before: $cur)}."
}

case "${1:-}" in
  '') list ;;
  --running) helium_pids | grep . ;;
  --back)
    prev=$(version_of previous)
    [[ -n "$prev" ]] || { echo "There is no previous version." >&2; exit 1; }
    switch_to "$prev" ;;
  -*) usage ;;
  *) switch_to "$1" ;;
esac
