# rpi-fastbootd patches

Device-side changes to [rpi-fastbootd](https://github.com/raspberrypi/rpi-fastbootd)
(Apache-2.0), as per-file patches against a recent checkout. Apply from the
rpi-fastbootd tree root with `git apply` (or `patch -p1`):

```bash
cd rpi-fastbootd
for p in /path/to/patches/rpi-fastbootd/*.patch; do git apply "$p"; done
```

| Patch | Change |
|-------|--------|
| `rpiidp-src-parser.cpp.patch` | Capture the MBR/GPT disk identifier from the IDP document (was GPT-only). |
| `rpiidp-src-device.cpp.patch` | Preserve the MBR disk id when creating the DOS table, **and** write a small MBR boot-code stub so a later on-device `parted` resize does not regenerate the disk id (which would break `root=PARTUUID`). |
| `rpiidp-include-idpstorage.h.patch` | `RPIIDP_BLOCKDEV_OVERRIDE` env var to target an arbitrary block device (loop-device simulation). |
| `fastboot-device-commands.cpp.patch` | `oem reboot-tryboot` command — one-shot boot of freshly provisioned storage via the firmware tryboot flag. |
| `fastboot-device-utility.cpp.patch` | Build compatibility with newer librpifwcrypto (split key-status lock bits). Environment fix, not IDP behaviour. |
