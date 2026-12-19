#!/bin/bash
# Run on the Steam Frame by the timer helium-frame-update.timer, which
# install.sh sets up when automatic updates are wanted, or by hand:
#
#   ~/.local/share/helium-frame/update.sh
#
# Looks for a newer build at the update address in update.conf (a GitHub
# release's latest/download address, or any web directory with the same
# files) and installs it beside the current one:
#
#   helium-frame.release       what the release holds: version id, file names
#                              and their SHA-256
#   helium-frame.release.sig   its signature (ssh-keygen -Y sign), checked
#                              against release-key.pub from the installation
#   helium-frame-arm64.tar.xz  the build
#   helium-frame-installer.tar.gz   frame/ of the same recipe
#
# Only the small manifest is fetched when nothing is new. A build whose files
# do not match the signed manifest is not installed. The new version is
# installed by the installer that comes with it. When Helium runs, the
# launcher switches to the new version at its next start, so a running
# browser is never touched. The Steam library entry is left as it is.
set -euo pipefail
# shellcheck source=common.sh
. "$(dirname "$(readlink -f "$0")")/common.sh"

conf=$state/update.conf
key=$state/release-key.pub
signer=helium-frame-release
log=$state/update-last.txt

exec 9> "$state/update.lock"
flock -n 9 || { echo "Another update runs."; exit 0; }

url=$(sed -n 's/^url=//p' "$conf" 2>/dev/null || true)
[[ -n "$url" ]] || { echo "No update address in $conf." >&2; exit 1; }
[[ -f "$key" ]] || { echo "No release key at $key." >&2; exit 1; }

say() { echo "$*"; echo "$*" >> "$log.new"; }
: > "$log.new"
finish() { say "$(date -Is) $1"; mv "$log.new" "$log"; exit "${2:-0}"; }

mkdir -p "$root"
tmp=$(mktemp -d "$root/.update.XXXXXX")
trap 'rm -rf "$tmp"' EXIT

fetch() { curl -fsSL --retry 3 --connect-timeout 20 -o "$tmp/$1" "$url/$1"; }

if ! fetch helium-frame.release || ! fetch helium-frame.release.sig; then
  finish "Could not fetch the release manifest from $url. Nothing changed." 1
fi
if ! ssh-keygen -Y verify -f <(printf '%s namespaces="%s" %s\n' "$signer" "$signer" "$(cat "$key")") \
     -I "$signer" -n "$signer" -s "$tmp/helium-frame.release.sig" \
     < "$tmp/helium-frame.release" > /dev/null 2>&1; then
  finish "The manifest at $url is not signed by the release key. Nothing changed." 1
fi

field() { sed -n "s/^$1: //p" "$tmp/helium-frame.release"; }
id=$(field id)
read -r archive archive_sum <<< "$(field archive)"
read -r installer installer_sum <<< "$(field installer)"
[[ $id =~ ^[0-9][0-9A-Za-z.]*-[0-9]{8}T[0-9]{4}Z$ ]] || finish "The manifest names no valid version id. Nothing changed." 1
[[ $archive == helium-frame-arm64.tar.xz && $installer == helium-frame-installer.tar.gz &&
   $archive_sum =~ ^[0-9a-f]{64}$ && $installer_sum =~ ^[0-9a-f]{64}$ ]] ||
  finish "The manifest lists unexpected files. Nothing changed." 1

# Newer than every installed version, or nothing to do.
newest=$(ls -1 "$root/versions" 2>/dev/null | grep -v '\.part$' | sort -V | tail -n 1 || true)
# A release that is installed is left as it is, also when it is not the
# current version: switch.sh --back is a choice the updater respects.
if [[ -d "$root/versions/$id" ]]; then
  pending=$(cat "$state/pending" 2>/dev/null || true)
  if [[ $pending == "$id" ]]; then finish "$id is installed and starts with Helium's next start."; fi
  if [[ $(version_of current) == "$id" ]]; then finish "Up to date: $id."; fi
  finish "The release has $id, which is installed already. Helium starts $(version_of current)."
fi
if [[ -n "$newest" && "$(printf '%s\n%s\n' "$newest" "$id" | sort -V | tail -n 1)" == "$newest" ]]; then
  finish "Up to date: the release has $id, installed is $newest."
fi
if [[ "$(cat "$state/update-failed" 2>/dev/null || true)" == "$id" ]]; then
  finish "$id failed to install before. Waiting for a newer release." 1
fi

# The build takes about 110 MB packed and 400 MB unpacked.
free_kb=$(df -Pk "$root" | awk 'NR == 2 {print $4}')
(( free_kb > 1024 * 1024 )) || finish "Less than 1 GB free in $root. $id not installed." 1

say "Fetching $id"
fetch "$installer" || finish "Could not fetch $installer. Nothing changed." 1
fetch "$archive" || finish "Could not fetch $archive. Nothing changed." 1
if ! (cd "$tmp" && printf '%s  %s\n%s  %s\n' "$archive_sum" "$archive" "$installer_sum" "$installer" |
      sha256sum --quiet -c -); then
  echo "$id" > "$state/update-failed"
  finish "The downloaded files do not match the signed manifest. $id not installed." 1
fi

mkdir "$tmp/installer"
tar -xzf "$tmp/$installer" -C "$tmp/installer"
if ! HELIUM_FRAME_NO_STEAM=1 bash "$tmp/installer/frame/install.sh" "$tmp/$archive" --from-update >> "$log.new" 2>&1; then
  echo "$id" > "$state/update-failed"
  finish "The installer of $id failed (see above). The installed versions are unchanged." 1
fi
rm -f "$state/update-failed"
if [[ $(version_of current) == "$id" ]]; then
  finish "Installed $id, Helium starts it now."
fi
finish "Installed $id, Helium switches to it at its next start."
