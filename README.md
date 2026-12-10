# macpro71-kernel

Custom Linux kernel and fixes for the Mac Pro 7,1 (2019, T2) on Fedora 45.

| Path | Contents |
|---|---|
| `kernel/` | Build script, config, patch series |
| `fixes/` | Daemon and system config derived from on-device testing |
| `docs/research.md` | Findings: cause, fix, status |
| `docs/issues.md` | Register of every warning, error and workaround, with status |
| `tools/` | `bootcheck.sh` (boot messages vs the register), `hwtest.sh` (hardware tests with pass rules) |

## Kernel

- Base: kernel.org 7.3.8
- Patches: [t2linux/linux-t2-patches](https://github.com/t2linux/linux-t2-patches) @ `dd9b845` (`kernel/patches/t2/`, in `series` order), including 9003 (MacPro7,1 Bluetooth). macpro4: 5002 and 9005 dropped (in 7.3.8 stable), 2008 from upstream `210dd28` (context rebase)
- Local patches (`kernel/patches/local/`):
  - `0101` ACPI EC: 10 ms transaction timeout on MacPro7,1 (DMI quirk, skipped if `acpi.ec_delay` is set). Verified
  - `0102` hwmon macsmc: return fan write errors (they were turned into success); fan control on by default on x86
  - `0103` PCI: Titan Ridge NHI/xHCI not wake-capable on MacPro7,1
  - `0104` (opt-in skip of the legacy EC) dropped in macpro3: the DSDT needs the EC region (see `docs/research.md`)
  - `0105` x86/rtc: NTP sync writes `macsmc-rtc`, not CMOS, on T2 Macs (backport of the `rtc.c` hunk of t2 `8bd72a8`; T2-Debian-and-Ubuntu-Kernel#237)
  - `0106` rtc-macsmc: latch `CLKL` again instead of returning `-EAGAIN` (T2-Debian-and-Ubuntu-Kernel#238)
  - `0107` xhci-pci: Titan Ridge xHCI (`15ec`) stays out of runtime PM on MacPro7,1. A D3cold resume sends LTR/PME with requester ID 0000, logged as ACSViol + UnsupReq on the `15ea` port. Replaces `90-titan-ridge-xhci-runtime-on.rules`
  - `0108` (no EC burst mode) dropped in macpro10: did not stop the early EC timeouts; 0113 tests the real cause with burst mode back on
  - `0109` drm/amd/display: per-engine aux timeout callbacks (backport, drm-next 1671903aa19a). Fixes the `dc_helper.c` WARNING on DCE 11.2
  - `0110` thunderbolt: device links for Apple Titan Ridge (backport, 7.4-rc1 03364ca8c472)
  - `0111` i2c/spi/serdev ACPI: check `_CRS` before `_STA`. Stops the Polaris config-read AER burst
  - `0112` Bluetooth hci_bcm: guard regulator disable on the error path (V11 oops)
  - `0113` ACPI EC: 550 us guard between status reads while interrupts are blocked, 30 ms timeout, one diagnostic line per timed-out transaction (MacPro7,1; `acpi.ec_noirq_guard=0` = upstream)
  - `0114` btbcm: Bluetooth address from the Apple EFI variable when the ROM firmware runs
  - `0115` hci_bcm: boot the BCM4364B3 from its flash firmware (ACPI `BTRB`), 3000000 baud (`hci_uart.apple_flash_boot`, default on)
  - `0116` hci_bcm: one info line for the Apple ACPI power path instead of three GPIO warnings
  - `0117` drm/amd/display dcn30: FPU section only around FP code (sleeping allocation with preemption off, W6900X)
  - `0118` nvme-pci: mask INTMS while reaping on the T2 ANS2 (`106b:2005`, single MSI); quirk `intm_reap`, off with `nvme.quirks=106b:2005:^intm_reap`. Adapted from nickaroot/t2-nvme-fix 0001 (INTMS/INTMC part only)
  - `0119` brcmfmac: match whole firmware capability names (Apple `hp2p` turned on P2P; backport of Asahi `1ec4ed7d219b`)
- Config (`kernel/config`), from the Fedora t2linux 7.3.3-310 config:
  - Built-in cmdline `intel_iommu=on iommu=nopt pm_async=off no_console_suspend`; `LOCALVERSION=-macpro10`
  - `X86_NATIVE_CPU=y`, `NR_CPUS=64`, Intel CPU support only
  - Off: `SENSORS_APPLESMC`, `APFS_FS`, `MACSMC_WDT`, Xen, Hyper-V, TDX (guest and host), VMware/VirtualBox guests, AMD-CPU drivers, laptop-vendor platform drivers, `SND_SOC`
  - Built in: `XFS_FS`, `AQTION` (AQC107), `NETCONSOLE`
  - Kept: all USB, Thunderbolt, PCI, storage, network, filesystem and GPU drivers (plug-in hardware)
  - `DRM_PANIC_SCREEN=kmsg`
  - `SPI_INTEL_PCI` off (spi-nor JEDEC probe error, no usable flash)
  - S3 debug options: see `docs/s3-debug.md`
  - Debug (macpro9+): `DEBUG_ATOMIC_SLEEP`, `DETECT_HUNG_TASK`, `WQ_WATCHDOG`, `PRINTK_CALLER`, `LOG_BUF_SHIFT=21`, IOMMU/BT/IRQ debugfs, `BRCMDBG`, `NVME_VERBOSE_ERRORS`
- Output: `kernel-7.3.8_macpro10-N.fc45.x86_64.rpm`
- Status: macpro9 (0113-0116, debug config) is the only installed kernel (2026-12-10); macpro10 (0108 dropped, 0117-0119) is the next test build, not yet booted. Checks: `tools/bootcheck.sh`, `tools/hwtest.sh boot`. Results and USB-C port map in `docs/research.md`. `netconsole=` must name the NIC by MAC (built-in netconsole starts before interface renaming)

```
./kernel/build.sh
sudo dnf install build/linux-7.3.8/rpmbuild/RPMS/x86_64/kernel-7.3.8_macpro10-*.rpm
```

Check before rebooting: the kernel has `iommu=nopt` built in (`grep CONFIG_CMDLINE= /boot/config-*`) or the loader entry has it, the entry has no `iommu=pt`, and the initramfs contains what the root needs. The build uses `-march=native`: build on the machine that runs it.

## Fixes

| File | Purpose |
|---|---|
| `fixes/thermald/` | Zone fan control through `macsmc_hwmon` (`python3 -I tests/test_thermald.py -v`) |
| `fixes/system/kernel-cmdline` | `iommu=nopt` (patch 0101 sets the EC delay) |
| `fixes/system/10-macpro-enp3s0-mac.link` | Give `enp3s0` the macOS MAC (firmware passes it to macOS only) so DHCP sees one device |
| `fixes/system/91-enp3s0-no-assume.conf` | NetworkManager drop-in: run DHCP on `enp3s0` even though netconsole has already brought it up |
| `fixes/system/04-iscsi` | `/etc/NetworkManager/dispatcher.d/` override: `try-reload-or-restart` instead of `reload`, so an inactive `iscsi.service` no longer holds `remote-fs.target` until network-online (issue #27) |
| `fixes/system/modprobe.d/` | Fedora's autoload blacklists (`rds`, `l2tp_*`, `batman-adv`, `floppy`). They come with `kernel-modules-extra`, which this kernel's RPM does not replace |
| `fixes/system/console-loglevel.service` | `dmesg -n 7` after plymouth, so netconsole gets more than `KERN_EMERG` |
| `fixes/system/lvm-global-filter.conf` | `lvm.conf` `devices/global_filter`: scan only `nvme0n1`, so an unresponsive USB disk cannot stall `lvm2-monitor` at boot |
| `fixes/bluetooth/` | Hex to `.hcd` converter for Apple's BCM4364B3 firmware (untested) |

7.3.3-era workarounds (`applesmc`/`apfs` blacklists, Titan Ridge udev rule, watchdog drop-in, `netconsole-late.service`, Bluetooth livepatch) are retired: the `macpro2` config and patches replace them. They are in git history before commit c3e7659. After removing files that the initramfs copies (`/etc/modprobe.d`, `/etc/udev/rules.d`, `/etc/systemd/system.conf.d`), run `sudo dracut -f`, or the initramfs keeps applying them.

Install paths: the daemon as `/usr/libexec/macpro-thermald`, its config as `/etc/macpro-thermald.conf`, the unit in `/usr/lib/systemd/system/`.

## Docs

- `docs/research.md`: problem, cause, fix, status; macOS/Linux switching fix; first-boot results
- `docs/iommu-ans2.md`: why `iommu=pt` panics the T2, and safe ways to investigate
- `docs/s3-debug.md`: suspend debug setup and procedure

## Not included

Apple firmware (Wi-Fi/Bluetooth) is not redistributable. Extract it from macOS with the t2linux firmware script.

## License

Original work: GPL-2.0-only. Kernel patches keep the licenses of the files they touch (GPL-2.0, MIT, BSD-3-Clause, ISC). See `NOTICE.md`.
