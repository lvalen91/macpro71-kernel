# Issue register

Every warning, error, failure and workaround seen on the Mac Pro 7,1, with its status. Nothing is silenced: a workaround is listed as a workaround until the cause is fixed, and an issue with no fix found stays here with the reason.

Status: **fixed** (cause fixed, verified on hardware) · **fix pending** (fix written, not yet verified) · **workaround** (symptom avoided, cause not fixed) · **open** (under investigation) · **no fix found** (investigated, reason given) · **expected** (correct behaviour, explained).

Evidence and test procedures: `docs/research.md` and the reports named per row.

## Kernel / firmware

| # | Issue | Status | Current handling | Cause / next step |
|---|---|---|---|---|
| 1 | EC `AE_TIME` x11 at 1.2-1.7 s (`_PSW` of ARPT, XGBE x2, XHC2-7; `EC._REG` x2) | fix pending | 0113 (guard 550 us, 30 ms timeout, timeout diagnostic line) on 0101; 0108 dropped in macpro10 | Hypothesis: noirq busy polling with no guard starves the T2-emulated EC. Verify on the macpro9 boot (pass: "EC noirq polling guard 550 us" and no `AE_TIME`). 0101 description ("only macOS-path AML uses the EC") is wrong: these `_PSW` paths run on Linux. macpro9 debug boot (with 0108): 0 AE_TIME, 28 early transactions max 4.2 ms. macpro10 confirms without 0108 and without EC dyndbg: `tools/hwtest.sh boot` |
| 2 | EC replies one byte behind after a timeout | open | none | `ec_poll()` restarts the transaction without draining OBF. Fix belongs with 1 |
| 3 | 0108 (no EC burst mode) | dropped (macpro10) | none | Did not change the timeouts. Replace or drop with 1. Removed; burst mode back on to test 0113 alone. Diagnostic timeout line moved into 0113 |
| 4 | Machine powers on again after S5 (Titan Ridge wake) | workaround | 0103 clears wake capability on all four Titan Ridge NHI/xHCI | Cause of the S5 wake not investigated |
| 5 | Titan Ridge xHCI loses bus number in D3cold, sends LTR/PME with RID 0000 (ACSViol + UnsupReq) | workaround | 0107 keeps the controllers out of runtime PM (always D0) | Cause in D3cold resume not fixed; costs idle power |
| 6 | `90-titan-ridge-xhci-runtime-on.rules` | removed | rule deleted from `/etc` and the repo 2026-12-10, initramfs rebuilt | Remove when macpro4 is retired. 0107 covers all kernels now installed (macpro9+). Verify: 0 Titan Ridge AER, `53:00.0` runtime_suspended_time 0 |
| 7 | spi-nor "unrecognized JEDEC id" (intel-spi) | workaround | `SPI_INTEL_PCI` off since macpro6 | Not investigated: flash may be T2-owned or the read is wrong. Needs investigation |
| 8 | Polaris/PLX AER UnsupReq burst (~40 lines) | fixed (macpro6) | 0111 (`_CRS` before `_STA`) | Phantom DSDT switch ports `DSxx` read through ARI forwarding |
| 9 | amdgpu `dc_helper.c:53` WARNING on DCE 11.2 | fixed (macpro6) | 0109 (backport) | Shared aux funcs across DCN/DCE |
| 10 | Thunderbolt "device links to tunneled native ports are missing" x4 | fixed (macpro6) | 0110 (backport) | |
| 11 | DMAR fault 03:00.0 (AQC107) | open | none (0 on macpro6 first boot, seen on earlier boots) | Intermittent; watch |
| 12 | AER corrected RxErr on 03:00.0 (AQC107) | open | none | 0-3 per boot; watch `aer_dev_correctable` |
| 13 | NVMe "completion polled" 30 s stalls | fix pending | 0118 (macpro10) | Single MSI (Count=1/8, Maskable-) shared by all queues; nvme-pci never uses INTMS/INTMC, so a completion posted during a reap raises no new MSI (INFERRED, spec + author A/B: 8 timeouts stock, 0 with INTMS/INTMC). 5 events in 3 of 31 boots (all macpro3, QID 1, ~54 s). Verify: `tools/hwtest.sh nvme 120` = 0 timeouts, then A/B with `nvme.quirks=106b:2005:^intm_reap`. Report `macpro10/nvme-review.md` |
| 14 | S3 resume hang | workaround | sleep targets masked | Cause not found (`docs/s3-debug.md`) |
| 15 | amdgpu "Failed to populate edc leakage registers" (Polaris) | open | none | SMC rejects `DisableEDCController`; consequence and fix to research |
| 16 | CPA W^X violation at boot | open | none | ITS thunk page made executable before ROX; upstream report exists, no fix |
| 17 | "usb: port power management may be unreliable" | open | none | All Titan Ridge root ports share one `_PLD` location; port peering fails. Needs ACPI/peering fix research |
| 18 | `lpc_ich` "No MFD cells added" | open | none | Lewisburg ABASE reads 0; research whether iTCO should bind |
| 19 | MMIO Stale Data, SMT vulnerable | expected | mitigation active | CPU erratum; documented |
| 20 | `integrity`: T2 Secure Boot certs not readable | expected | none | Deliberate kernel quirk for T2 |
| 35 | `t2bce_*`: "module is from the staging directory" (taint C) | expected | none | The T2 BCE drivers (keyboard, audio, VHCI) are in staging; upstreaming is the fix, tracked by t2linux |
| 36 | `ENERGY_PERF_BIAS: Set to 'normal', was 'performance'` | expected | none | Kernel resets EPB to 6 at CPU online; tuned `throughput-performance` sets it back to 0 (verified on all 48 CPUs) |
| 37 | atlantic: "Driver has suspect GRO implementation, TCP performance may be compromised" | open | none | Printed once per boot for enp3s0 (AQC107). Research whether the atlantic RX path builds oversized GRO packets and whether throughput is affected |
| 29 | APFS mount oops: NULL deref in `apfs_inode_trim_overallocation` (linux-apfs-rw#138) | workaround | `APFS_FS` off (t2 patches 8001/8002 carry the driver) | Cause not fixed; macOS volumes unreadable from Linux. Reproduce read-only with the module, then fix or report upstream |
| 40 | amdgpu `BUG: sleeping function called from invalid context` in `dcn30_clock_source_create` (W6900X, DCN 3.0), seen with `DEBUG_ATOMIC_SLEEP` (macpro9) | fix pending | 0117 (macpro10) | `dcn30_resource_construct()` runs almost its whole body inside `DC_FP_START()` (`kernel_fpu_begin`: preemption and BH off, preempt_count 0x201); `GFP_KERNEL` kzalloc in the clock source/resource constructors may sleep. Harmless unless the allocation sleeps under memory pressure. Upstream bug, present before macpro9; check amd-gfx/drm-next for a fix (allocate outside the FP section). 0117 puts only `dcn20_patch_bounding_box`/`patch_dcn30_soc_bounding_box` and `dml_init_instance` in FP sections (as dcn301/302); compiled W=1 clean. Verify: no sleeping-in-atomic BUG, W6900X outputs up |
| 41 | "IOMMU DebugFS SUPPORT HAS BEEN ENABLED" notice banner | expected | none | Printed by `INTEL_IOMMU_DEBUGFS` (macpro9 debug config). Goes away when the option is turned off |

## Radios

| # | Issue | Status | Current handling | Cause / next step |
|---|---|---|---|---|
| 21 | Bluetooth address is the ROM placeholder `AA:AA:AA:AA:AA:AA` | fix pending | 0114 | `bcm_setup()` returned before the address check on ROM firmware. 0114 reads the address from EFI `bluetoothInternalControllerInfo`. Live-tested by module reload 2026-12-10 (Apple-OUI address set, scan OK); needs a kernel build + boot |
| 22 | Bluetooth runs ROM firmware (lmp_subver 0x1111, "Patch file not found") | fix pending | 0115 | Cause: ACPI `BTRB` boot-mode strap; the non-Darwin `_CRS` calls `BTRB(One)` (ROM boot, 115200). Apple's v91 firmware is already in the controller's serial flash; macOS loads nothing at boot. The MiniDriver/Updater `.hex` files are a persistent flash programmer: never install them as `.hcd`. 0115 calls `BTRB(0)` before power-up and runs at 3000000. Live-tested 2026-12-10 (module reload + rebind): `BCM (001.016.091) build 0115`, scan OK, switchable with `hci_uart.apple_flash_boot`. Needs a kernel build + boot |
| 23 | Bluetooth UART at 115200 | fix pending | 0115 | ROM boot speed. Flash boot runs at 3000000 from power-up (no 0xfc18 needed) |
| 24 | `hci_uart_bcm`: "Unexpected ACPI gpio_int_idx", "Unexpected number of ACPI GPIOs", "No reset resource" | fix pending | 0116 | Apple `_CRS` has only the UART; power/wake are ACPI `BTPU/BTPD/BTLP` (+`BTRB`). The generic GPIO checks warned about resources that are not expected. 0116 reports the Apple path in one info line and warns only if the methods are missing. Live-tested 2026-12-10 |
| 25 | Wi-Fi P2P device creation fails (-52) | fix pending | 0119 (macpro10); NM `90-no-p2p.conf` until verified | Apple firmware rejects `p2p_da_override`. Research correct handling (feature flag from firmware caps). Root cause: `brcmf_feat_firmware_capabilities()` substring-matches "p2p" in Apple's "hp2p" (AWDL); the firmware has no Wi-Fi Direct. 0119 = Asahi `1ec4ed7d219b` (whole-name match). Verify: `iw phy phy0 info | grep -c P2P` = 0, no `brcmf_p2p` lines; then delete `90-no-p2p.conf`. Report `macpro10/brcmfmac-p2p.md` |
| 30 | Wi-Fi firmware set (BCM4364B3 `hanauma`) current and correct? | verified | none needed | 2026-12-10: `.bin`, `.clm_blob`, `.txcap_blob`, `HRPN-m/-u` nvram in `/lib/firmware/brcm` are byte-identical to the t2linux renamer output from the installed macOS 26.7.3 (25G416); all five `hanauma*.trx` variants in macOS are one image |
| 31 | Flash firmware advertises LE 1M only (ROM: LE 1M + 2M) | open | none | Measured with `btmgmt phy` in both modes. Check whether macOS shows the same PHYs with this firmware; no LE 2M in Apple's v91 build is the likely cause |
| 32 | Flash mode: one byte (0xfc) on the UART at power down, logged "Frame reassembly failed (-84)" | fix pending | 0115 | Byte captured with dyndbg on 3 rebinds; arrives after `bcm_close()` starts BT_REG_ON low. 0115 discards input during power down (debug hex dump keeps it visible) |
| 33 | "HCI Read Transmit Power Level command is advertised, but not supported" | expected | t2 9003 quirk | Tested 2026-12-10: LE Read Transmit Power (0x204b) is advertised in the supported-commands mask but rejected with status 0x01 (Unknown HCI Command) by both the ROM and the v91 flash firmware. The quirk is correct; the message states a real firmware defect |
| 42 | brcmfmac firmware info lines (`brcmf_fw_alloc_request`, `txcap_blob`, `preinit_dcmds: Firmware:`) logged at error priority | expected | none | `CONFIG_BRCMDBG` (macpro9 debug config): `brcmfmac/debug.h` defines `brcmf_info` as `brcmf_err` on purpose. Normal priority without the option |

## System

| # | Issue | Status | Current handling | Cause / next step |
|---|---|---|---|---|
| 26 | lvm2-monitor 74 s stall on empty USB card reader | workaround | LVM `global_filter` nvme0n1 only | Cause not investigated |
| 27 | Userspace 12.9 s on some boots | fix pending | `/etc/NetworkManager/dispatcher.d/04-iscsi` override (`fixes/system/04-iscsi`) | `04-iscsi` NM dispatcher reload holds `remote-fs.target` (inferred); no iSCSI in use. Confirmed: packaged script runs `reload` on an inactive `iscsi.service` (After=network-online, Before=remote-fs), the job holds `remote-fs.target`, then fails. Override uses `try-reload-or-restart` (no-op when inactive; tested live rc 0, no job). Verify: no "cannot be reloaded" line, `remote-fs.target` before `network-online.target`. Report upstream (iscsi-initiator-utils) |
| 28 | `cpu-performance.service` did nothing (`\$g`) | fixed | unit corrected 2026-12-10 | Redundant with tuned `throughput-performance` |
| 34 | Build: `git apply` warns "2 lines add whitespace errors" | fix pending | our copy of t2 `4004-HID-magicmouse-…` corrected (space before tab, lines 309-310) | Applies with `--whitespace=error-all` after the preceding series patches; confirm in build9.log; report upstream |
| 38 | Shutdown: D-Bus "Activation request for '…' failed" (Avahi, bluez, ColorManager, nm_dispatcher) and logind "Failed to acquire peer PID" | open | none | All at the end of shutdown (boot -1: 185-187 s): clients ask D-Bus to start services systemd is stopping. Identify the requesters and fix their shutdown ordering |
| 39 | `kauditd_printk_skb: N callbacks suppressed` | open | none | Audit messages rate-limited (boot -1: at shutdown, 187 s). Identify which audit events flood and whether they matter |
