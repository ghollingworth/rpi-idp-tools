# rpi-idp-tools

Tools for converting legacy whole-disk Raspberry Pi images (the kind you'd
normally `dd` to a card) into the **IDP (Image Description Provisioning)**
format used by
[rpi-sb-provisioner](https://github.com/raspberrypi/rpi-sb-provisioner) and
[rpi-image-gen](https://github.com/raspberrypi/rpi-image-gen), plus a harness
for verifying the result end to end — in simulation and on real hardware over
fastboot.

IDP describes an image as a partition table + per-partition sparse images + a
provisioning map, so a Raspberry Pi running the
[rpi-fastbootd](https://github.com/raspberrypi/rpi-fastbootd) gadget can
recreate the layout on-device and stream in only the allocated blocks. That's
far faster than a whole-card `dd` and supports encryption and A/B layouts — but
historically you had to *build* an image with rpi-image-gen to get one. These
tools convert existing images instead.

## What's here

| Path | What it does |
|------|--------------|
| `tools/img2idp` | Convert a legacy `.img` (MBR or GPT) into an IDP artefact directory (`image.json` + `*.sparse`). Interrogates the image with `sfdisk`/`blkid`, extracts and sparses each partition, synthesises a flat provisioning map. Options to enable the serial console and inject `tryboot.txt`. |
| `tools/idpcompare` | Verify a provisioned target (block device or image) against the original: semantic partition-table diff, per-partition content hashes, filesystem identity (`blkid`). Expected deltas (re-chosen offsets, alignment padding) are reported, not failed. |
| `tools/boot-verify` | Classify a serial-console capture into ordered boot stages and a pass/fail "came up" verdict, with markers unioned across distro families. |
| `tools/fbtcp` | Minimal single-connection fastboot-over-TCP client that drives the full IDP dialogue (works around TCP-only fastbootd creating fresh state per connection). |
| `tools/os-sweep`, `tools/os-sweep-report` | Batch-assess IDP-conversion compatibility across the Raspberry Pi Imager OS list; render a Markdown report. |
| `harness/` | Shell orchestration: build a synthetic test image, run the simulation tiers, and drive real-hardware provisioning + boot checks. |
| `patches/rpi-fastbootd/` | Device-side patches to rpi-fastbootd (see below). Supplied as patches, not a fork. |
| `reports/` | The compatibility sweep report (`idp-compat.html`) and its machine-readable results (`results.json`). |
| `schemas/` | IDP/PMAP JSON schemas, vendored from rpi-image-gen for offline validation (see `schemas/README.md`). |

## Verification tiers

The harness verifies conversion at increasing fidelity:

1. **Tier 1 — engine on a loop device.** Run rpi-fastbootd's `rpiidp` engine
   directly against a loop device (via `RPIIDP_BLOCKDEV_OVERRIDE`), then flash
   the sparse images and `idpcompare`. No USB, no hardware.
2. **Tier 2 — full protocol over TCP.** Run `fastbootd -i tcp` against a loop
   device and drive the real `stage → idpinit → idpwrite → idpgetblk/flash →
   idpdone` dialogue with `fbtcp`.
3. **Tier 3 — real hardware.** rpiboot a Pi 5 into the fastboot gadget,
   provision over USB/Ethernet, read back via the mass-storage gadget with
   `idpcompare`, and boot-check over the debug UART with `boot-verify`.

## Notable findings

The tooling turned up (and the patches fix) several real issues in the
convert-and-provision path:

- **MBR disk-id regeneration on first boot.** rpi-fastbootd created MBR tables
  with an all-zero boot-code region; the target OS's first-boot `parted` resize
  (e.g. Raspberry Pi OS) then treats it as uninitialised and **regenerates the
  disk identifier before root is mounted**, so `root=PARTUUID=<diskid>-NN` no
  longer resolves and the boot drops to an initramfs rescue shell. A `dd`'d card
  is unaffected because it keeps the image's boot code. Fixed device-side by
  writing a small MBR boot-code stub (`patches/rpi-fastbootd/rpiidp-src-device.cpp.patch`).
- **MBR disk id was discarded** for DOS tables (only preserved for GPT) — fixed
  so `root=PARTUUID` images provision correctly.
- **`img2simg -s` fails on non-4096-aligned partitions**, breaking Ubuntu,
  Volumio, OctoPi and others; the converter uses the zero-block-detecting path
  instead.
- **Serial console on Pi 5:** on current firmware `enable_uart=1` diverts the
  console to the GPIO header (`ttyAMA0`), *off* the dedicated debug connector
  (`ttyAMA10`). `img2idp --enable-uart` pins `console=ttyAMA10,115200`
  explicitly instead.

### Compatibility sweep

Of the Pi 5-capable images in the Raspberry Pi Imager list, **94 of 97 convert
cleanly** to IDP — including Android (17-partition GPT), Home Assistant OS
(8-partition, five filesystem types) and LVM-based images. The single genuine
incompatibility is an image using MBR extended/logical partitions (IDP is
primary-partitions-only; GPT is the escape hatch). See `reports/`.

## Requirements

`sfdisk`, `blkid`, `img2simg`/`simg2img` (android-sdk-libsparse-utils),
`mtools`, `python3` with `jsonschema`. For hardware work: `fastboot`, `rpiboot`
(usbboot), a Pi 5 in rpiboot mode, and the rpi-fastbootd fastboot gadget built
with the patches applied.

## Quick start

```bash
# Convert an image
tools/img2idp raspios-lite.img -o out/ --device-class pi5 --storage-type sd

# (optional) enable the serial console and check boot on hardware
tools/img2idp raspios-lite.img -o out/ --device-class pi5 --storage-type sd --enable-uart

# Verify a provisioned card against the original
sudo tools/idpcompare raspios-lite.img /dev/sdX --artefact=out/
```

## Licence & attribution

Original tools and harness in this repository are licensed under Apache-2.0
(see `LICENSE`), matching upstream rpi-fastbootd. The `patches/` apply to
[rpi-fastbootd](https://github.com/raspberrypi/rpi-fastbootd) (Apache-2.0) and
are intended for upstreaming. The `schemas/` are Raspberry Pi's, vendored from
[rpi-image-gen](https://github.com/raspberrypi/rpi-image-gen); see
`schemas/README.md`. "Raspberry Pi" is a trademark of Raspberry Pi Ltd.

This is an independent utility, not an official Raspberry Pi product.
