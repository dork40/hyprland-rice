#!/usr/bin/env bash
# Warn once at 15% and again at 5% while the battery is draining
# SYS can point at a fake /sys tree for testing.
shopt -s nullglob
bats=("${SYS:-/sys}"/class/power_supply/BAT*)   # BAT0 on most laptops, BAT1 on some, a few have both
((${#bats[@]})) || exit 0
warned=100
while sleep 60; do
    sum=0 status=
    for bat in "${bats[@]}"; do
        read -r c <"$bat/capacity"; read -r s <"$bat/status"
        sum=$((sum + c)); [ "$s" = Discharging ] && status=$s
    done
    cap=$((sum / ${#bats[@]}))
    if [ "$status" != Discharging ]; then warned=100; continue; fi
    if (( cap <= 5 && warned > 5 )); then
        notify-send -u critical -i battery-empty "Battery at $cap%" "Plug in now, the laptop will shut down soon"; warned=5
    elif (( cap <= 15 && warned > 15 )); then
        notify-send -u critical -i battery-caution "Battery low: $cap%" "Plug in the charger soon"; warned=15
    fi
done
