#!/usr/bin/env bash
# Installs this Hyprland rice: every dependency, the configs, scripts, wallpapers and the Wardrobe style switcher.
# Works on Arch (and Arch-based), Fedora and Ubuntu/Debian. You get the whole rice.
#   ./install.sh    asks which edition (laptop / PC) and which graphics card (NVIDIA / AMD / Intel), then installs everything
#   ./install.sh --restore    puts back the configs you had before the rice (they are saved, never deleted)
#   ./install.sh --yes        don't ask before adding the Hyprland COPR (Fedora) / PPA (Ubuntu): for unattended installs
# For scripted installs: RICE_EDITION=laptop|pc  RICE_GPU=nvidia|amd|intel|hybrid-amd|hybrid-intel|other  RICE_MAXPERF=0|1
set -euo pipefail


HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
CFG=${XDG_CONFIG_HOME:-$HOME/.config}
BACKUP=$HOME/.config-rice-backup-$(date +%Y%m%d-%H%M%S)
ORIGINAL=$HOME/.config-rice-original   # your configs from BEFORE the first install; later runs never touch it
ASSUME_YES=${RICE_YES:-0}
for a in "$@"; do
    case $a in
        -h|--help) sed -n '2,7p' "$0"; exit 0 ;;
        --restore)
            [[ -x $ORIGINAL/restore.sh ]] || { echo "No saved configs found in $ORIGINAL (nothing was replaced)."; exit 1; }
            exec "$ORIGINAL/restore.sh" ;;
        -y|--yes) ASSUME_YES=1 ;;
        *) echo "unknown option: $a (just run ./install.sh)"; exit 1 ;;
    esac
done
# Make sure this copy is the latest: if it is a git clone with no local edits, pull and restart with the new installer.
# (Set RICE_NO_UPDATE=1 to skip.)
if [[ -d $HERE/.git && -z ${RICE_UPDATED:-} && -z ${RICE_NO_UPDATE:-} ]] && command -v git >/dev/null; then
    if git -C "$HERE" diff --quiet && git -C "$HERE" diff --cached --quiet; then
        before=$(git -C "$HERE" rev-parse HEAD)
        git -C "$HERE" pull --ff-only -q 2>/dev/null || true
        if [[ $(git -C "$HERE" rev-parse HEAD) != "$before" ]]; then
            echo "Updated the installer to the latest version, restarting it..."
            RICE_UPDATED=1 exec bash "$HERE/install.sh" "$@"
        fi
    fi
fi
say() { printf '\n\033[1;35m==>\033[0m \033[1m%s\033[0m\n' "$*"; }

# ---- distro ---------------------------------------------------------------
# RICE_DISTRO=arch|fedora|debian forces it. Otherwise read /etc/os-release.
ids=" $(. /etc/os-release 2>/dev/null; echo "${ID:-} ${ID_LIKE:-}") "   # (also used below, to tell Ubuntu from Debian)
if [[ -n ${RICE_DISTRO:-} ]]; then DISTRO=$RICE_DISTRO; else
    case $ids in
        *" arch "*) DISTRO=arch ;;
        *" fedora "*) DISTRO=fedora ;;
        *" ubuntu "*|*" debian "*) DISTRO=debian ;;
        *) DISTRO=unknown ;;
    esac
fi


# ---- your choices: edition and graphics card --------------------------------------------
gpus=${RICE_LSPCI:-$(lspci -nn 2>/dev/null | grep -Ei 'vga|3d|display' || true)}
det_nv=0; det_amd=0; det_intel=0
grep -qi nvidia <<<"$gpus" && det_nv=1
grep -Eqi '\b(amd|ati)\b' <<<"$gpus" && det_amd=1
grep -qi intel <<<"$gpus" && det_intel=1
if   ((det_nv && det_amd));   then det_gpu=hybrid-amd
elif ((det_nv && det_intel)); then det_gpu=hybrid-intel
elif ((det_nv));              then det_gpu=nvidia
elif ((det_amd));             then det_gpu=amd
elif ((det_intel));           then det_gpu=intel
else det_gpu=other; fi
if ls /sys/class/power_supply/BAT* >/dev/null 2>&1; then det_edition=laptop; else det_edition=pc; fi

# Can we ask? (/dev/tty can look readable and writable while there is no terminal behind it: only opening it tells)
can_ask() { { : </dev/tty >/dev/tty; } 2>/dev/null; }
CHOICE=""
choose() {  # choose "Question" default key1 "Label 1" key2 "Label 2" ...   -> sets CHOICE
    local q=$1 def=$2; shift 2
    local keys=() labels=() i n
    while (($#)); do keys+=("$1"); labels+=("$2"); shift 2; done
    CHOICE=$def
    can_ask || return 0      # no keyboard (scripted install): use the detected default
    { echo; printf '\033[1m%s\033[0m\n' "$q"
      for i in "${!keys[@]}"; do
          printf '  %d) %s%s\n' $((i + 1)) "${labels[i]}" "$([[ ${keys[i]} == "$def" ]] && echo '   (suggested)')"
      done; } >/dev/tty
    read -r -p "Type a number and press Enter (just Enter = the suggested choice): " n </dev/tty || return 0
    if [[ $n =~ ^[0-9]+$ ]] && ((n >= 1 && n <= ${#keys[@]})); then CHOICE=${keys[n - 1]}; fi
}

EDITION=${RICE_EDITION:-}
if [[ $EDITION != laptop && $EDITION != pc ]]; then
    choose "Which computer is this?" "$det_edition" \
        laptop "Laptop   (battery, brightness keys, low-battery warnings)" \
        pc     "PC / desktop   (optional max-performance mode)"
    EDITION=$CHOICE
fi
GPU=${RICE_GPU:-}
case $GPU in nvidia|amd|intel|hybrid-amd|hybrid-intel|other) ;; *)
    choose "Which graphics card do you have?" "$det_gpu" \
        nvidia       "NVIDIA" \
        amd          "AMD" \
        intel        "Intel" \
        hybrid-amd   "NVIDIA + AMD   (hybrid laptop)" \
        hybrid-intel "NVIDIA + Intel   (hybrid laptop)" \
        other        "Something else / virtual machine   (skip graphics drivers)"
    GPU=$CHOICE ;;
esac
MAXPERF=0
if [[ $EDITION == pc ]]; then
    MAXPERF=${RICE_MAXPERF:-}
    if [[ $MAXPERF != 0 && $MAXPERF != 1 ]] && ! can_ask; then MAXPERF=0   # only ever on when somebody said yes
    elif [[ $MAXPERF != 0 && $MAXPERF != 1 ]]; then
        choose "Turn on max-performance mode? (CPU/GPU at full speed, fans at 100%, starts at every boot; loud)" yes \
            yes "Yes" no "No"
        [[ $CHOICE == yes ]] && MAXPERF=1 || MAXPERF=0
    fi
fi
HAS_NVIDIA=0; HAS_OTHER=0
case $GPU in
    nvidia) HAS_NVIDIA=1 ;;
    hybrid-amd|hybrid-intel) HAS_NVIDIA=1; HAS_OTHER=1 ;;
    amd|intel) HAS_OTHER=1 ;;
esac
say "Installing the $EDITION edition, graphics: $GPU"

# Ask for the password once up front and keep it alive in the background (long installs never stall on a prompt)
if [[ $DISTRO != unknown ]] && command -v sudo >/dev/null; then
    sudo -v && { while kill -0 $$ 2>/dev/null; do sudo -n true 2>/dev/null; sleep 40; done >/dev/null 2>&1 & }
fi

# Immutable Fedora (Bazzite, Silverblue, Kinoite, Aurora): dnf is blocked, packages are layered with rpm-ostree
ATOMIC=0
[[ $DISTRO == fedora && ( -e /run/ostree-booted || -n ${RICE_ATOMIC:-} ) ]] && ATOMIC=1

# ---- package lists: only what the rice itself uses --------------------------------
case $DISTRO in
arch)
    PKGS=(hyprland waybar wofi dunst kitty swayosd hypridle hyprpaper wlogout starship ttf-jetbrains-mono-nerd
          matugen swappy libcanberra sound-theme-freedesktop plocate
          python python-gobject gtk4 gtk4-layer-shell ffmpeg curl libnotify xdg-desktop-portal-hyprland thunar sddm
          cliphist wl-clipboard grim slurp hyprpicker wf-recorder playerctl tesseract tesseract-data-eng btop udiskie
          network-manager-applet blueman polkit-kde-agent pavucontrol papirus-icon-theme breeze awww rofimoji)
    AUR=()   # anything missing from the repos (wlogout, for example) is tried in the AUR automatically
    NVIDIA=(nvidia-open-dkms nvidia-utils lib32-nvidia-utils nvidia-settings libva-nvidia-driver egl-wayland linux-headers) ;;
fedora)
    PKGS=(hyprland waybar wofi dunst kitty swayosd hypridle hyprpaper wlogout python3 python3-gobject gtk4
          gtk4-layer-shell ffmpeg-free curl libnotify xdg-desktop-portal-hyprland Thunar sddm fontconfig xz
          cliphist wl-clipboard grim slurp hyprpicker wf-recorder playerctl tesseract tesseract-langpack-eng btop udiskie
          network-manager-applet blueman polkit-kde pavucontrol papirus-icon-theme breeze-cursor-theme rofimoji swww)
    AUR=()
    NVIDIA=(akmod-nvidia xorg-x11-drv-nvidia-cuda libva-nvidia-driver egl-wayland) ;;
debian)
    PKGS=(hyprland waybar wofi dunst kitty swayosd hypridle hyprpaper wlogout python3 python3-gi gir1.2-gtk-4.0
          gir1.2-gtk4layershell-1.0 libgtk4-layer-shell0 ffmpeg curl libnotify-bin xdg-desktop-portal-hyprland thunar sddm
          fontconfig xz-utils cliphist wl-clipboard grim slurp hyprpicker wf-recorder playerctl tesseract-ocr
          tesseract-ocr-eng btop udiskie network-manager-gnome blueman polkit-kde-agent-1 pavucontrol
          papirus-icon-theme breeze-cursor-theme rofimoji awww)
    AUR=()
    NVIDIA=() ;;   # Ubuntu/Debian: `ubuntu-drivers install` / nvidia-driver handled below
*)  PKGS=(); AUR=(); NVIDIA=() ;;
esac
[[ $EDITION == laptop ]] && PKGS+=(brightnessctl)
# graphics user-space (Vulkan/video acceleration); NVIDIA's own driver is handled in its own step below
if ((ATOMIC)); then :   # immutable images already include their graphics stack
else
    case $DISTRO:$GPU in
        arch:amd|arch:hybrid-amd)       PKGS+=(mesa vulkan-radeon) ;;
        arch:intel|arch:hybrid-intel)   PKGS+=(mesa vulkan-intel intel-media-driver) ;;
        fedora:amd|fedora:hybrid-amd|fedora:intel|fedora:hybrid-intel) PKGS+=(mesa-dri-drivers mesa-vulkan-drivers) ;;
        debian:amd|debian:hybrid-amd)   PKGS+=(mesa-vulkan-drivers libgl1-mesa-dri) ;;
        debian:intel|debian:hybrid-intel) PKGS+=(mesa-vulkan-drivers libgl1-mesa-dri intel-media-va-driver) ;;
    esac
fi

# Fedora: which Hyprland COPR has packages for this Fedora version? (COPRs drop old Fedora versions, so try a few)
COPR=""; FEDORA_VER=""
pick_copr() {
    FEDORA_VER=${RICE_FEDORA_VER:-$(. /etc/os-release; echo "${VERSION_ID:-$(rpm -E %fedora 2>/dev/null)}")}
    local c o p
    for c in sdegler/hyprland pm4rcin/Hyprland solopasha/hyprland; do   # sdegler = the maintained fork of solopasha's (stopped)
        o=${c%/*}; p=${c#*/}
        if curl -fsI -o /dev/null "https://copr.fedorainfracloud.org/coprs/$o/$p/repo/fedora-$FEDORA_VER/$o-$p-fedora-$FEDORA_VER.repo"; then
            COPR=$c; return 0
        fi
    done
    return 1
}

MISSING=(); SKIPPED=()
# package -> the command it provides, so a hand-built or differently packaged tool also counts as "already there"
declare -A CMD_OF=([hyprland]=Hyprland [waybar]=waybar [wofi]=wofi [dunst]=dunst [kitty]=kitty [swayosd]=swayosd-server
    [hypridle]=hypridle [hyprpaper]=hyprpaper [wlogout]=wlogout [starship]=starship [thunar]=thunar [Thunar]=thunar [cliphist]=cliphist
    [wl-clipboard]=wl-copy [grim]=grim [slurp]=slurp [hyprpicker]=hyprpicker [wf-recorder]=wf-recorder [playerctl]=playerctl
    [btop]=btop [udiskie]=udiskie [network-manager-applet]=nm-applet [network-manager-gnome]=nm-applet [blueman]=blueman-manager
    [pavucontrol]=pavucontrol [rofimoji]=rofimoji [awww]=awww [swww]=swww [sddm]=sddm [brightnessctl]=brightnessctl [tesseract]=tesseract
    [tesseract-ocr]=tesseract [curl]=curl [ffmpeg]=ffmpeg [ffmpeg-free]=ffmpeg)
# One query per distro for everything we need to know (was one slow query per package)
declare -A INST AVAIL
load_state() {
    local n names; names=$(printf '%s\n' "${PKGS[@]}" "${AUR[@]}")
    # (only the ~45 names we care about are kept: the package lists have tens of thousands of entries)
    case $DISTRO in
        arch)
            while read -r n; do INST[$n]=1; done < <(pacman -Qq 2>/dev/null | grep -Fx -f <(echo "$names"))
            while read -r n; do AVAIL[$n]=1; done < <(pacman -Slq 2>/dev/null | grep -Fx -f <(echo "$names")) ;;
        fedora)
            while read -r n; do INST[$n]=1; done < <(rpm -qa --qf '%{NAME}\n' 2>/dev/null | grep -Fx -f <(echo "$names"))
            if ((! ATOMIC)); then   # rpm-ostree can't be queried: layering reports what is missing
                while read -r n; do AVAIL[$n]=1; done < <(dnf -q repoquery --available --qf '%{name}\n' "${PKGS[@]}" 2>/dev/null)
            fi ;;
        debian)
            while read -r n; do INST[$n]=1; done < <(dpkg-query -W -f='${db:Status-Abbrev} ${Package}\n' 2>/dev/null | awk '$1=="ii"{print $2}' | grep -Fx -f <(echo "$names"))
            while read -r n; do AVAIL[$n]=1; done < <(apt-cache policy "${PKGS[@]}" 2>/dev/null | awk '/^[^ ]/{p=$1; sub(":$","",p)} /Candidate:/{if($2!="(none)")print p}') ;;
    esac
}
installed_pkg() { [[ -n ${INST[$1]:-} ]]; }
have() { installed_pkg "$1" || { [[ -n ${CMD_OF[$1]:-} ]] && command -v "${CMD_OF[$1]}" >/dev/null 2>&1; }; }
has_pkg() { ((ATOMIC)) && return 0; [[ -n ${AVAIL[$1]:-} ]]; }   # atomic: pkg_install reports what failed
# Immutable Fedora: Bazzite ships its own (Terra) Xwayland, which conflicts with the one Hyprland's package asks for.
XWL_TRIED=0; XWL_PENDING=0; XWL_MODE=""; DEFERRED=(); HYPR_ERR=""
# Bazzite ships Terra's Xwayland, which blocks Hyprland's package. Half-finished earlier attempts leave "inactive" state behind that
# keeps the solver failing, so: clear this machine's layered packages/overrides (keeping any that are not ours), then do the swap and
# ALL the installs in one transaction, which needs a single reboot.
clean_slate_swap() {
    local cur=$1 tmp attempt p seen=" " args=() other=()
    tmp=$(mktemp)
    while read -r p; do [[ -n $p ]] && other+=("$p"); done < <(rpm-ostree status --json 2>/dev/null | python3 -c "
import json,sys
try:
    d=json.load(sys.stdin); b=[x for x in d['deployments'] if x.get('booted')]
    print('\n'.join(b[0].get('requested-packages',[]) if b else []))
except Exception: pass" 2>/dev/null)
    for attempt in 1 2 3 4; do
        args=(); seen=" "
        for p in "${PKGS[@]}" "${other[@]}" xorg-x11-server-Xwayland; do
            [[ $p == sddm || $seen == *" $p "* ]] && continue
            printf '%s\n' "${MISSING[@]:-}" | grep -qx "$p" && continue
            seen+="$p "; args+=(--install "$p")
        done
        rpmostree_wait
        if ((attempt == 1)); then echo "  Clearing the earlier half-finished package changes..."; sudo rpm-ostree reset || true; fi
        set +e; sudo rpm-ostree override remove "$cur" "${args[@]}" 2>&1 | tee "$tmp"; local rc=${PIPESTATUS[0]}; set -e
        ((rc == 0)) && { rm -f "$tmp"; return 0; }
        local nf; nf=$(sed -n 's/.*Packages not found: //p' "$tmp" | head -1); nf=${nf//,/ }   # rpm-ostree separates them with ", "
        [[ -z $nf ]] && break
        echo "  Not in your Fedora's repos, skipping: $nf"
        for p in $nf; do MISSING+=("$p"); done
    done
    HYPR_ERR=$(grep -iE 'error|problem|conflict|requires|not found|nothing provides' "$tmp" | head -6)
    # leave the machine as it was before: put the packages back, without Hyprland
    echo "  That didn't work. Restoring the packages without Hyprland..."
    rpmostree_wait
    local back=(); for p in "${PKGS[@]}" "${other[@]}"; do [[ $p == hyprland || $p == sddm ]] && continue; back+=("$p"); done
    sudo rpm-ostree install --idempotent --allow-inactive "${back[@]}" >/dev/null 2>&1 || true
    rm -f "$tmp"; return 1
}
fix_xwayland() {
    ((XWL_TRIED)) && return 1; XWL_TRIED=1
    local cur; cur=$(rpm -qa 2>/dev/null | grep -i 'xorg-x11-server-Xwayland' | grep -vi '^xorg-x11-server-Xwayland-[0-9]' | head -1)
    [[ -z $cur ]] && return 1
    cur=${cur%%-[0-9]*}
    if [[ $cur == terra-* ]]; then
        local url; url=$(terra_xwayland_rpm 2>/dev/null) || url=""
        if [[ -z $url ]]; then
            XWL_MODE=blocked
            HYPR_ERR="Bazzite's own Xwayland ($cur) lacks a name Hyprland's package needs, and I could not find Terra's previous build to switch to."
            return 1
        fi
        echo "  Bazzite's Xwayland ($cur) is a newer build that doesn't advertise a name Hyprland's package asks for."
        echo "  I will switch it to Terra's previous build of the SAME package (from the same repo). Nothing else changes."
        echo "  It takes effect at the next reboot. If anything looks wrong afterwards: rpm-ostree rollback"
        local ans=y
        if [[ -r /dev/tty ]]; then read -r -p "  Continue? [Y/n] " ans </dev/tty || ans=y; fi
        [[ $ans =~ ^[Nn] ]] && return 1
        rpmostree_wait
        if sudo rpm-ostree override replace "$url" --install hyprland --install xdg-desktop-portal-hyprland; then XWL_MODE=combined; return 0; fi
        echo "  Doing it in two steps instead (Hyprland installs on the next run, after a reboot)..."
        rpmostree_wait
        if sudo rpm-ostree override replace "$url"; then XWL_MODE=swap; return 0; fi
        XWL_MODE=blocked
        HYPR_ERR="Switching Terra's Xwayland to its previous build failed (see the error above)."
        return 1
    fi
    echo "  This system ships its own Xwayland ($cur), which blocks Hyprland's package."
    echo "  I will swap it for Fedora's Xwayland (older version, fine for Hyprland) and install everything in one step."
    echo "  It takes effect at the next reboot. Your current system stays bootable: if anything looks wrong, pick the previous"
    echo "  entry in the boot menu or run: rpm-ostree rollback"
    local ans=y
    if [[ -r /dev/tty ]]; then read -r -p "  Continue? [Y/n] " ans </dev/tty || ans=y; fi
    [[ $ans =~ ^[Nn] ]] && return 1
    if clean_slate_swap "$cur"; then XWL_MODE=combined; return 0; fi
    return 1
}
# Bazzite's Xwayland comes from the Terra repo. Its newest build does not advertise the name "xorg-x11-server-Xwayland(x86-64)" that
# Hyprland's package requires, but Terra's previous build does. Find that build's download URL (same package, same repo).
terra_xwayland_rpm() {
    local base="https://repos.fyralabs.com/terra${FEDORA_VER}-extras" prim
    prim=$(curl -fsSL --max-time 30 "$base/repodata/repomd.xml" 2>/dev/null | sed -n 's/.*href="\(repodata\/[^"]*primary.xml.zst\)".*/\1/p' | head -1)
    [[ -n $prim ]] || return 1
    curl -fsSL --max-time 120 "$base/$prim" 2>/dev/null | python3 -c '
import re, subprocess, sys
raw = sys.stdin.buffer.read()
try:
    from compression import zstd
    x = zstd.decompress(raw).decode()
except Exception:
    x = subprocess.run(["zstd", "-dc"], input=raw, capture_output=True).stdout.decode()
base = sys.argv[1]
best = None
for m in re.finditer(r"<package type=\"rpm\">.*?</package>", x, re.S):
    b = m.group(0)
    if "<name>terra-xorg-x11-server-Xwayland</name>" not in b or "<arch>x86_64</arch>" not in b: continue
    if not re.search(r"<rpm:entry name=.xorg-x11-server-Xwayland[(]x86-64[)]", b): continue   # only builds that advertise the exact name Hyprland needs
    v = re.search(r"ver=\"([^\"]+)\"", b).group(1)
    key = tuple(int(n) if n.isdigit() else 0 for n in re.split(r"[.]", v))
    loc = re.search(r"<location href=\"([^\"]+)\"", b).group(1)
    if best is None or key > best[0]: best = (key, loc)
if best: print(base + "/" + best[1])
' "$base"
}
# rpm-ostree runs one job at a time. If one is already running (maybe an earlier run of this installer), offer to cancel it.
rpmostree_wait() {
    rpm-ostree status 2>/dev/null | grep -qiE '^ *(State: busy|Transaction:)' || return 0
    local ans=y
    echo "  Another rpm-ostree job is already running (maybe an earlier run of this installer)."
    [[ -r /dev/tty ]] && { read -r -p "  Cancel it and continue? [Y/n] " ans </dev/tty || ans=y; }
    if [[ $ans =~ ^[Nn] ]]; then echo "  OK. Let it finish (or run: sudo rpm-ostree cancel), then run ./install.sh again."; exit 1; fi
    sudo rpm-ostree cancel || true
    sleep 2
}
# Is the Xwayland swap already staged (terra's still installed, but its removal is queued for the next boot)?
swap_pending() {
    rpm -qa 2>/dev/null | grep -qi '^terra-xorg-x11-server-Xwayland' || return 1
    rpm-ostree status -v 2>/dev/null | grep -qi 'terra-xorg-x11-server-Xwayland'
}
# Layer packages with rpm-ostree: drop the ones Fedora doesn't have, then fall back to one at a time for conflicts.
atomic_install() {
    local list=("$@") tmp rc nf p keep attempt
    tmp=$(mktemp)
    for attempt in 1 2 3 4; do
        rpmostree_wait
        set +e; sudo rpm-ostree install --idempotent --allow-inactive "${list[@]}" 2>&1 | tee "$tmp"; rc=${PIPESTATUS[0]}; set -e
        ((rc == 0)) && { rm -f "$tmp"; return 0; }
        nf=$(sed -n 's/.*Packages not found: //p' "$tmp" | head -1); nf=${nf//,/ }
        if [[ -z $nf ]]; then
            if { grep -qi 'xwayland' "$tmp" || { printf '%s\n' "${list[@]}" | grep -qx hyprland && rpm -qa 2>/dev/null | grep -qi '^terra-xorg-x11-server-Xwayland'; }; } && fix_xwayland; then
                XWL_PENDING=1
                keep=()   # Hyprland is either queued together with the swap (combined) or waits for the reboot (swap); install the rest now
                for p in "${list[@]}"; do
                    case $p in
                        hyprland|xdg-desktop-portal-hyprland) [[ $XWL_MODE == combined ]] || DEFERRED+=("$p") ;;
                        *) keep+=("$p") ;;
                    esac
                done
                list=("${keep[@]}"); ((${#list[@]})) || { rm -f "$tmp"; return 0; }
                continue
            fi
            if [[ $XWL_MODE == blocked ]]; then
                keep=(); for p in "${list[@]}"; do [[ $p == hyprland || $p == xdg-desktop-portal-hyprland ]] && continue; keep+=("$p"); done
                MISSING+=(hyprland); list=("${keep[@]}"); ((${#list[@]})) || { rm -f "$tmp"; return 0; }
                continue
            fi
            break
        fi
        echo "  Not in your Fedora's repos, skipping: $nf"
        keep=()
        for p in "${list[@]}"; do
            if [[ " $nf " == *" $p "* ]]; then MISSING+=("$p"); else keep+=("$p"); fi
        done
        list=("${keep[@]}")
        ((${#list[@]})) || { rm -f "$tmp"; return 0; }
    done
    echo "  Some packages conflict with this system, retrying in small groups..."
    local i g size=6
    for ((i = 0; i < ${#list[@]}; i += size)); do
        g=("${list[@]:i:size}")
        rpmostree_wait
        if sudo rpm-ostree install --idempotent --allow-inactive "${g[@]}" 2>&1 | tee "$tmp"; [[ ${PIPESTATUS[0]} -eq 0 ]]; then continue; fi
        for p in "${g[@]}"; do   # only the failing group is split up
            rpmostree_wait
            if sudo rpm-ostree install --idempotent --allow-inactive "$p" 2>&1 | tee "$tmp"; [[ ${PIPESTATUS[0]} -eq 0 ]]; then continue; fi
            [[ $p == hyprland ]] && HYPR_ERR=$(grep -iE 'error|problem|conflict|requires|not found|nothing provides' "$tmp" | head -6)
            MISSING+=("$p")
        done
    done
    rm -f "$tmp"
}

pkg_install() {
    case $DISTRO in
        arch)   sudo pacman -S --needed --noconfirm "$@" ;;
        fedora)
            if ((ATOMIC)); then atomic_install "$@"
            else
                sudo dnf install -y --setopt=max_parallel_downloads=10 "$@"
            fi ;;
        debian) sudo apt-get install -y "$@" ;;
    esac
}
# Pinned downloads, checked against these SHA-256s (bump version and hash together)
NERD_FONTS_VER=v3.5.1
NERD_FONTS_SHA256=04d5e8f903693f9dd13e16f867e994834e681eb3c72c0d337a770dcda09010cf   # JetBrainsMono.tar.xz
STARSHIP_VER=v1.28.0
STARSHIP_SHA256=fbb1a6b10f148b0cc7a174601430d0f29b80df2a115f2ab2cfc3b1c744df0e04     # starship-x86_64-unknown-linux-musl.tar.gz
check_sha256() {   # file expected-hash
    echo "$2  $1" | sha256sum -c --quiet - || { echo "Checksum mismatch for ${1##*/}: not installing it."; return 1; }
}
# Third-party package repos are only added after saying exactly what they are (or with --yes).
confirm_repo() {   # what, where
    echo "  This adds a third-party package repository: $1"
    echo "    $2"
    ((ASSUME_YES)) && return 0
    if ! { : </dev/tty; } 2>/dev/null; then echo "  No keyboard to ask on, so I'm not adding it (run with --yes to allow)."; return 1; fi
    local a; read -r -p "  Add it? [y/N] " a </dev/tty || return 1
    [[ $a == [yY]* ]]
}
install_nerd_font() {
    grep -qi "JetBrainsMono Nerd" < <(fc-list 2>/dev/null) && return 0   # (not a pipe: with pipefail, grep -q quitting early fails it)
    say "Installing JetBrainsMono Nerd Font (the bar's icons need it)"
    local d="$HOME/.local/share/fonts/JetBrainsMonoNF" tmp; tmp=$(mktemp -d)
    curl -fsSL --retry 3 -o "$tmp/f.tar.xz" "https://github.com/ryanoasis/nerd-fonts/releases/download/$NERD_FONTS_VER/JetBrainsMono.tar.xz"
    check_sha256 "$tmp/f.tar.xz" "$NERD_FONTS_SHA256" || { rm -rf "$tmp"; return 1; }
    mkdir -p "$d"; tar -xJf "$tmp/f.tar.xz" -C "$d"; rm -rf "$tmp"
    if command -v fc-cache >/dev/null; then fc-cache -f "$d"; fi   # (minimal systems get fontconfig with the packages; cached again after)
}
install_starship() {
    command -v starship >/dev/null && return 0
    say "Installing starship (prompt) from its GitHub release"
    local tmp; tmp=$(mktemp -d)
    curl -fsSL --retry 3 -o "$tmp/s.tgz" "https://github.com/starship/starship/releases/download/$STARSHIP_VER/starship-x86_64-unknown-linux-musl.tar.gz"
    check_sha256 "$tmp/s.tgz" "$STARSHIP_SHA256" || { rm -rf "$tmp"; return 1; }
    mkdir -p "$HOME/.local/bin"; tar -xzf "$tmp/s.tgz" -C "$HOME/.local/bin" starship; rm -rf "$tmp"
}

# ---- packages -------------------------------------------------------------------------
if [[ $DISTRO == unknown ]]; then
    echo "I don't know this distro, so I can't install the packages for you."
    echo "Install by hand: hyprland waybar wofi dunst kitty swayosd hypridle hyprpaper wlogout starship thunar cliphist"
    echo "  wl-clipboard grim slurp hyprpicker wf-recorder playerctl tesseract btop udiskie pavucontrol blueman"
    echo "  rofimoji awww python3-gobject gtk4 gtk4-layer-shell ffmpeg curl libnotify, plus the JetBrainsMono Nerd Font."
    echo "Copying the configs anyway."
else
    say "Detected distro: $DISTRO"
    case $DISTRO in
        arch)   # sync first: an out-of-date package list points at files the mirrors have deleted (404s). -Syu, never a partial -Sy
            say "Updating the system first (pacman -Syu), so every package downloads"
            sudo pacman -Syu --noconfirm ;;
        fedora)
            if pick_copr && confirm_repo "the $COPR Hyprland COPR (Fedora's own Hyprland is too old for this config)" \
                    "https://copr.fedorainfracloud.org/coprs/$COPR/"; then
                o=${COPR%/*}; p=${COPR#*/}
                if ((ATOMIC)); then
                    say "Immutable Fedora (Bazzite/Silverblue/Kinoite) found: adding the $COPR Hyprland COPR and layering packages with rpm-ostree"
                    sudo curl -fsSL -o "/etc/yum.repos.d/$o-$p.repo" \
                        "https://copr.fedorainfracloud.org/coprs/$o/$p/repo/fedora-$FEDORA_VER/$o-$p-fedora-$FEDORA_VER.repo"
                else
                    say "Enabling the $COPR Hyprland COPR (Fedora's own Hyprland is too old for this config)"
                    dnf copr --help >/dev/null 2>&1 || sudo dnf install -y dnf-plugins-core
                    sudo dnf copr enable -y "$COPR"
                fi
            else
                say "No Hyprland COPR added for Fedora $FEDORA_VER"
                echo "  This config needs Hyprland 0.56 or newer, and Fedora's own Hyprland is older. I'll install everything else;"
                echo "  install a current Hyprland yourself (or move to a Fedora version that has a COPR), then run this again."
                keep=(); for p in "${PKGS[@]}"; do [[ $p == hyprland ]] || keep+=("$p"); done; PKGS=("${keep[@]}"); MISSING+=("hyprland(0.56+)")
            fi ;;
        debian)
            sudo apt-get update
            # The Lua config needs Hyprland 0.56+, which Ubuntu only ships from 26.10. On older Ubuntu (and Mint, Pop!_OS...) use the
            # PPA of Constantin Piber, a Hyprland maintainer: it has current Hyprland and its tools for every supported Ubuntu.
            hv=$(apt-cache policy hyprland 2>/dev/null | awk '/Candidate:/{print $2}')
            if [[ -z $hv || $hv == "(none)" ]] || ! printf '0.56\n%s\n' "${hv%%[+~-]*}" | sort -VC; then
                if grep -qw ubuntu <<<"$ids" && confirm_repo "ppa:cppiber/hyprland (current Hyprland, by a Hyprland maintainer)" \
                        "https://launchpad.net/~cppiber/+archive/ubuntu/hyprland"; then
                    say "Your Ubuntu's Hyprland is ${hv:-missing} and this rice needs 0.56+: adding the Hyprland PPA (ppa:cppiber/hyprland)"
                    command -v add-apt-repository >/dev/null || sudo apt-get install -y software-properties-common
                    sudo add-apt-repository -y ppa:cppiber/hyprland
                    sudo apt-get update
                elif grep -qw ubuntu <<<"$ids"; then
                    echo "  Skipped the PPA: install Hyprland 0.56+ yourself, then run this again."
                else
                    echo "  Debian's Hyprland is ${hv:-missing}, and this config needs 0.56+. Debian testing/unstable has it."
                fi
            fi ;;
    esac
    say "Installing packages (anything your distro doesn't ship is listed at the end)"
    if [[ $DISTRO != arch ]]; then   # download the font and the prompt in the background while packages install
        PREFETCH_LOG=$(mktemp)
        { install_nerd_font || echo "==> the font download failed"; install_starship; } >"$PREFETCH_LOG" 2>&1 &
        PREFETCH_PID=$!
    fi
    load_state
    want=()
    for p in "${PKGS[@]}"; do
        if ((ATOMIC)) && [[ $p == sddm ]]; then continue; fi   # the image already has its own login screen
        if have "$p"; then SKIPPED+=("$p")
        elif has_pkg "$p"; then want+=("$p")
        else MISSING+=("$p"); fi
    done
    ((${#SKIPPED[@]})) && echo "  Already installed, skipping: ${SKIPPED[*]}"
    if ((${#want[@]})); then echo "  Installing: ${want[*]}"; pkg_install "${want[@]}"; else echo "  Nothing to install from the repos."; fi
    if [[ $DISTRO == arch ]]; then
        aur_try=(); for p in "${MISSING[@]}" "${AUR[@]}"; do have "$p" || aur_try+=("$p"); done
        MISSING=()
        if ((${#aur_try[@]})); then
            helper=$(command -v yay || command -v paru || true)
            if [[ -z $helper ]] && ((EUID != 0)); then   # fresh Arch has no AUR helper: set up yay (github.com/Jguer/yay) once
                say "No AUR helper found: setting up yay so AUR packages (${aur_try[*]}) can install"
                sudo pacman -S --needed --noconfirm base-devel git
                ytmp=$(mktemp -d)
                if git clone -q --depth 1 https://aur.archlinux.org/yay-bin.git "$ytmp/yay-bin" &&
                   (cd "$ytmp/yay-bin" && makepkg -si --noconfirm --needed); then helper=$(command -v yay || true); fi
                rm -rf "$ytmp"
            fi
            if [[ -n $helper ]]; then
                say "Installing from the AUR with ${helper##*/}: ${aur_try[*]}"
                if ! "$helper" -S --needed --noconfirm "${aur_try[@]}"; then
                    for p in "${aur_try[@]}"; do "$helper" -S --needed --noconfirm "$p" || MISSING+=("$p"); done
                fi
            else
                MISSING+=("${aur_try[@]}"); echo "No yay or paru found: install these from the AUR yourself: ${aur_try[*]}"
            fi
        fi
        install_nerd_font
    fi
    if [[ -n ${PREFETCH_PID:-} ]]; then
        wait "$PREFETCH_PID" || echo "  (the font/prompt download had a problem)"
        sed -n 's/^.*==> //p' "$PREFETCH_LOG" | sed 's/^/  /'
        if command -v fc-cache >/dev/null; then fc-cache -f "$HOME/.local/share/fonts" >/dev/null 2>&1 || true; fi
    fi
    # awww is the new name of swww. Where only swww is packaged (Ubuntu, Debian), install that and point awww at it.
    if ! command -v awww >/dev/null; then
        ((ATOMIC)) || command -v swww >/dev/null || pkg_install swww >/dev/null 2>&1 || true
        # (immutable Fedora: swww was layered above and appears after the reboot, so the shim is written now either way)
        if command -v swww >/dev/null || { ((ATOMIC)) && ! printf '%s\n' "${MISSING[@]:-}" | grep -qx swww; }; then
            say "awww isn't packaged here: using swww (same program, older name) for wallpapers"
            printf '#!/bin/sh\nexec swww "$@"\n' | sudo tee /usr/local/bin/awww >/dev/null
            printf '#!/bin/sh\nexec swww-daemon "$@"\n' | sudo tee /usr/local/bin/awww-daemon >/dev/null
            sudo chmod 755 /usr/local/bin/awww /usr/local/bin/awww-daemon
            keep=(); for p in "${MISSING[@]}"; do [[ $p == awww || $p == swww ]] || keep+=("$p"); done; MISSING=("${keep[@]}")
        fi
    fi
    # No awww or swww package at all (Ubuntu): build awww from its source (codeberg.org/LGFae/awww, ~3 minutes). Needs Rust 1.89+.
    if ! command -v awww >/dev/null && [[ $DISTRO == debian ]]; then
        sudo apt-get install -y -q cargo rustc pkg-config liblz4-dev libwayland-dev wayland-protocols git >/dev/null 2>&1 || true
        rv=$(rustc --version 2>/dev/null | grep -oE '[0-9]+\.[0-9]+' | head -1)
        if [[ -n $rv ]] && printf '1.89\n%s\n' "$rv" | sort -VC; then
            say "Building awww (wallpapers) from source, as your distro doesn't package it. This takes a few minutes"
            atmp=$(mktemp -d)
            if git clone -q --depth 1 --branch v0.12.1 https://codeberg.org/LGFae/awww.git "$atmp/awww" &&
               (cd "$atmp/awww" && cargo build --release -q 2>/dev/null) &&
               sudo install -m 755 "$atmp/awww/target/release/awww" "$atmp/awww/target/release/awww-daemon" /usr/local/bin/; then
                keep=(); for p in "${MISSING[@]}"; do [[ $p == awww ]] || keep+=("$p"); done; MISSING=("${keep[@]}")
            fi
            rm -rf "$atmp"
        else
            echo "  awww (wallpapers) needs Rust 1.89+ to build and your distro has ${rv:-no Rust}; wallpapers stay unset until you install awww."
        fi
    fi
fi

# ---- SDDM: the login screen, set to start Hyprland ----------------------------------------
# The login screen remembers the last session; make that Hyprland (also on immutable Fedora/Bazzite, where SDDM already exists)
preselect_hyprland_session() {
    if [[ -e /usr/lib/systemd/system/plasmalogin.service || -e /etc/systemd/system/plasmalogin.service ]]; then
        echo "  Your login screen is Plasma Login Manager: choose Hyprland from its session menu (it is not preselected)."
        return 0
    fi
    command -v sddm >/dev/null || [[ -d /var/lib/sddm ]] || return 0
    sudo mkdir -p /var/lib/sddm
    printf '[Last]\nSession=/usr/share/wayland-sessions/hyprland.desktop\nUser=%s\n' "${SUDO_USER:-$USER}" | sudo tee /var/lib/sddm/state.conf >/dev/null
}
setup_sddm() {
    command -v sddm >/dev/null || return 0
    say "Setting up SDDM as your login screen"
    local current; current=$(basename "$(readlink /etc/systemd/system/display-manager.service 2>/dev/null)" 2>/dev/null || true)
    [[ $DISTRO == debian ]] && echo /usr/bin/sddm | sudo tee /etc/X11/default-display-manager >/dev/null
    sudo systemctl enable -f sddm.service
    sudo mkdir -p /var/lib/sddm
    if [[ -n $current && $current != sddm.service && $current != . ]]; then
        echo "  Switched your login screen from ${current%.service} to SDDM. It takes effect at the next reboot."
    else
        echo "  SDDM will start at the next boot with Hyprland preselected."
    fi
}
if ((ATOMIC)); then
    echo "Immutable Fedora: leaving your login screen alone. Pick Hyprland from the session menu at login (after the reboot)."
elif [[ $DISTRO != unknown ]]; then
    setup_sddm
fi
[[ $DISTRO != unknown ]] && preselect_hyprland_session

# ---- NVIDIA ----------------------------------------------------------------------------
if ((HAS_NVIDIA)) && ((ATOMIC)) && rpm-ostree status 2>/dev/null | grep -qi wayblue; then
    say "NVIDIA GPU found (Wayblue image): setting the kernel options it needs"
    sudo rpm-ostree kargs --append-if-missing=rd.driver.blacklist=nouveau --append-if-missing=modprobe.blacklist=nouveau \
        --append-if-missing=nvidia-drm.modeset=1 --append-if-missing=nvidia-drm.fbdev=1 || true
    echo "  Reboot once after this installer so the options apply."
elif ((HAS_NVIDIA)) && ((ATOMIC)); then
    say "NVIDIA GPU found"
    echo "  Bazzite/Fedora Atomic NVIDIA images already include the driver, so I'm not touching it."
elif ((HAS_NVIDIA)) && [[ $DISTRO != unknown ]]; then
    say "NVIDIA GPU found: installing the driver"
    case $DISTRO in
        arch)
            echo "  Open kernel modules (GTX 16xx / RTX and newer). Older cards (GTX 10xx and before) need the AUR package nvidia-580xx-dkms instead."
            pkg_install "${NVIDIA[@]}"
            sudo systemctl enable nvidia-suspend.service nvidia-hibernate.service nvidia-resume.service ;;
        fedora)
            sudo dnf install -y "https://mirrors.rpmfusion.org/free/fedora/rpmfusion-free-release-$(rpm -E %fedora).noarch.rpm" \
                                "https://mirrors.rpmfusion.org/nonfree/fedora/rpmfusion-nonfree-release-$(rpm -E %fedora).noarch.rpm"
            pkg_install "${NVIDIA[@]}"
            echo "  The kernel module builds on first boot: wait a few minutes before rebooting twice if the screen is black." ;;
        debian)
            if command -v ubuntu-drivers >/dev/null; then sudo ubuntu-drivers install
            else pkg_install nvidia-driver; fi ;;
    esac
    sudo mkdir -p /etc/modprobe.d
    sudo sh -c 'echo "options nvidia_drm modeset=1 fbdev=1" > /etc/modprobe.d/nvidia-rice.conf'
    echo "  Reboot once after install so the driver loads with modesetting."
fi

# ---- configs ----------------------------------------------------------------------------
say "Saving your current configs before anything is replaced -> $BACKUP"
first=0; [[ -e $ORIGINAL ]] || first=1
mkdir -p "$BACKUP"
: >"$BACKUP/.added"
SAVE=(dunst)   # everything the rice writes to: config/* and dunst, whose config the Wardrobe generates
for d in "$HERE"/config/*; do SAVE+=("$(basename "$d")"); done
for name in "${SAVE[@]}"; do
    if [[ -e $CFG/$name || -L $CFG/$name ]]; then cp -a "$CFG/$name" "$BACKUP/"
    else echo "$name" >>"$BACKUP/.added"; fi       # didn't exist before: restore removes it
done
cat >"$BACKUP/restore.sh" <<RESTORE
#!/usr/bin/env bash
# Puts back the configs saved here (the rice's copies are moved to ~/.config-rice-removed-<date>, not deleted).
set -eu
SAVED=\$(cd "\$(dirname "\$0")" && pwd)
CFG=\${XDG_CONFIG_HOME:-\$HOME/.config}
OUT=\$HOME/.config-rice-removed-\$(date +%Y%m%d-%H%M%S); mkdir -p "\$OUT"
for n in ${SAVE[*]}; do
    [[ -e \$CFG/\$n || -L \$CFG/\$n ]] && mv "\$CFG/\$n" "\$OUT/"
    [[ -e \$SAVED/\$n || -L \$SAVED/\$n ]] && cp -a "\$SAVED/\$n" "\$CFG/"
done
echo "Your old configs are back. The rice's ones are in \$OUT. Log out and back in."
RESTORE
chmod +x "$BACKUP/restore.sh"
if ((first)); then ln -sfn "$BACKUP" "$ORIGINAL"; fi

say "Copying configs to $CFG"
mkdir -p "$CFG"
# Configs kept in a dotfiles folder and linked into ~/.config (stow and the like): writing through such a link would change the
# file in that folder, and the backup only holds the link. So the rice gets its own copy, and the folder stays as it is.
unlink_config() {   # path below $CFG
    local p=$CFG/$1
    [[ -L $p ]] || return 0
    echo "  $p is a link to $(readlink "$p"): that stays as it is, the rice uses its own copy."
    if [[ -d $p ]]; then
        local new; new=$(mktemp -d "$p.rice-XXXXXX")
        cp -rL --preserve=mode,timestamps "$p/." "$new/" || echo "  (some files in it could not be copied)"
        chmod 755 "$new"; rm "$p"; mv "$new" "$p"
    else rm "$p"; fi
}
while IFS= read -r f; do unlink_config "$f"; done < <(
    (cd "$HERE/config" && find . -mindepth 1 | sed 's|^\./||')      # parents come before what is in them
    (cd "$HERE/editions/laptop" && find . -mindepth 1 | sed 's|^\./||')
    printf '%s\n' dunst dunst/dunstrc {waybar,wofi,wlogout,swayosd}/style.css kitty/rice-colors.conf \
        hypr/{rice,nvidia}.lua rices/{current,last-normal})          # written by the Wardrobe and below
for d in "$HERE"/config/*; do cp -a "$d" "$CFG/"; done
if [[ $EDITION == laptop ]]; then
    say "Adding the laptop extras (battery module, brightness keys, low-battery warnings)"
    cp -a "$HERE"/editions/laptop/. "$CFG/"
    printf 'Brightness keys            Screen brightness (laptop)\n' >>"$CFG/hypr/keybinds.txt"
fi
chmod +x "$CFG"/hypr/scripts/* "$CFG"/rices/*.py 2>/dev/null || true

if ((HAS_NVIDIA)); then
    if ((HAS_OTHER)); then
        echo "NVIDIA + integrated GPU (hybrid laptop): leaving the environment alone so the integrated GPU keeps driving the screen."
        echo "  Run a game on the NVIDIA GPU with:  __NV_PRIME_RENDER_OFFLOAD=1 __GLX_VENDOR_LIBRARY_NAME=nvidia <program>"
    else
        say "NVIDIA only: writing the Hyprland NVIDIA environment"
        cat >"$CFG/hypr/nvidia.lua" <<'LUA'
-- written by install.sh: NVIDIA-only machine
hl.env("LIBVA_DRIVER_NAME", "nvidia")
hl.env("__GLX_VENDOR_LIBRARY_NAME", "nvidia")
hl.env("GBM_BACKEND", "nvidia-drm")
hl.env("NVD_BACKEND", "direct")
hl.env("ELECTRON_OZONE_PLATFORM_HINT", "auto")
LUA
    fi
fi

say "Adding the Displays app to your app launcher"
mkdir -p "$HOME/.local/share/applications"
cat >"$HOME/.local/share/applications/rice-displays.desktop" <<DESK
[Desktop Entry]
Type=Application
Name=Displays
Comment=Resolution, refresh rate and multi-monitor layout
Exec=$CFG/rices/displays.py
Icon=preferences-desktop-display
Categories=Settings;
Terminal=false
StartupWMClass=dev.rice.Displays
DESK

say "Copying wallpapers to ~/Pictures/wallpapers"
mkdir -p "$HOME/Pictures/wallpapers"
cp -an "$HERE"/wallpapers/. "$HOME/Pictures/wallpapers/"

if [[ $EDITION == pc ]] && ((MAXPERF)); then
    say "Installing the max-performance service (CPU/GPU full speed, fans 100%, starts at every boot)"
    sudo install -m 755 "$HERE/editions/pc/rice-max-performance" /usr/local/bin/rice-max-performance
    sudo install -m 644 "$HERE/editions/pc/rice-max-performance.service" /etc/systemd/system/rice-max-performance.service
    sudo systemctl daemon-reload
    sudo systemctl enable --now rice-max-performance.service
fi

say "Generating the default style (noir)"
"$CFG/rices/wardrobe.py" apply noir || true

# Fedora Atomic (Bazzite): Hyprland's package cannot be layered next to Terra's Xwayland. The reliable route is an image that ships Hyprland.
offer_wayblue() {
    ((ATOMIC)) || return 0
    rpm-ostree status 2>/dev/null | grep -qi wayblue && return 0
    local img=hyprland cur
    case $GPU in nvidia|hybrid-amd|hybrid-intel) img=hyprland-nvidia-open ;; esac
    cur=$(rpm-ostree status --json 2>/dev/null | python3 -c "
import json,sys
try:
    d=json.load(sys.stdin); b=[x for x in d['deployments'] if x.get('booted')]; print(b[0].get('container-image-reference','') if b else '')
except Exception: pass" 2>/dev/null)
    echo
    echo "  Hyprland can't be added on top of this system image: Bazzite's own Xwayland blocks Hyprland's package, and no repo has a fix."
    echo "  What does work on Fedora Atomic is Wayblue's Hyprland image ($img): Hyprland, Waybar and the NVIDIA setup come preinstalled,"
    echo "  and this installer then adds the rice on top. You lose Bazzite's extras (game mode, Bazzite tools)."
    echo "  You can go back at any time with:  sudo rpm-ostree rebase ${cur:-ostree-image-signed:docker://ghcr.io/ublue-os/bazzite:stable}"
    [[ -r /dev/tty ]] || return 0
    local ans=n; read -r -p "  Switch to the Wayblue image now? (two reboots, then run ./install.sh again) [y/N] " ans </dev/tty || return 0
    [[ $ans =~ ^[Yy] ]] || { echo "  OK, nothing changed."; return 0; }
    rpmostree_wait
    sudo rpm-ostree reset || true
    sudo rpm-ostree rebase "ostree-unverified-registry:ghcr.io/wayblueorg/$img:latest"
    cat <<MSG

  Step 1 of 2 is done. Now:
    systemctl reboot
  After that reboot (it can take a while the first time), run these two commands, then reboot again:
    sudo rpm-ostree rebase ostree-image-signed:docker://ghcr.io/wayblueorg/$img:latest
    systemctl reboot
  Then run  ./install.sh  one more time: it detects Wayblue and finishes the setup (including the NVIDIA settings).
MSG
}

# At the end: say clearly whether Hyprland is really there (and if not, why)
verify_hyprland() {
    say "Checking that Hyprland is installed"
    if [[ -e /usr/share/wayland-sessions/hyprland.desktop ]] && command -v Hyprland >/dev/null; then
        echo "  OK: Hyprland is installed and its login session exists."; return 0
    fi
    if [[ $XWL_MODE == combined ]]; then
        echo "  Hyprland and the Xwayland swap are queued together. Reboot to get both; Hyprland will then be in the login screen's session menu."; return 0
    fi
    if ((ATOMIC)) && rpm-ostree status 2>/dev/null | grep -qE '(^|[[:space:]])hyprland($|[[:space:]])'; then
        echo "  Hyprland is queued in the next boot image. Reboot to get it; it will then appear in the login screen's session menu."; return 0
    fi
    echo "  Hyprland is NOT installed yet, so the login screen can't offer it."
    if printf '%s\n' "${MISSING[@]:-}" | grep -qi 'hyprland(0.56+)'; then echo "  Reason: no Hyprland COPR has packages for your Fedora version (see above)."
    elif printf '%s\n' "${MISSING[@]:-}" | grep -qi hyprland; then
        echo "  The package manager refused to install it. What it said:"
        if [[ -n $HYPR_ERR ]]; then sed 's/^/    /' <<<"$HYPR_ERR"; else echo "    (see the red error lines above)"; fi
        echo "  Run ./diagnose.sh and send me its output together with a photo of the lines above."
        offer_wayblue
    elif ((XWL_PENDING)); then echo "  Reason: it waits for the Xwayland swap. Reboot, then run ./install.sh again."
    else echo "  Run ./diagnose.sh and send me what it prints."; fi
    return 1
}

# ---- report ------------------------------------------------------------------------------
say "Dependency check"
absent=()
if ((ATOMIC)); then
    echo "  Layered packages (Hyprland, Waybar, ...) are applied by rpm-ostree on the next boot, so they can't be checked yet."
fi
for c in Hyprland hyprctl waybar wofi dunst kitty hypridle hyprpaper wlogout starship awww cliphist \
         wl-copy grim slurp hyprpicker wf-recorder playerctl thunar sddm python3 ffmpeg curl notify-send; do
    command -v "$c" >/dev/null 2>&1 || [[ -x $HOME/.local/bin/$c ]] || absent+=("$c")
done
if ((${#absent[@]})) && ! ((ATOMIC)); then
    echo "  Not found on this system: ${absent[*]}"
    echo "  (awww sets the wallpaper: https://codeberg.org/LGFae/awww . Install anything missing from your distro or by hand.)"
fi
if ((${#MISSING[@]})); then echo "  Not available from your distro's repos: ${MISSING[*]}"; fi
if command -v Hyprland >/dev/null && ! printf '0.56\n%s\n' "$(Hyprland --version 2>/dev/null | grep -oE '[0-9]+\.[0-9]+(\.[0-9]+)?' | head -1)" | sort -VC; then
    echo "  WARNING: this config is written for Hyprland 0.56+ (the Lua config format). Your Hyprland looks older and may not load it."
fi

HYPR_OK=1; verify_hyprland || HYPR_OK=0
if ((! HYPR_OK)) && ! ((XWL_PENDING)); then
    printf '\n\033[1;31mNot finished:\033[0m Hyprland itself is not installed (the reason is just above). Your configs, wallpapers and\n'
    echo "the other packages are in place, so once Hyprland is installed, run ./install.sh again and it finishes in a minute."
    exit 1
fi
if ((XWL_PENDING)) && [[ $XWL_MODE == combined ]]; then
cat <<MSG

Almost done. Reboot now: the Xwayland swap and Hyprland are installed together and both switch on at the next boot.
At the login screen choose the Hyprland session (click the session label, usually bottom-left, and pick Hyprland).
No session menu? Press Ctrl+Alt+F3, log in, and type: Hyprland
MSG
exit 0
fi
if ((XWL_PENDING)); then
cat <<MSG

Almost done. Reboot now, then run  ./install.sh  one more time to finish: ${DEFERRED[*]} could not be installed yet,
because the Xwayland swap above only takes effect after a reboot. After the second run, reboot again.
At the login screen Hyprland is preselected. If it still says "Plasma (Wayland)", click that label (usually bottom-left)
and choose Hyprland. No session menu? Press Ctrl+Alt+F3, log in, and type: Hyprland
Everything else (configs, wallpapers, the other packages) is already in place.
MSG
exit 0
fi
cat <<MSG

Done. Reboot, then log in.
At the login screen Hyprland is preselected. If it still says "Plasma (Wayland)", click that label (usually bottom-left)
and choose Hyprland. No session menu? Press Ctrl+Alt+F3, log in, and type: Hyprland
  Super+Shift+R   switch rice style (Wardrobe)       Super+W   wallpapers
  Super+Shift+D   displays                           Super+F1  welcome / how to use it
  Super+/         cheat sheet of every shortcut
Your old configs are saved in: $ORIGINAL  (put them back any time: ./install.sh --restore)
Weather: set WEATHER_LOCATION="City,State" in your environment to pin it (default: guessed from your IP).
MSG
if [[ $EDITION == pc ]] && ((MAXPERF)); then
    echo "Max performance is ON (fans 100%, loud on purpose). Turn it off any time:  sudo systemctl disable --now rice-max-performance"
fi
