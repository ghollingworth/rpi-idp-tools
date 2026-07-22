#!/bin/bash
# Tier 2 simulation: full IDP provisioning protocol over fastboot TCP
# against a loop device, using the real (patched) fastbootd and the real
# fastboot client -- the exact flow rpi-idp-provisioner.sh / idp.sh drive,
# minus USB.
set -eu

HERE="$(dirname "$(realpath "$0")")"
ROOT="$(dirname "$HERE")"
ARTEFACT="${1:-$HERE/idp-artefact}"
ORIG="${2:-$HERE/legacy.img}"
FASTBOOTD="$ROOT/rpi-fastbootd/build/fastboot/fastbootd"
LOG="$HERE/tier2-fastbootd.log"

# Fresh 1 GiB target ("bigger SD card than the image")
rm -f "$HERE/target-tier2.img"
truncate -s 1G "$HERE/target-tier2.img"
TLOOP=$(sudo losetup -P --show --find "$HERE/target-tier2.img")
echo "== Target device: $TLOOP"

cleanup() {
    sudo pkill -f "fastbootd -i tcp" 2>/dev/null || true
    sudo losetup -d "$TLOOP" 2>/dev/null || true
}
trap cleanup EXIT

echo "== Starting fastbootd (TCP-only) targeting $TLOOP"
sudo RPIIDP_BLOCKDEV_OVERRIDE="$TLOOP" "$FASTBOOTD" -i tcp > "$LOG" 2>&1 &
sleep 2

# NOTE: the stock `fastboot` CLI cannot drive this flow against TCP-only
# fastbootd: each CLI invocation is a separate TCP connection and the daemon
# constructs a fresh FastbootDevice per connection, discarding staged data
# and IDP state. fbtcp holds one connection for the whole dialogue, exactly
# as the USB transport does in production.
echo "== Provisioning over single fastboot-TCP connection"
"$ROOT/tools/fbtcp" provision "$ARTEFACT"

sync
echo "== Comparing original image against provisioned target"
sudo "$ROOT/tools/idpcompare" "$ORIG" "$TLOOP"
