#!/usr/bin/env bash
# tests/test-scripts.sh: the bar and battery scripts against a made-up /sys.
set -euo pipefail
repo=$(cd "$(dirname "$0")/.." && pwd)
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
fail() { echo "FAIL: $*" >&2; bad=1; }
bad=0
mkdir "$work/bin"; export LOG="$work/log" SYS="$work/sys" XDG_STATE_HOME="$work/state" COUNT="$work/count"
printf '#!/bin/sh\necho "$*" >>"$LOG"\n' >"$work/bin/notify-send"
printf '#!/bin/sh\necho called >>"$LOG"\necho "40, 60"\n' >"$work/bin/nvidia-smi"
# three rounds, then the endless loop ends
printf '#!/bin/sh\necho x >>"$COUNT"\n[ "$(wc -l <"$COUNT")" -le 3 ]\n' >"$work/bin/sleep"
chmod +x "$work"/bin/*; export PATH="$work/bin:$PATH"

bat() { mkdir -p "$SYS/class/power_supply/$1"; echo "$2" >"$SYS/class/power_supply/$1/capacity"; echo "$3" >"$SYS/class/power_supply/$1/status"; }
warnings() { rm -f "$COUNT"; : >"$LOG"; timeout 10 bash "$1" 2>/dev/null || true; wc -l <"$LOG"; }
for s in "$repo/config/hypr/scripts/battery-warn.sh" "$repo/editions/laptop/hypr/scripts/battery-warn.sh"; do
    rm -rf "$SYS"; bat BAT0 12 Discharging; [[ $(warnings "$s") == 1 ]] || fail "BAT0 at 12%: not exactly one warning"
    rm -rf "$SYS"; bat BAT0 12 Charging;    [[ $(warnings "$s") == 0 ]] || fail "charging: warned"
    rm -rf "$SYS"; bat BAT1 12 Discharging; [[ $(warnings "$s") == 1 ]] || fail "BAT1 at 12%: not exactly one warning"
    rm -rf "$SYS"; bat BAT0 4 Discharging; bat BAT1 90 "Not charging"; [[ $(warnings "$s") == 0 ]] || fail "two batteries, one still full: warned"
    rm -rf "$SYS"; bat BAT0 4 "Not charging"; bat BAT1 8 Discharging;   [[ $(warnings "$s") == 1 ]] || fail "two batteries, both low: not exactly one warning"
done
echo "checked: battery-warn.sh"

gpu() { : >"$LOG"; bash "$repo/config/hypr/scripts/gpu.sh"; }
nv="$SYS/bus/pci/drivers/nvidia/0000:01:00.0/power"
rm -rf "$SYS"; mkdir -p "$SYS/class/drm/card1/device/hwmon/hwmon3" "$nv"
echo 7 >"$SYS/class/drm/card1/device/gpu_busy_percent"; echo 45000 >"$SYS/class/drm/card1/device/hwmon/hwmon3/temp1_input"
echo suspended >"$nv/runtime_status"
out=$(gpu)
[[ ! -s $LOG ]] || fail "nvidia-smi was run while the NVIDIA card sleeps"
[[ $out == *'7% busy, 45°C'* ]] || fail "sleeping NVIDIA card: $out"
rm "$SYS/class/drm/card1/device/gpu_busy_percent"; out=$(gpu)   # Intel + NVIDIA: Intel reports no usage
[[ ! -s $LOG && $out == *'0%"'*asleep* ]] || fail "sleeping NVIDIA card next to an Intel one: $out"
echo active >"$nv/runtime_status"; out=$(gpu)
[[ $out == *'40% busy, 60°C'* ]] || fail "active NVIDIA card: $out"
rm -rf "$SYS/bus"; out=$(gpu)
[[ $out == *'40% busy, 60°C'* ]] || fail "no power state known: $out"
echo "checked: gpu.sh"

((bad)) && exit 1
echo "ok"
