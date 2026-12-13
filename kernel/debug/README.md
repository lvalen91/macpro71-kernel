# Debug build (-macpro15dbg)

`DEBUG=1 ./build.sh [workdir]` builds `kernel-7.3.8_macpro15dbg`: the normal patch series and config, plus

- `config.fragment`: lockdep, DMA API debug, debug objects, kmemleak, DEBUG_VM/SG/NOTIFIERS/MISC, X86_DEBUG_FPU, always-on `pr_debug` for PCI and the driver core, 32 MiB log buffer. Slower than the default kernel; for test boots, not daily use.
- `patches/9901`: prints the three hci_bcm warnings that 0116 drops on Apple (expected; see issues.md #21-24).
- `patches/9902`: debugobjects hash 2^20 buckets instead of 2^14 (issue #93: chains of 4157 under load stalled the box).
- `patches/9903`: kmemleak leaves the RCU read-side section every 4096 objects, not only on `need_resched()` (issue #93: each scan stalled RCU for 65-260 s under load).
- `config.fragment` also enables the irqsoff/preempt latency tracers, RCU stall CPU-time reports and RCU priority boost (#93). The tracers add about 4 s to early boot; remove them after the macpro15dbg soak.

Loader entry options (after root/ro/netconsole):

```
netpoll.carrier_timeout=0 initcall_debug no_hash_pointers sysctl.kernel.printk_ratelimit=0 acpi.aml_debug_output=1 drm.debug=0x106
dyndbg="file drivers/acpi/ec.c +pf; module atlantic +pf"
macsmc_core.dyndbg=+pf macsmc_acpi.dyndbg=+pf macsmc_hwmon.dyndbg=+pf macsmc_power.dyndbg=+pf rtc_macsmc.dyndbg=+pf
t2bce_core.dyndbg=+pf t2bce_vhci.dyndbg=+pf thunderbolt.dyndbg=+pf hci_uart.dyndbg=+pf btbcm.dyndbg=+pf
nvme.dyndbg=+pf nvme_core.dyndbg=+pf spi_intel.dyndbg=+pf
```

| Option | Effect |
|---|---|
| `netpoll.carrier_timeout=0` | netconsole does not wait 4 s for the Ethernet link at boot (issue #87); messages before link-up are lost either way |
| `initcall_debug` | every initcall and device PM callback with its duration (boot, shutdown) |
| `no_hash_pointers` | real addresses in `%p` output |
| `sysctl.kernel.printk_ratelimit=0` | `printk_ratelimit()` callers are no longer dropped ("callbacks suppressed"). Per-callsite `*_ratelimited` and `*_once` stay limited |
| `acpi.aml_debug_output=1` | firmware AML `Debug` object writes |
| `drm.debug=0x106` | DRM driver, KMS and DP AUX messages |
| `*.dyndbg=+pf` | `pr_debug`/`dev_debug` of the project's drivers, with function names |

Console loglevel stays 7: the journal gets everything; `ignore_loglevel` would also send debug lines to fbcon/netconsole and slow boot.
