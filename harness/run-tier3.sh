#!/bin/bash
# Tier 3: real-hardware IDP provisioning of a Pi 5 held in rpiboot mode.
#
# The target's EEPROM (usbboot/recovery5/boot.conf) pins BOOT_ORDER=0xf3
# (always rpiboot) with [tryboot] BOOT_ORDER=0xf1 (one-shot SD). Recovery
# from any state: USB power-cycle (usb-power-cycle skill) -> rpiboot.
#
# Subcommands (compose on the bench):
#   status              - show what's enumerated (bootrom / gadget / nothing)
#   eeprom-flash        - ONE-TIME: flash recovery5 EEPROM config (target must
#                         be in boot-ROM rpiboot: first time needs button-hold)
#   gadget              - rpiboot the patched fastboot gadget onto the target
#   provision <dir>     - full IDP flow over USB fastboot from artefact dir
#   tryboot             - one-shot SD boot via `fastboot oem reboot-tryboot`
#   msd                 - rpiboot the mass-storage gadget (for idpcompare)
#   uart [tty] [baud]   - capture UART to test/tier3-uart.log (default
#                         /dev/ttyUSB0 115200)
set -eu

HERE="$(dirname "$(realpath "$0")")"
ROOT="$(dirname "$HERE")"
GADGET_DIR="${GADGET_DIR:-$ROOT/gadget-stage}"
RECOVERY_DIR="$ROOT/usbboot/recovery5"
MSD_DIR="/usr/share/rpiboot/mass-storage-gadget64"

FB="fastboot"

msg() { echo "== $*"; }

cmd_status() {
    if lsusb | grep -qi "0a5c:2712"; then
        msg "Target in boot-ROM rpiboot mode (BCM2712)"
    elif lsusb | grep -qi "0a5c:2764"; then
        msg "Target running firmware USB device mode"
    fi
    $FB devices 2>/dev/null | grep . && msg "fastboot device present" || true
    lsusb | grep -i "broadcom\|raspberry" || msg "No Raspberry Pi USB device visible"
}

cmd_eeprom_flash() {
    [ -f "$RECOVERY_DIR/pieeprom.bin" ] || { echo "pieeprom.bin missing - run update in $RECOVERY_DIR"; exit 1; }
    msg "Flashing EEPROM from $RECOVERY_DIR (boot.conf: BOOT_ORDER=0xf3 / [tryboot] 0xf1)"
    sudo rpiboot -d "$RECOVERY_DIR"
    msg "EEPROM flashed. Device will reboot; it should re-enumerate in rpiboot with no button held."
}

cmd_gadget() {
    [ -d "$GADGET_DIR" ] || { echo "Gadget dir not found: $GADGET_DIR"; exit 1; }
    msg "Booting fastboot gadget from $GADGET_DIR"
    sudo rpiboot -d "$GADGET_DIR"
    msg "Waiting for fastboot device..."
    for _ in $(seq 30); do
        $FB devices 2>/dev/null | grep -q . && break
        sleep 1
    done
    $FB devices
    $FB getvar version 2>&1 | head -2 || true
}

cmd_provision() {
    ARTEFACT="${1:?usage: provision <idp-artefact-dir>}"
    JSON="$ARTEFACT/image.json"
    [ -f "$JSON" ] || { echo "No image.json in $ARTEFACT"; exit 1; }

    # The gadget runs fastbootd in usb+tcp split mode: control plane stays on
    # USB; bulk flash data can go over Ethernet (much faster than USB2 gadget).
    # Discover a reachable TCP route unless USB_ONLY=1.
    FLASH_SPEC=""
    if [ "${USB_ONLY:-0}" != "1" ] &&
       [ "$($FB getvar tcp-data-plane-only 2>&1 | awk -F': ' '/tcp-data-plane-only:/ {print $2}')" = "yes" ]; then
        IPV4=$($FB getvar ipv4-address 2>&1 | grep -oE '([0-9]{1,3}\.){3}[0-9]{1,3}' | head -1)
        if [ -n "$IPV4" ] && timeout 5 fastboot -s "tcp:$IPV4" getvar version >/dev/null 2>&1; then
            FLASH_SPEC="-s tcp:$IPV4"
            msg "Flash data plane: Ethernet (tcp:$IPV4)"
        fi
    fi
    [ -z "$FLASH_SPEC" ] && msg "Flash data plane: USB"

    msg "stage image.json"
    $FB stage "$JSON"
    msg "oem idpinit"
    $FB oem idpinit
    msg "oem idpwrite"
    $FB oem idpwrite

    msg "idpgetblk / flash loop"
    COUNT=0
    TOTAL_BYTES=0
    T0=$(date +%s)
    while true; do
        OUT=$($FB oem idpgetblk 2>&1)
        PAIR=$(echo "$OUT" | sed -n 's/^(bootloader)[[:space:]]*//p' | head -1)
        [ -z "$PAIR" ] && break
        BLKDEV=${PAIR%%:*}
        SIMG=${PAIR#*:}
        SZ=$(stat -c%s "$ARTEFACT/$SIMG")
        msg "flash $BLKDEV <- $SIMG ($SZ bytes)"
        FT0=$(date +%s)
        # shellcheck disable=SC2086
        fastboot $FLASH_SPEC ${FLASH_SPEC:+ } flash "$BLKDEV" "$ARTEFACT/$SIMG" 2>&1 | tail -1
        FT1=$(date +%s)
        msg "  -> $((FT1 - FT0))s ($(( SZ / (FT1 - FT0 + 1) / 1048576 )) MiB/s sparse)"
        COUNT=$((COUNT + 1))
        TOTAL_BYTES=$((TOTAL_BYTES + SZ))
    done
    T1=$(date +%s)

    msg "oem idpdone"
    $FB oem idpdone
    msg "Provisioned $COUNT partition(s): $((TOTAL_BYTES / 1048576)) MiB sparse in $((T1 - T0))s"
}

cmd_tryboot() {
    msg "Requesting one-shot SD boot (oem reboot-tryboot)"
    $FB oem reboot-tryboot || true
    msg "Target rebooting with tryboot flag: bootloader will use BOOT_ORDER=0xf1 (SD) once."
    msg "Watch the UART log. A USB power-cycle returns it to rpiboot."
}

cmd_msd() {
    [ -d "$MSD_DIR" ] || { echo "mass-storage-gadget64 not found: $MSD_DIR"; exit 1; }
    msg "Booting mass-storage gadget (SD card will appear as a host block device)"
    sudo rpiboot -d "$MSD_DIR"
}

cmd_uart() {
    TTY="${1:-/dev/ttyUSB0}"
    BAUD="${2:-115200}"
    LOGF="$HERE/tier3-uart.log"
    msg "Capturing $TTY @$BAUD to $LOGF (Ctrl-C to stop)"
    stty -F "$TTY" "$BAUD" raw -echo
    # tee so it's watchable live and kept for analysis
    cat "$TTY" | tee -a "$LOGF"
}

case "${1:-}" in
    status)       cmd_status ;;
    eeprom-flash) cmd_eeprom_flash ;;
    gadget)       cmd_gadget ;;
    provision)    shift; cmd_provision "$@" ;;
    tryboot)      cmd_tryboot ;;
    msd)          cmd_msd ;;
    uart)         shift; cmd_uart "$@" ;;
    *) grep '^#' "$0" | sed 's/^# \{0,1\}//' | head -20; exit 1 ;;
esac
