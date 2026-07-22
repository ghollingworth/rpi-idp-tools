#!/bin/bash
# Create a synthetic "old way" Raspberry Pi image: MBR, FAT32 boot + ext4
# rootfs, sized with empty tail space as if for a whole SD card.
# Identifiers are fixed so idpcompare can assert they survive conversion:
#   MBR disk id 0x12345678, boot volume-id 1234-ABCD, rootfs UUID/LABEL fixed,
#   cmdline.txt uses root=PARTUUID=12345678-02 (Raspberry Pi OS convention).
set -eu

OUT="${1:-legacy.img}"
SIZE_MB=256

rm -f "$OUT"
truncate -s "${SIZE_MB}M" "$OUT"

sfdisk "$OUT" <<EOF
label: dos
label-id: 0x12345678
unit: sectors

start=8192,   size=131072, type=c,  bootable
start=139264, size=262144, type=83
EOF
# p1: 64 MiB FAT32 @ 4 MiB; p2: 128 MiB ext4; ~60 MiB free tail

LOOP=$(sudo losetup --show --find --partscan "$OUT")
trap 'sudo losetup -d "$LOOP"' EXIT
sleep 0.5

sudo mkfs.vfat -F 32 -s 1 -n BOOT -i 1234ABCD "${LOOP}p1" > /dev/null
sudo mkfs.ext4 -q -L rootfs -U f5c56d0d-b6d9-4353-9f7c-9e8fbf89d864 "${LOOP}p2"

MNT=$(mktemp -d)

# Boot partition: RPi-OS-style contents
sudo mount "${LOOP}p1" "$MNT"
sudo sh -c "cat > $MNT/cmdline.txt" <<EOF
console=serial0,115200 console=tty1 root=PARTUUID=12345678-02 rootfstype=ext4 fsck.repair=yes rootwait
EOF
sudo sh -c "cat > $MNT/config.txt" <<EOF
arm_64bit=1
kernel=kernel8.img
EOF
# Dummy kernel + firmware blobs (random so content hashes are meaningful)
sudo dd if=/dev/urandom of="$MNT/kernel8.img" bs=1M count=8 status=none
sudo dd if=/dev/urandom of="$MNT/start4.elf" bs=1M count=2 status=none
sudo umount "$MNT"

# Rootfs: directory tree with random content
sudo mount "${LOOP}p2" "$MNT"
sudo mkdir -p "$MNT/etc" "$MNT/usr/lib" "$MNT/home/user"
echo "synthetic-legacy-rootfs" | sudo tee "$MNT/etc/hostname" > /dev/null
sudo sh -c "cat > $MNT/etc/fstab" <<EOF
PARTUUID=12345678-01  /boot/firmware  vfat  defaults  0 2
PARTUUID=12345678-02  /               ext4  defaults,noatime  0 1
EOF
sudo dd if=/dev/urandom of="$MNT/usr/lib/libbig.so" bs=1M count=40 status=none
sudo dd if=/dev/urandom of="$MNT/home/user/data.bin" bs=1M count=10 status=none
sudo umount "$MNT"
rmdir "$MNT"

sudo losetup -d "$LOOP"
trap - EXIT
sync
echo "Created $OUT:"
sfdisk -l "$OUT"
