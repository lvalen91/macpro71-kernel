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
- Patches: [t2linux/linux-t2-patches](https://github.com/t2linux/linux-t2-patches) @ `210dd28` since macpro12 (`kernel/patches/t2/`, in `series` order), including 9003 (MacPro7,1 Bluetooth). Our 4004 keeps the whitespace fix (#34). macpro12 takes the reworked SMC series 3001-3014 (incl. MacPro7,1 second-GPU keys, t2 PR #88), 3015 (applesmc removed), APFS 0.3.22-9, 9006 BCM4355/BCM4364 ND-offload-only, and 7002/7004 (MacBook GPU subsystem IDs only, inert here). macpro1-11 used `dd9b845`
- Local patches (`kernel/patches/local/`):
  - `0101` ACPI EC: 10 ms transaction timeout on MacPro7,1 (DMI quirk, skipped if `acpi.ec_delay` is set). Verified
  - `0102` hwmon macsmc: fan control on by default on x86 (the write-error half is upstream in t2 3013 since macpro12)
  - `0103` PCI: Titan Ridge NHI/xHCI not wake-capable on MacPro7,1. Reverted by `0122` in macpro11 (no S5 effect; broke TB hotplug)
  - `0104` (opt-in skip of the legacy EC) dropped in macpro3: the DSDT needs the EC region (see `docs/research.md`)
  - `0105` x86/rtc: NTP sync writes `macsmc-rtc`, not CMOS, on T2 Macs (backport of the `rtc.c` hunk of t2 `8bd72a8`; T2-Debian-and-Ubuntu-Kernel#237). Dropped in macpro12: upstream in t2 3009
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
  - macpro11 (`0120`-`0140`, on test):
    - `0120` ACPI EC: discard a stale output byte before a command (`acpi.ec_obf_drain`)
    - `0121` ACPI PM: disable PCIe WAKE# before S5 on MacPro7,1 (`acpi.s5_pcie_wake`); `0122` reverts `0103`
    - `0123`-`0124` PCI PM: quirked Function recaptures its bus number after D3hot; Titan Ridge xHCI runtime PM
    - `0125` spi-intel: no stale FDATA from the hardware sequencer; skip spi-nor when the flash returns no JEDEC ID (eSPI SAF)
    - `0126` smu7: unsupported DisableEDCController is not an error (580X `edc leakage` message)
    - `0127` x86/its: core ITS thunk pages mapped ROX, written with text_poke (W^X message; `its_rox_thunks=off`)
    - `0128` usb core: peer ports by port number when the `_PLD` location is shared (`usbcore.ambiguous_location_by_portnum`)
    - `0129` lpc_ich: drop Lewisburg (TCO is behind the SMBus function)
    - `0130` sd: log the sense data and task that start the spin-up loop
    - `0131`-`0133` apfs: select CRC32; ERR_PTR dereference in `apfs_read_spaceman()`; free partial ip bitmaps. `0132`-`0133` dropped in macpro12: in APFS 0.3.22-9
    - `0134` atlantic: GSO fields on hardware LRO skbs (`suspect GRO` message)
    - `0135` audit: private ratelimit for the kauditd printk fallback
    - `0136` thermal netlink: family available in all network namespaces (irqbalance `PrivateNetwork=yes`)
    - `0137`-`0138` DCE calcs: no sclk voltage proxy on Polaris (580X at 4K60); `amdgpu.dcdebugmask=0x400000` restores it
    - `0139` amdgpu: VBIOS image from every ACPI VFCT table
    - `0140` amdgpu: resync PRT state in GMC v6/v7/v8 GART enable
  - macpro13 (`0141`-`0143`, duplicate work removed):
    - `0141` amdgpu DC: return early when the idle optimization state is unchanged (DCE logged and re-read clocks every 0.2-1 s; #80)
    - `0142` hwmon macsmc: query each ACPI sensor key once (about 1240 -> 560 SMC transactions at probe; #81)
    - `0143` ACPI EC: no burst mode on the Mac Pro 7,1 (EC acks it but never enters it; `acpi.ec_no_burst`; #82)
  - macpro14 (`0144`):
    - `0144` hwmon macsmc: skip ACPI sensors of an SMC type `read_key()` cannot decode, and log them (Tp2h `hex_` failed every read; #88)
  - macpro15: no new local patches; debug build only changes (9903, `RCU_BOOST`; #93)
- Config (`kernel/config`), from the Fedora t2linux 7.3.3-310 config:
  - Built-in cmdline `intel_iommu=on iommu=nopt pm_async=off no_console_suspend`; `LOCALVERSION=-macpro15`
  - `X86_NATIVE_CPU=y`, `NR_CPUS=64`, Intel CPU support only
  - Off: `SENSORS_APPLESMC`, `MACSMC_WDT`, Xen, Hyper-V, TDX (guest and host), VMware/VirtualBox guests, AMD-CPU drivers, laptop-vendor platform drivers, `SND_SOC`
  - Built in: `XFS_FS`, `AQTION` (AQC107), `NETCONSOLE`
  - Kept: all USB, Thunderbolt, PCI, storage, network, filesystem and GPU drivers (plug-in hardware)
  - `DRM_PANIC_SCREEN=kmsg`
  - Modules (macpro11): `APFS_FS` (read-only unless `readwrite`), `SPI_INTEL_PCI` (with `0125`), `ACPI_EC_DEBUGFS`
  - S3 debug options: see `docs/s3-debug.md`
  - Debug (macpro9+): `DEBUG_ATOMIC_SLEEP`, `DETECT_HUNG_TASK`, `WQ_WATCHDOG`, `PRINTK_CALLER`, `LOG_BUF_SHIFT=21`, IOMMU/BT/IRQ debugfs, `BRCMDBG`, `NVME_VERBOSE_ERRORS`
- Debug build: `DEBUG=1 ./kernel/build.sh` gives `-macpro15dbg` (lockdep, DMA API debug, debug objects, kmemleak, PCI/driver-core debug output, latency tracers, RCU boost; 9901 restores the hci_bcm warnings 0116 drops, 9902/9903 fix debug-only stalls). For test boots only; loader entry options in `kernel/debug/README.md`
- Output: `kernel-7.3.8_macpro15-N.fc45.x86_64.rpm`
- Status: macpro11 (0120-0140) was the default kernel from 2026-12-10 and stays installed as the backup. First boot: `tools/hwtest.sh boot` all pass; per-fix tests in progress. macpro12 (t2 `210dd28` rebase, no new local patches) built 2026-12-11 (`kernel-7.3.8_macpro12-1.fc45.x86_64.rpm`, 0 compiler warnings, config = macpro11 apart from `LOCALVERSION`), installed 2026-12-11 and set as the default kernel the same day. The #55 A one-shot entry (macpro11 + `amdgpu.dcdebugmask=0x400000`) was booted and then removed. macpro12 boot 1 (2026-12-11): `tools/bootcheck.sh` NEW 0, `tools/hwtest.sh boot` all pass; RTC uses `CLKL`, `hwclock` x20 OK; hwmon has all macpro11 labels plus 18 `GPU 1` (`TJxx`) and `PG2R`; fan writes in range accepted, above max -EINVAL, 0 releases to the SMC; `plimit` present; no "Notification lost"; boot time same as macpro11. Checks: `tools/bootcheck.sh`, `tools/hwtest.sh boot`. Results and USB-C port map in `docs/research.md`. `netconsole=` must name the NIC by MAC (built-in netconsole starts before interface renaming) macpro13 = macpro12 + `0141`-`0143` (duplicate work removed, #80-#82). Debug build `macpro13dbg` installed 2026-12-11 and is the default kernel; macpro11 is the only fallback (macpro12, macpro12dbg removed). macpro13dbg boot 1: `tools/bootcheck.sh` NEW 0, `tools/hwtest.sh boot` all pass except the 3 hci_bcm GPIO warnings 9901 restores; #79-#84 verified (issues.md). macpro14 = macpro13 + `0144` (#88); debug build `macpro14dbg` adds 9902 (#93), latency tracers and `netpoll.carrier_timeout=0` in its entry (#87). macpro14dbg boot 1 + 4 h soak (2026-12-12): bootcheck NEW 0, hwtest boot all pass except the 3 expected GPIO warnings; #87 and #88 PASS; 9902 PASS (max_checked 336 k, was 4.25 M); all soak workloads PASS; 4 RCU stalls from the kmemleak scan (#93). macpro15dbg = macpro14dbg + 9903 (kmemleak leaves the RCU read section every 4096 objects) + `RCU_BOOST`; built 2026-12-12 (0 compiler warnings), installed and set as the default kernel; not yet booted. Installed: macpro15dbg (default), macpro11 (fallback), macpro14dbg (running; dnf removes it after the reboot); macpro13dbg removed.

```
./kernel/build.sh
sudo dnf install build/linux-7.3.8/rpmbuild/RPMS/x86_64/kernel-7.3.8_macpro15-*.rpm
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
| `fixes/system/mdns-boot-capture.service` | Diagnostic for issue #73, not a fix: tcpdump of mDNS (all interfaces) from before avahi-daemon until 3 min after, to `/var/log/mdns-capture/<boot id>.pcap`. Needs `semanage fcontext -a -t netutils_tmp_t '/var/log/mdns-capture(/.*)?'` (tcpdump runs as `netutils_t`, which cannot write `var_log_t`). Enable with `systemctl enable` (WantedBy avahi-daemon) |
| `fixes/system/modprobe.d/` | Fedora's autoload blacklists (`rds`, `l2tp_*`, `batman-adv`, `floppy`). They come with `kernel-modules-extra`, which this kernel's RPM does not replace |
| `fixes/system/console-loglevel.service` | `dmesg -n 7` after plymouth, so netconsole gets more than `KERN_EMERG` |
| `fixes/system/modprobe.d/00-macpro-nvdimm-no-load-keys.conf` | `install libnvdimm` without ndctl's `ndctl load-keys` (no NVDIMMs; it ran 48x per boot, #84). Install to `/etc/modprobe.d/` |
| `fixes/system/fwupd/fwupd.conf` | `DisabledPlugins` for the MST/LSPCON/B&R/Kinetic DisplayPort plugins (they probed all 12 MPX DP AUX channels at start, #83). Install to `/etc/fwupd/` |
| `/etc/lvm/devices/system.devices` (not in repo) | Empty LVM devices file (root, 0600, `restorecon`): LVM opens no block device, so an unresponsive USB disk cannot stall `lvm2-monitor` at boot. Replaces the old `global_filter` (issue #26). LVM may rewrite it; never copy it back. A future PV needs `lvmdevices --adddev` |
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
