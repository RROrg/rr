# VS600HD single-USB RR/DSM 7.1.1-50047 build

This repository collects the source changes used to boot and run `DSM 7.1.1-50047`
(`geminilakevs` / `VS600HD` / kernel `5.10.55+`) from **one USB flash drive**
(loader + DSM system + `/volume1`) instead of separate loader USB and SATA disk.

Tested in Proxmox VM 401 with a single USB image exposed as `usb0`:
- kernel `5.10.55+`
- `/` = `/dev/sata1p1` (ext4 rw)
- `/volume1` = `/dev/sata1p3` (ext4 rw)
- `SurveillanceVisualStation` package installed and `running`
- HTTP 5000 `webapi/query.cgi` returns `200`

## Contents

- `patches/linux-5.10.55-kernel-singleusb.patch`
  - `drivers/scsi/sd.c`: expose USB storage as internal `/dev/sata1` when `usbasinternal` is on the kernel command line.
  - `drivers/usb/storage/scsiglue.c`, `uas.c`: fill `syno_block_info` with `pciepath`, `ata_port_no`, and `driver=ahci` for USB-attached disks.
  - `fs/namespace.c`: drop the `kexec_test_flags` restriction on `MS_MOVE`/`MS_BIND` so `switch_root` works from the RR ramdisk.
  - `lib/synolib/syno_kexec_test.c`, `arch/x86/boot/compressed/head_64.S`: replace unresolved `__DECOMPRESSION_TYPE__` build placeholder with `123456789`.
- `kernel-src/`: the six final patched kernel files, ready to copy over the Synology 7.3-86009 `linux-5.10.x` source tree.
- `configs/linux-5.10.55-geminilakevs.config`: final kernel `.config` used for the build.
- `configs/changes-from-base.diff`: config delta from the pre-single-USB `.config` (USER_NS, PARAVIRT/XEN, VGA/VT, THP, DCB, etc.).
- `patches/initrd-dsm-singleusb.patch`, `initrd-dsm/`: DSM `initrd-dsm` changes.
  - `usr/bin/disks.sh`: label-based `synoboot` discovery for RR1/RR2/RR3 (p5/p6/p7), skip `internal_slot` fallback/loader collision when `usbasinternal` is set, and generate `internal_slot@1`.
  - `linuxrc.syno.impl`: add `usb-storage` and `uas` to `USB_MODULES`, and wait for `/dev/sata1p1` before switch_root.
- `patches/rr-26.9.0-loader.patch`, `rr-src/`: RR v26.9.0 changes (`geminilakevs` platform, `VS600HD`/`VS600FL` model mapping in `boot.sh`, 50047 init/post-init addon patch files).
- `loader/user-config.yml`: the `RR1` config used (includes `usbasinternal: "true"`, `cmdline.root: /dev/sata1p1`, `platform: geminilakevs`, `model: VS600HD`; update serial/MAC for your hardware).
- `scripts/build-kernel.sh`, `scripts/patch-grub-efi.sh`: helper scripts.

## Build

Base kernel tree: Synology `7.3-86009` `linux-5.10.x` source, built for `geminilakevs`
with `.config` from `configs/linux-5.10.55-geminilakevs.config`.

```sh
# From the extracted Synology linux-5.10.x tree root:
patch -p1 < /path/to/patches/linux-5.10.55-kernel-singleusb.patch
cp /path/to/configs/linux-5.10.55-geminilakevs.config .config
sh /path/to/scripts/build-kernel.sh
```

The build produces:
- `arch/x86/boot/bzImage` -> `RR3/zImage-dsm`
- `drivers/usb/storage/usb-storage.ko`, `drivers/usb/storage/uas.ko` -> replace the matching modules in `initrd-dsm` and rootfs `/usr/lib/modules/`.

The `initrd-dsm` patch is applied to an extracted DSM `initrd-dsm`:
```sh
mkdir initrd-dsm && cd initrd-dsm
cpio -idm < /path/to/initrd-dsm.orig
patch -p1 < /path/to/patches/initrd-dsm-singleusb.patch
# add xhci-hcd.ko, xhci-pci.ko from rootfs /usr/lib/modules, plus rebuilt usb-storage.ko, uas.ko
find . | cpio -o -H newc -R root:root > ../initrd-dsm.new
```

## Single-USB partition layout

The tested 28 GiB image (`30,064,771,072` bytes) layout:
- p1 8 GiB ext4: DSM system root
- p2 2 GiB: swap
- p3 13.7 GiB ext4: `/volume1`
- p4 extended
- p5 50 MiB FAT: RR1 (EFI/GRUB + `user-config.yml`)
- p6 50 MiB ext2: RR2 (`zImage`/`rd.gz`)
- p7 4 GiB ext4: RR3 (`initrd-rr`, `initrd-dsm`, `zImage-dsm`, addons)

Fits a real 32 GB flash drive (`32,000,000,000` bytes) with ~1.9 GB spare.

The EFI GRUB prefix must point to p5 (`(,msdos5)/boot/grub`) because p1 is now the
DSM root filesystem, not RR1. Run `scripts/patch-grub-efi.sh` against the mounted
RR1 partition before flashing.

## Flash

```sh
# On the machine holding the image:
sha256sum vs600hd-usb.img
# Write to the whole device (not a partition), e.g. /dev/rdiskN on macOS:
sudo diskutil unmountDisk /dev/diskN
sudo dd if=vs600hd-usb.img of=/dev/rdiskN bs=16m conv=sync status=progress
```

Or use the compressed archive if available (zstd -dc ... | dd ...).

## Known limitations

- This is a custom single-USB layout, not the standard RR "loader USB + internal SATA disk" flow.
- `synoindex-checkpackage.service` and `SynoSwInitLed.service` remain failed in the VM; the display/`vsmonitor` failure in Proxmox is due to `virtio_gpu` while the package only ships `i965_dri.so` (no `swrast_dri.so`/`iris_dri.so`). Hardware validation on NUC14MNK N97 requires an `iris_dri.so`/Mesa stack for Gen12.
- Physical hardware validation has not been completed in the original environment.
