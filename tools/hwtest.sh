#!/bin/bash
# SPDX-License-Identifier: GPL-2.0-only
# Hardware tests for the MacPro7,1 kernel. Issue numbers refer to docs/issues.md.
# Usage: tools/hwtest.sh <test> [args]
#   boot [N]        checks of boot N (default 0): every patch/fix with a pass rule
#   bt [cycles]     Bluetooth power cycles + scan (default 5)
#   hotplug         live USB/TB/AER event log while you plug ports; Ctrl-C ends
#   nvme [minutes]  fio mixed/verify/seq load on /var/tmp (100 GB files), then stall check (default 20)
#   net <host> [s]  iperf3 to <host> both directions, then DMAR/AER deltas (default 60)
#   poweroff        after a shutdown test boot: end of boot -1 and start of boot 0
# Exit 1 if any FAIL.
set -uo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
fail=0
pass() { printf '  PASS  %s\n' "$*"; }
bad()  { printf '  FAIL  %s\n' "$*"; fail=1; }
info() { printf '  INFO  %s\n' "$*"; }
chk()  { # chk <description> <actual> <expected>
	if [ "$2" = "$3" ]; then pass "$1: $2"; else bad "$1: $2 (want $3)"; fi
}
klog() { journalctl -k -b "${B:-0}" -o cat --no-pager; }
kcount() { klog | grep -cE -- "$1"; }
need() { command -v "$1" >/dev/null || { echo "needs $1 (not installed)"; exit 2; }; }

t_boot() {
	B=${1:-0}
	"$HERE/bootcheck.sh" "$B" || fail=1
	echo "== tests, boot $B: $(klog | grep -m1 -o 'Linux version [^ ]*')"
	echo "-- EC (#1-3, 0113, 0108 dropped)"
	chk "guard line" "$(kcount 'EC noirq polling guard 550 us')" 1
	chk "AE_TIME" "$(kcount 'AE_TIME')" 0
	chk "EC cmd timed out" "$(kcount 'ACPI: EC: cmd 0x[0-9a-f]+ timed out')" 0
	chk "no-burst quirk gone" "$(kcount 'not using EC burst mode')" 0
	echo "-- amdgpu (#40, 0117; 0109)"
	chk "sleeping in atomic" "$(kcount 'BUG: sleeping function called from invalid context')" 0
	chk "WARNING" "$(kcount '^WARNING:')" 0
	chk "GPUs bound to amdgpu" "$(ls /sys/bus/pci/drivers/amdgpu 2>/dev/null | grep -c '^0000:')" 2
	info "connected outputs: $(grep -l '^connected' /sys/class/drm/card*-*/status 2>/dev/null | sed 's#.*/\(card[^/]*\)/status#\1#' | tr '\n' ' ')"
	echo "-- Bluetooth (#21-24, #32; 0114-0116)"
	chk "flash firmware" "$(kcount 'Bluetooth: hci0: BCM \(001\.016\.091\) build 0115')" 1
	chk "ACPI power line" "$(kcount 'Apple: power via ACPI')" 1
	chk "GPIO warnings" "$(kcount 'Unexpected ACPI gpio_int_idx|Unexpected number of ACPI GPIOs|No reset resource')" 0
	chk "hci0 errors" "$(kcount 'hci0: .*(timeout|failed|Frame reassembly)')" 0
	if [ "$B" = 0 ]; then
		a=$(bluetoothctl show 2>/dev/null | awk '/^Controller/{print $2}')
		if [ -n "$a" ] && [ "$a" != AA:AA:AA:AA:AA:AA ]; then pass "address not the ROM placeholder"; else bad "address: ${a:-none}"; fi
		chk "powered" "$(bluetoothctl show 2>/dev/null | awk '/Powered:/{print $2}')" yes
	fi
	echo "-- Thunderbolt / PCIe (#5, #6, #8, #10, #11; 0107, 0110, 0111)"
	chk "AER errors" "$(kcount 'AER: (Corrected|Uncorrect|Multiple)|PCIe Bus Error')" 0
	chk "TB tunneled-port warning" "$(kcount 'device links to tunneled native ports are missing')" 0
	chk "DMAR faults" "$(kcount 'DMAR: \[DMA (Read|Write)')" 0
	if [ "$B" = 0 ]; then
		chk "TB domains" "$(ls /sys/bus/thunderbolt/devices | grep -c '^domain')" 4
		chk "udev rule removed" "$(ls /etc/udev/rules.d/ | grep -c titan-ridge)" 0
		chk "53:00.0 runtime suspended (ms)" "$(cat /sys/bus/pci/devices/0000:53:00.0/power/runtime_suspended_time)" 0
		info "03:00.0 RxErr: $(awk '/^RxErr/{print $2}' /sys/bus/pci/devices/0000:03:00.0/aer_dev_correctable)"
	fi
	echo "-- NVMe (#13; 0118 if present)"
	chk "completion polled" "$(kcount 'completion polled')" 0
	chk "nvme timeout/reset" "$(kcount 'nvme nvme[0-9]+: .*(timeout|resetting controller)')" 0
	[ "$B" = 0 ] && chk "intm_reap quirk active" "$(grep -c '^intm_reap$' /sys/class/nvme/nvme0/quirks 2>/dev/null)" 1
	echo "-- Wi-Fi P2P (#25; 0119 if present)"
	chk "brcmf_p2p errors" "$(kcount 'brcmf_p2p_(set_firmware|create_p2pdev).*(failed|error)')" 0
	# only interface modes + combinations; the TX/RX frame-type lists always name P2P (static mgmt_stypes)
	[ "$B" = 0 ] && chk "wiphy P2P modes" "$(iw phy phy0 info 2>/dev/null | awk '/^\tSupported interface modes:|^\tsoftware interface modes|^\tvalid interface combinations:/{f=1;next} /^\t[^\t]/{f=0} f' | grep -c P2P)" 0
	chk "wpa_supplicant p2p-dev -52" "$(journalctl -b "$B" -o cat --no-pager | grep -c 'Failed to create interface p2p-dev-')" 0
	echo "-- userspace (#27: iSCSI dispatcher override)"
	chk "iscsi reload on inactive unit" "$(journalctl -b "$B" -o cat --no-pager | grep -c 'iscsi.service: Unit cannot be reloaded because it is inactive')" 0
	if [ "$B" = 0 ]; then
		rf=$(systemctl show -P ActiveEnterTimestampMonotonic remote-fs.target)
		no=$(systemctl show -P ActiveEnterTimestampMonotonic network-online.target)
		if [ "$rf" -lt "$no" ]; then pass "remote-fs.target before network-online.target"
		else bad "remote-fs.target $((rf / 1000)) ms >= network-online.target $((no / 1000)) ms"; fi
		info "$(systemd-analyze 2>/dev/null | head -1 | sed 's/.*= //;s/^/total (firmware junk): /') | $(systemd-analyze 2>/dev/null | head -1 | grep -oE '[0-9.]+s \(userspace\)')"
	fi
}

t_bt() {
	n=${1:-5}
	since=$(date '+%F %T')
	for i in $(seq "$n"); do
		bluetoothctl power off >/dev/null; sleep 2
		bluetoothctl power on >/dev/null; sleep 3
		p=$(bluetoothctl show | awk '/Powered:/{print $2}')
		[ "$p" = yes ] && pass "cycle $i powered" || bad "cycle $i powered=$p"
	done
	c=$(timeout 12 bluetoothctl --timeout 10 scan on 2>/dev/null | grep -c 'NEW.*Device')
	[ "$c" -gt 0 ] && pass "scan: $c devices" || bad "scan: 0 devices"
	e=$(journalctl -k --since "$since" -o cat --no-pager | grep -cE 'hci0: .*(timeout|failed|Frame reassembly)')
	chk "hci0 errors during test" "$e" 0
	# btmgmt phy needs CAP_NET_ADMIN: use sudo -n, report the failure instead of an empty field
	ph=$(sudo -n btmgmt phy 2>&1 | sed 's/\x1b\[[0-9;]*m//g' | grep -iE 'selected|failed|password' | head -1)
	info "address $(bluetoothctl show | awk '/^Controller/{print $2}'), PHYs: ${ph:-btmgmt gave no output}"
}

t_hotplug() {
	echo "Plug/unplug each port; Ctrl-C to end. Pass: connect + disconnect per port, no AER/xhci errors."
	since=$(date '+%F %T')
	trap 'echo; e=$(journalctl -k --since "$since" -o cat --no-pager | grep -cE "AER:|xhci_hcd.*(error|fail)|thunderbolt.*(error|fail)"); chk "errors during test" "$e" 0; exit $fail' INT
	journalctl -kf -n0 -o short-monotonic --no-pager | grep --line-buffered -E 'usb [0-9]+-[0-9.]+: (new|USB disconnect|Product)|AER:|xhci_hcd.*(error|fail)|thunderbolt.*(error|fail|connected)'
}

t_nvme() {
	need fio
	m=${1:-20}
	since=$(date '+%F %T')
	d=/var/tmp/hwtest-nvme
	mkdir -p $d
	# load from nickaroot/t2-nvme-fix (mixed sizes + crc32c verify + sequential read); files only, never the block device
	fio --directory=$d --ioengine=io_uring --direct=1 --time_based --runtime=$((m * 60)) \
	    --name=mixed --rw=randrw --rwmixread=70 --bssplit=4k/50:16k/20:64k/20:1m/10 --iodepth=32 --size=40g \
	    --name=verify --rw=randwrite --bs=16k --iodepth=8 --size=20g --verify=crc32c --verify_backlog=4096 --verify_fatal=1 \
	    --name=seqread --rw=read --bs=1m --iodepth=8 --size=20g \
	    --output-format=json --output=$d.json >/dev/null 2>$d.err   # --output: stdout also carries job header lines
	rc=$?
	rm -rf $d
	info "max completion latency (ms): $(jq '[.jobs[] | (.read.clat_ns.max, .write.clat_ns.max)] | max / 1e6' $d.json 2>/dev/null)"
	info "quirks: $(cat /sys/class/nvme/nvme0/quirks 2>/dev/null | tr '\n' ' ')"
	chk "fio exit" "$rc" 0
	k=$(journalctl -k --since "$since" -o cat --no-pager)
	chk "completion polled" "$(grep -c 'completion polled' <<<"$k")" 0
	chk "nvme timeout/reset" "$(grep -cE 'nvme nvme[0-9]+: .*(timeout|resetting)' <<<"$k")" 0
	chk "hung task" "$(grep -c 'blocked for more than' <<<"$k")" 0
}

t_net() {
	need iperf3
	h=${1:?host}; s=${2:-60}
	r0=$(awk '/^RxErr/{print $2}' /sys/bus/pci/devices/0000:03:00.0/aer_dev_correctable)
	since=$(date '+%F %T')
	iperf3 -c "$h" -t "$s" | tail -3
	iperf3 -c "$h" -t "$s" -R | tail -3
	r1=$(awk '/^RxErr/{print $2}' /sys/bus/pci/devices/0000:03:00.0/aer_dev_correctable)
	k=$(journalctl -k --since "$since" -o cat --no-pager)
	chk "DMAR faults" "$(grep -c 'DMAR: \[DMA' <<<"$k")" 0
	chk "03:00.0 RxErr delta" "$((r1 - r0))" 0
}

t_poweroff() {
	echo "Procedure: sudo systemctl poweroff; wait 5 min; press power. Then run this."
	journalctl --list-boots --no-pager | tail -2
	e=$(journalctl -b -1 -n1 -o short-unix --no-pager | awk '{print int($1)}')
	s=$(journalctl -b 0 -o short-unix --no-pager | head -1 | awk '{print int($1)}')
	info "boot -1 ended $(date -d @"$e" +%T), boot 0 started $(date -d @"$s" +%T), off for $(( (s - e) / 60 )) min $(( (s - e) % 60 )) s"
	info "pass (#4): the gap matches when you pressed power; a gap of seconds means it woke itself"
}

t=${1:-}; shift || true
case "$t" in
	boot) t_boot "$@" ;; bt) t_bt "$@" ;; hotplug) t_hotplug ;;
	nvme) t_nvme "$@" ;; net) t_net "$@" ;; poweroff) t_poweroff ;;
	*) sed -n '3,12p' "$0"; exit 2 ;;
esac
echo "== $([ $fail = 0 ] && echo PASS || echo FAIL)"
exit $fail
