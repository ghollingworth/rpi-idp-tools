#!/bin/bash
# Boot-check one provisioned image end to end and classify how far it booted
# over the Pi 5 debug UART.
#
# Preconditions: target in rpiboot; debug probe on /dev/ttyACM0; EEPROM is the
# tryboot rig (BOOT_ORDER=0xf3 + [tryboot] 0xf1). Ends with target back in
# rpiboot, ready for the next image.
#
# Usage: run-bootcheck.sh <idp-artefact-dir> <label> [boot-timeout-secs]
set -eu

HERE="$(dirname "$(realpath "$0")")"
ROOT="$(dirname "$HERE")"
T3="$HERE/run-tier3.sh"
ART="${1:?usage: run-bootcheck.sh <artefact-dir> <label> [timeout]}"
LABEL="${2:?need a label}"
TIMEOUT="${3:-300}"
TTY=/dev/ttyACM0
ULOG="$HERE/bootcheck-${LABEL}.uart.log"

msg(){ echo "== [$LABEL] $*"; }

# --- 0. clean UART log, start capture (probe alive: no rail cycle yet) ---
: > "$ULOG"
stty -F "$TTY" 115200 raw -echo clocal 2>/dev/null || true
cat "$TTY" >> "$ULOG" &
CAP_PID=$!
trap 'kill $CAP_PID 2>/dev/null || true' EXIT

# --- 1. boot the fastboot gadget and provision (over Ethernet if available) ---
msg "booting gadget"
timeout 120 "$T3" gadget > /dev/null 2>&1 || { msg "gadget boot failed"; exit 3; }
msg "provisioning artefact"
"$T3" provision "$ART" 2>&1 | grep -E "data plane|Provisioned" | sed "s/^/   /"

# --- 2. mark offset, tryboot (software reboot; probe survives) ---
OFFSET=$(stat -c%s "$ULOG")
msg "tryboot (offset ${OFFSET}); watching serial up to ${TIMEOUT}s"
"$T3" tryboot > /dev/null 2>&1

# --- 3. poll serial for a came-up or hard-failure marker ---
DEADLINE=$(( $(date +%s) + TIMEOUT ))
RESULT="timeout"
while [ "$(date +%s)" -lt "$DEADLINE" ]; do
    sleep 6
    tail_txt=$(tail -c 20000 "$ULOG" | strings)
    if echo "$tail_txt" | grep -qE "login:|Startup finished in|console-conf|Welcome to LibreELEC|Starting Kodi|sys\.boot_completed=1|Reached target .*(Multi-User|Graphical)"; then
        RESULT="came_up"; break
    fi
    if echo "$tail_txt" | grep -qE "Kernel panic|ALERT!.*Dropping to a shell|Gave up waiting for root|emergency\.target"; then
        RESULT="failed"; break
    fi
done
sleep 3

# --- 4. classify ---
msg "classifying"
"$ROOT/tools/boot-verify" "$ULOG" "$OFFSET" || true

# --- 5. recover to rpiboot (rail power-cycle kills the probe/capture) ---
kill $CAP_PID 2>/dev/null || true
trap - EXIT
msg "recovering to rpiboot"
sudo pinctrl set 42 op dl && sleep 2 && sudo pinctrl set 42 a2
until lsusb | grep -q "0a5c:2712"; do sleep 2; done
msg "done — target back in rpiboot; log: $ULOG"
