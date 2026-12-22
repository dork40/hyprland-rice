#!/usr/bin/env bash
# tests/test-install.sh: install.sh in throwaway home folders, as on a distro it doesn't know, so it installs
# no packages and never uses sudo. Checks that nobody's own config is lost. The full install is tested in tests/vm.
set -euo pipefail
repo=$(cd "$(dirname "$0")/.." && pwd)
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
fail() { echo "FAIL: $*" >&2; bad=1; }
bad=0
# the installer and the Wardrobe must not reach a running desktop
mkdir "$work/bin"
for c in hyprctl pkill dunstctl notify-send awww sleep sudo; do printf '#!/bin/sh\nexit 0\n' >"$work/bin/$c"; done
printf '#!/bin/sh\necho "layer: waybar"\n' >"$work/bin/hyprctl"
chmod +x "$work"/bin/*
export PATH="$work/bin:$PATH" RICE_NO_UPDATE=1 RICE_DISTRO=unknown RICE_EDITION=laptop RICE_GPU=other
unset XDG_CONFIG_HOME

newhome() { export HOME="$work/$1"; mkdir -p "$HOME/.config"; }
install() {   # exits 1 where Hyprland is missing, after everything else is done; anything earlier is a real failure
    local rc=0; bash "$repo/install.sh" "$@" </dev/null >"$HOME/log" 2>&1 || rc=$?
    ((rc == 0)) || grep -q 'Not finished:' "$HOME/log" || { fail "$1 install.sh stopped early: $(tail -n 3 "$HOME/log")"; return 0; }
}
# everything in a config folder: type, link target and contents
state() { (cd "$1" && find . \( -type f -exec sha256sum {} + \) -o \( -type l -printf '%p -> %l\n' \) | sort); }

# 1. a new user, twice
newhome new
install --yes
[[ -f $HOME/.config/hypr/hyprland.lua && -f $HOME/.config/hypr/rice.lua && -f $HOME/.config/dunst/dunstrc ]] || fail "configs missing"
grep -q "I don't know this distro" "$HOME/log" || fail "no message about the unknown distro"
state "$HOME/.config" >"$work/once"
rm -rf "$HOME"/.config-rice-backup-*; install --yes
state "$HOME/.config" | diff "$work/once" - || fail "a second run changed the result"
echo "checked: new user, second run"

# 2. own configs come back exactly with --restore, also after a second install
newhome own
mkdir -p "$HOME"/.config/{hypr,dunst,kitty}
echo mine >"$HOME/.config/hypr/hyprland.conf"; echo mine >"$HOME/.config/dunst/dunstrc"; echo mine >"$HOME/.config/kitty/kitty.conf"
state "$HOME/.config" >"$work/before"
install --yes; /usr/bin/sleep 1; install --yes
bash "$repo/install.sh" --restore >/dev/null || fail "--restore"
state "$HOME/.config" | diff "$work/before" - || fail "own configs are not back after --restore"
echo "checked: own configs, restore"

# 3. configs linked in from a dotfiles folder: single files, a folder, a folder inside a folder, a broken link
newhome links
mkdir -p "$HOME"/dots/{hypr/scripts,waybar,dunst} "$HOME"/.config/{kitty,waybar}
for f in starship.toml kitty.conf waybar/style.css dunst/dunstrc hypr/hyprland.lua hypr/mine.lua hypr/scripts/osd.sh; do echo mine >"$HOME/dots/$f"; done
ln -s ../dots/starship.toml "$HOME/.config/starship.toml"
ln -s ../../dots/kitty.conf "$HOME/.config/kitty/kitty.conf"
ln -s "$HOME/dots/waybar/style.css" "$HOME/.config/waybar/style.css"
ln -s ../dots/dunst "$HOME/.config/dunst"
ln -s ../dots/hypr "$HOME/.config/hypr"
ln -s nowhere "$HOME/.config/wofi"
state "$HOME/dots" >"$work/dots"; state "$HOME/.config" >"$work/before"
install --yes
state "$HOME/dots" | diff "$work/dots" - || fail "the dotfiles folder was changed"
cmp -s "$repo/config/hypr/hyprland.lua" "$HOME/.config/hypr/hyprland.lua" || fail "the rice's hyprland.lua is not in place"
[[ -f $HOME/.config/wofi/style.css ]] || fail "wofi (a broken link before) is not in place"
[[ $(cat "$HOME/.config/hypr/mine.lua" 2>/dev/null) == mine ]] || fail "own extra file in the linked folder is gone from ~/.config"
bash "$repo/install.sh" --restore >/dev/null || fail "--restore with links"
state "$HOME/.config" | diff "$work/before" - || fail "the links are not back after --restore"
state "$HOME/dots" | diff "$work/dots" - || fail "--restore changed the dotfiles folder"
echo "checked: linked configs"

# 4. RICE_DISTRO=debian set by hand gives the same as detecting it. apt is a stand-in with an old Hyprland:
#    nothing is downloaded or installed.
mkdir "$work/apt"
printf '#!/bin/sh\necho "$*" >>"$HOME/sudo.log"\n' >"$work/apt/sudo"
printf '#!/bin/sh\n[ "$1" = policy ] && printf "hyprland:\\n  Candidate: 0.41.2+ds-1\\n"\nexit 0\n' >"$work/apt/apt-cache"
for c in curl fc-list dpkg-query add-apt-repository; do printf '#!/bin/sh\nexit 1\n' >"$work/apt/$c"; done
chmod +x "$work"/apt/*
newhome debian
PATH="$work/apt:$PATH" RICE_DISTRO=debian install --yes
if grep -q "unbound variable" "$HOME/log"; then fail "RICE_DISTRO=debian: $(grep -m 1 "unbound variable" "$HOME/log")"; fi
grep -q "Installing: hyprland" "$HOME/log" || fail "RICE_DISTRO=debian did not get to the packages"
ppa=0; if grep -q "add-apt-repository -y ppa:cppiber/hyprland" "$HOME/sudo.log"; then ppa=1; fi
ubuntu=0; if grep -Eq '^ID(_LIKE)?=.*ubuntu' /etc/os-release; then ubuntu=1; fi
((ppa == ubuntu)) || fail "RICE_DISTRO=debian: Hyprland PPA added: $ppa, this is Ubuntu: $ubuntu"
echo "checked: RICE_DISTRO=debian"

# 5. no terminal to ask on: detected choices are used, and max-performance mode stays off (nobody said yes)
newhome noterminal
(unset RICE_GPU; RICE_EDITION=pc setsid -w bash "$repo/install.sh" --yes </dev/null >"$HOME/log" 2>&1) || true
grep -q "Installing the pc edition" "$HOME/log" || fail "without a terminal: $(tail -n 1 "$HOME/log")"
if grep -q "max-performance service" "$HOME/log"; then fail "max-performance mode was turned on without asking"; fi
echo "checked: no terminal"

((bad)) && exit 1
echo "ok"
