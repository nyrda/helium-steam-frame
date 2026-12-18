# Shared by install.sh, switch.sh and uninstall.sh on the Steam Frame.
#
# The layout on the headset:
#
#   ~/helium-frame/versions/ID    one unpacked build each, ID is the Helium
#                                 release and the time of the build
#   ~/helium-frame/current        link to the version the launcher starts
#   ~/helium-frame/previous       link to the version before, for switch.sh --back
#   ~/.config/helium-frame        the profile, shared by all versions
#   ~/.local/bin/helium-frame     the launcher
#   ~/.local/share/helium-frame   switch.sh, uninstall.sh and what they need
#
# HELIUM_FRAME_HOME moves ~/helium-frame elsewhere.

root=${HELIUM_FRAME_HOME:-$HOME/helium-frame}
state=$HOME/.local/share/helium-frame
launcher=$HOME/.local/bin/helium-frame
desktop=$HOME/.local/share/applications/helium-frame.desktop
steam_name=Helium

# The process ids of Helium started from one of the versions.
helium_pids() {
  local p exe
  for p in /proc/[0-9]*; do
    exe=$(readlink "$p/exe" 2>/dev/null) || continue
    [[ $exe == "$root/versions/"* ]] && echo "${p#/proc/}"
  done
  return 0
}

helium_running() { [[ -n "$(helium_pids)" ]]; }

# Whether a process runs from versions/$1.
version_running() {
  local pid
  for pid in $(helium_pids); do
    [[ $(readlink "/proc/$pid/exe" 2>/dev/null) == "$root/versions/$1/"* ]] && return 0
  done
  return 1
}

# The version a link points to, or nothing.
version_of() {
  local target
  target=$(readlink "$root/$1" 2>/dev/null) || return 0
  basename "$target"
}

# Points the link $1 at versions/$2, replacing it in one step.
set_link() {
  ln -sfn "versions/$2" "$root/.$1.new"
  mv -T "$root/.$1.new" "$root/$1"
}
