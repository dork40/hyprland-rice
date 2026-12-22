#!/usr/bin/env bash
# Busiest GPU's usage and temperature for waybar.
# SYS can point at a fake /sys tree for testing.
SYS=${SYS:-/sys}
best=-1
for d in "$SYS"/class/drm/card[0-9]/device; do
    [ -r "$d/gpu_busy_percent" ] || continue
    b=$(<"$d/gpu_busy_percent")
    if [ "$b" -gt "$best" ]; then best=$b; t=$(cat "$d"/hwmon/hwmon*/temp1_input 2>/dev/null | head -1); fi
done
# Hybrid laptops switch the NVIDIA card off while nothing uses it, and nvidia-smi would switch it on again every time
asleep=0
for s in "$SYS"/bus/pci/drivers/nvidia/*/power/runtime_status; do
    [ -r "$s" ] || continue
    if [ "$(<"$s")" = suspended ]; then asleep=1; else asleep=0; break; fi
done
if [ "$asleep" = 0 ] && command -v nvidia-smi >/dev/null; then   # NVIDIA: usage + temperature, used when it is the busiest GPU
    IFS=', ' read -r nb nt < <(nvidia-smi --query-gpu=utilization.gpu,temperature.gpu --format=csv,noheader,nounits 2>/dev/null | head -1)
    if [ -n "$nb" ] && [ "$nb" -gt "$best" ]; then best=$nb; t=$(( nt * 1000 )); fi
fi
if [ "$best" -lt 0 ] && [ "$asleep" = 1 ]; then echo '{"text":"󰢮 0%","class":"","tooltip":"GPU: asleep"}'; exit; fi
[ "$best" -lt 0 ] && { echo '{"text":""}'; exit; }
t=$(( ${t:-0} / 1000 ))
if [ "$(cat "${XDG_STATE_HOME:-$HOME/.local/state}/tempunit" 2>/dev/null)" = F ]; then tt="$(( t * 9 / 5 + 32 ))°F"; else tt="${t}°C"; fi
cls=""; [ "$best" -ge 90 ] && cls=critical
echo "{\"text\":\"󰢮 $best%\",\"class\":\"$cls\",\"tooltip\":\"GPU: $best% busy, $tt\"}"
