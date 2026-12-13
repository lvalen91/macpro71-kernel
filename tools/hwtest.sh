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
#   soak [hours] [host]  endurance: stress-ng + stressapptest + fio + cyclictest (+ iperf3 --bidir to <host>,
#                   server started over ssh) at once, sensors/lockdep sampled each minute, then kernel log,
#                   lockdep, kmemleak and bootcheck (default 4 h). Logs in /var/tmp/hwtest-soak-<time>/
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
	echo "-- SMC hwmon (#81, #88; 0142, 0144 if present)"
	chk "Tp2h ('hex_') not registered" "$(kcount 'Tp2h\): SMC type .hex_. \(2 bytes\) not supported')" 1
	if [ "$B" = 0 ]; then
		h=$(grep -l '^macsmc_hwmon$' /sys/class/hwmon/hwmon*/name | head -1 | xargs -r dirname)
		e=0; for f in "$h"/*_input; do cat "$f" >/dev/null 2>&1 || e=$((e + 1)); done
		chk "hwmon inputs failing to read" "$e" 0
	fi
	echo "-- netconsole (#87)"
	w=$(journalctl -k -b "$B" -o json --no-pager | jq -r 'select(.MESSAGE | type == "string") | select(.MESSAGE | test("not up yet, forcing it|timeout waiting for carrier")) | ._SOURCE_MONOTONIC_TIMESTAMP' | awk 'NR == 1 {a = $1} NR == 2 {printf "%d", ($1 - a) / 1000}')
	info "carrier wait (ms): ${w:-none}; netpoll.carrier_timeout=$(cat /sys/module/netpoll/parameters/carrier_timeout 2>/dev/null)"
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

# fio_load <dir> <seconds> <json>: load from nickaroot/t2-nvme-fix (mixed sizes + crc32c verify +
# sequential read, 80 GB of files); files only, never the block device
fio_load() {
	fio --directory="$1" --ioengine=io_uring --direct=1 --time_based --runtime="$2" \
	    --name=mixed --rw=randrw --rwmixread=70 --bssplit=4k/50:16k/20:64k/20:1m/10 --iodepth=32 --size=40g \
	    --name=verify --rw=randwrite --bs=16k --iodepth=8 --size=20g --verify=crc32c --verify_backlog=4096 --verify_fatal=1 \
	    --name=seqread --rw=read --bs=1m --iodepth=8 --size=20g \
	    --output-format=json --output="$3" >/dev/null   # --output: stdout also carries job header lines
}

t_nvme() {
	need fio
	m=${1:-20}
	since=$(date '+%F %T')
	d=/var/tmp/hwtest-nvme
	mkdir -p $d
	fio_load $d $((m * 60)) $d.json 2>$d.err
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

# root-only stats in one sudo call, into $P: each sudo opens a logind/pam session, and
# 7 calls a minute gave about 3000 journal lines in a 4 h soak
pstats() { P=$(sudo -n sh -c 'cat /proc/lockdep_stats; echo "== odebug"; cat /sys/kernel/debug/debug_objects/stats; echo "== lat"; cat /sys/kernel/tracing/tracing_max_latency' 2>/dev/null); }
# lockdep_stats field from $P, or "-" when lockdep is not built in
ld() { awk -F: -v k="$1" '/^== /{exit} $1 ~ "^ *"k"$" {gsub(/ /,"",$2); split($2,a,"["); print a[1]}' <<<"$P" | grep . || echo -; }
# debug_objects stats field from $P, or "-"
od() { awk -v k="$1" '/^== odebug/{f=1;next} /^== /{f=0} f && $1 == k {print $3}' <<<"$P" | grep . || echo -; }
# longest traced IRQs-off/preempt-off section so far (us) from $P, or "-"
lat() { awk '/^== lat/{if ((getline l) > 0) print l; exit}' <<<"$P" | grep . || echo -; }

t_soak() {
	need stress-ng; need stressapptest; need fio; need cyclictest; need jq
	sudo -n true || { echo "needs passwordless sudo (cyclictest, lockdep, kmemleak)"; exit 2; }
	h=${1:-4}; host=${2:-}
	S=$(awk -v h="$h" 'BEGIN{printf "%d", h * 3600}')
	o=/var/tmp/hwtest-soak-$(date +%Y%m%d-%H%M%S); mkdir -p "$o"
	since=$(date '+%F %T')
	smc=$(grep -l '^macsmc_hwmon$' /sys/class/hwmon/hwmon*/name | head -1 | xargs -r dirname)
	ct=$(grep -l '^coretemp$' /sys/class/hwmon/hwmon*/name | head -1 | xargs -r dirname)
	avail=$(awk '/MemAvailable/{print int($2/1024)}' /proc/meminfo)       # MB
	# memory per tool: 1/4 of available; 1/16 on a debug kernel, where every free goes through
	# debug objects + kmemleak and tens of GB take hours to release (issue #93)
	div=4; [ -e /proc/lockdep_stats ] && div=16
	L=$((S + 900))   # hard limit per workload: a stuck one must not hold the test (#93: 6 h overrun)
	echo "== soak ${h} h ($S s), $(uname -r), logs $o"
	r0=$(awk '/^RxErr/{print $2}' /sys/bus/pci/devices/0000:03:00.0/aer_dev_correctable)
	# kmemleak: forget old reports, no auto-scan during the load (its scan holds kmemleak_lock against
	# every free, #93); one manual scan at the end
	km=; sudo -n test -e /sys/kernel/debug/kmemleak && km=/sys/kernel/debug/kmemleak
	# kmemleak_write() reads one command per write(): send each command in its own write
	if [ -n "$km" ]; then
		sudo -n sh -c "echo scan=off > $km" || bad "kmemleak scan=off"
		pgrep -x kmemleak >/dev/null && bad "kmemleak scan thread still running"
		sudo -n sh -c "echo clear > $km"
	fi
	# tracing (#93): worst IRQs-off/preempt-off section (top-level tracer, debug builds with
	# CONFIG_PREEMPT/IRQSOFF_TRACER) and every SIGKILL with its sender (instance "soak")
	TR=/sys/kernel/tracing; lt=
	if sudo -n grep -qw preemptirqsoff $TR/available_tracers; then
		lt=preemptirqsoff
		sudo -n sh -c "echo 0 > $TR/options/function-trace; echo 1 > $TR/options/stacktrace; echo 0 > $TR/tracing_max_latency; echo $lt > $TR/current_tracer; echo 1 > $TR/tracing_on"
	fi
	sudo -n sh -c "mkdir -p $TR/instances/soak && cd $TR/instances/soak && echo 'sig == 9' > events/signal/signal_generate/filter && echo 1 > events/signal/signal_generate/enable && echo 1 > tracing_on"
	info "NVMe IRQ on CPU $(for i in /proc/irq/*/; do grep -qs nvme0q1 <(ls $i) && cat $i/effective_affinity_list; done | head -1), Ethernet IRQs on CPUs $(for i in /proc/irq/*/; do ls $i | grep -qE '^(enp3s0|eth0)' && cat $i/effective_affinity_list; done | sort -un | tr '\n' ' ')"
	pids=()
	# CPU, scheduler, IPC, VM (--vm-bytes is the total across the vm workers); --verify checks results
	timeout -k 60 $L stress-ng --cpu 16 --cpu-method all --vm 8 --vm-bytes $((avail / div))M --switch 4 --futex 4 --fork 4 \
	    --pipe 4 --sock 2 --timer 2 --mmap 4 --verify --timeout "${S}s" --metrics-brief \
	    --log-file "$o/stress-ng.log" >/dev/null 2>&1 & pids+=($!)
	# memory copy/invert with data check
	timeout -k 60 $L stressapptest -M $((avail / div)) -s "$S" -W -l "$o/stressapptest.log" >/dev/null 2>&1 & pids+=($!)
	mkdir -p /var/tmp/hwtest-soak-fio
	timeout -k 60 $L bash -c "$(declare -f fio_load); fio_load /var/tmp/hwtest-soak-fio $S $o/fio.json" 2>"$o/fio.err" & pids+=($!)
	sudo -n timeout -k 60 $L cyclictest -m -p95 --smp -i 1000 -D "$S" -q --json="$o/cyclictest.json" >/dev/null 2>&1 & pids+=($!)
	if [ -n "$host" ]; then
		need iperf3
		ha=$(ssh -G "$host" 2>/dev/null | awk '$1 == "hostname" {print $2}')   # ssh alias -> address
		ssh -n -o BatchMode=yes "$host" "timeout $((S + 300)) iperf3 -s -1" >"$o/iperf3-server.log" 2>&1 & srv=$!
		sleep 3
		timeout -k 60 $L iperf3 -c "$ha" -t "$S" -P 4 --bidir -i 60 -J >"$o/iperf3.json" 2>&1 & pids+=($!)
	fi
	stop() { kill "${pids[@]}" 2>/dev/null; sudo -n pkill -x cyclictest; pkill -x stressapptest; [ -n "${srv:-}" ] && kill "$srv" 2>/dev/null; }
	trap 'echo " interrupted"; stop' INT
	# sampler: one line per minute
	printf 'time\tload1\tmemavail_mb\tcpu_pkg_max_c\tgpu_edge_c\tfan_rpm\tld_deps\tld_chains\tld_lost\tdebug_locks\todebug_used\todebug_max_chain\todebug_max_checked\tmax_lat_us\n' >"$o/samples.tsv"
	end=$(( $(date +%s) + S ))
	while [ "$(date +%s)" -lt "$end" ] && kill -0 "${pids[0]}" 2>/dev/null; do
		pk=$(cat "$ct"/temp*_input 2>/dev/null | sort -n | tail -1)
		ge=$(for d in /sys/class/hwmon/hwmon*; do [ "$(cat $d/name)" = amdgpu ] && echo $(( $(cat $d/temp1_input) / 1000 )); done | tr '\n' '/')
		fan=$(cat "$smc"/fan[1-4]_input 2>/dev/null | tr '\n' '/')
		pstats
		printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\n' "$(date +%T)" "$(cut -d' ' -f1 /proc/loadavg)" \
		    "$(awk '/MemAvailable/{print int($2/1024)}' /proc/meminfo)" "$((pk / 1000))" \
		    "${ge%/}" "${fan%/}" \
		    "$(ld 'direct dependencies')" "$(ld 'dependency chains')" "$(ld 'dependency chain hlocks lost')" "$(ld 'debug_locks')" \
		    "$(od pool_used)" "$(od max_chain)" "$(od max_checked)" "$(lat)" >>"$o/samples.tsv"
		sleep 60
	done
	wait "${pids[0]}"; rc_sng=$?
	wait "${pids[1]}"; rc_sat=$?
	wait "${pids[2]}"; rc_fio=$?
	wait "${pids[3]}"
	[ -n "$host" ] && { wait "${pids[4]}"; rc_net=$?; kill "$srv" 2>/dev/null; }
	trap - INT
	rm -rf /var/tmp/hwtest-soak-fio
	if [ -n "$lt" ]; then
		sudo -n sh -c "echo 0 > $TR/tracing_on; cat $TR/trace > $o/latency-$lt.txt; echo nop > $TR/current_tracer"
		info "longest $lt section (us): $(sudo -n cat $TR/tracing_max_latency), trace in latency-$lt.txt"
	fi
	sudo -n sh -c "cat $TR/instances/soak/trace > $o/sigkill.txt; rmdir $TR/instances/soak"
	info "SIGKILLs traced: $(grep -c 'signal_generate' "$o/sigkill.txt") (sender = task column, sigkill.txt)"
	echo "-- workloads"
	chk "stress-ng exit" "$rc_sng" 0
	chk "stress-ng failed stressors" "$(grep -cE 'failed: [1-9]|verif.*(fail|error)' "$o/stress-ng.log")" 0
	chk "stressapptest" "$(grep -oE 'Status: [A-Z]+' "$o/stressapptest.log" | tail -1)" "Status: PASS"
	chk "fio exit (crc32c verify)" "$rc_fio" 0
	info "fio max completion latency (ms): $(jq '[.jobs[] | (.read.clat_ns.max, .write.clat_ns.max)] | max / 1e6' "$o/fio.json" 2>/dev/null)"
	info "cyclictest max latency (us): $(jq '[.thread[].max] | max' "$o/cyclictest.json" 2>/dev/null), worst-CPU avg: $(jq '[.thread[].avg] | max' "$o/cyclictest.json" 2>/dev/null)"
	if [ -n "$host" ]; then
		chk "iperf3 exit" "$rc_net" 0
		info "iperf3 Gbit/s tx/rx: $(jq -r '[.end.sum_sent.bits_per_second, .end.sum_received_bidir_reverse.bits_per_second] | map(. / 1e9 * 100 | floor / 100) | join("/")' "$o/iperf3.json" 2>/dev/null)"
		info "03:00.0 RxErr delta (#12, within BER spec): $(( $(awk '/^RxErr/{print $2}' /sys/bus/pci/devices/0000:03:00.0/aer_dev_correctable) - r0 ))"
	fi
	echo "-- thermal (#: macpro-thermald)"
	info "max CPU package C: $(cut -f4 "$o/samples.tsv" | tail -n +2 | sort -n | tail -1), max fan rpm: $(cut -f6 "$o/samples.tsv" | tail -n +2 | tr '/' '\n' | sort -n | tail -1)"
	chk "macpro-thermald" "$(systemctl is-active macpro-thermald)" active
	echo "-- kernel log since start"
	k=$(journalctl -k --since "$since" -o cat --no-pager)
	chk "WARNING/BUG/Oops" "$(grep -cE '^(WARNING:|BUG:|Oops)|kernel BUG at' <<<"$k")" 0
	chk "hung task / soft lockup / RCU stall" "$(grep -cE 'blocked for more than|soft lockup|hard LOCKUP|rcu.*(stall|detected stalls)|workqueue lockup' <<<"$k")" 0
	chk "workloads within time limit (124/137 = killed)" "$(printf '%s\n' "$rc_sng" "$rc_sat" "$rc_fio" | grep -cE '^(124|137)$')" 0
	chk "OOM kill" "$(grep -cE 'Out of memory|oom-kill' <<<"$k")" 0
	chk "MCE / EDAC" "$(grep -cE 'mce:|Machine check|EDAC .*(CE|UE)' <<<"$k")" 0
	chk "thermal throttle" "$(grep -cE 'temperature above threshold|cpu clock throttled' <<<"$k")" 0
	chk "AER / DMAR (03:00.0 correctable = #12)" "$(grep -E 'AER: (Corrected|Uncorrect|Multiple)|DMAR: \[DMA' <<<"$k" | grep -vcE 'Correctable .* from 0000:03:00\.0')" 0
	chk "nvme timeout/reset/polled" "$(grep -cE 'nvme nvme[0-9]+: .*(timeout|resetting)|completion polled' <<<"$k")" 0
	chk "EC/SMC timeouts" "$(grep -cE 'AE_TIME|EC: cmd .* timed out|macsmc.*timeout' <<<"$k")" 0
	pstats
	if [ "$(ld 'debug_locks')" != - ]; then
		echo "-- debug kernel"
		chk "lockdep debug_locks" "$(ld 'debug_locks')" 1
		chk "lockdep hlocks lost" "$(ld 'dependency chain hlocks lost')" 0
		info "lockdep direct deps $(ld 'direct dependencies'), chains $(ld 'dependency chains')"
	fi
	if [ -n "$km" ]; then
		echo scan | sudo -n tee "$km" >/dev/null         # synchronous scan
		sudo -n cat "$km" >"$o/kmemleak.txt"
		echo scan=on | sudo -n tee "$km" >/dev/null
		chk "kmemleak new objects" "$(grep -c '^unreferenced object' "$o/kmemleak.txt")" 0
	fi
	chk "failed units" "$(systemctl --failed --no-legend | wc -l)" 0
	"$HERE/bootcheck.sh" >"$o/bootcheck.txt" 2>&1 || bad "bootcheck NEW: see $o/bootcheck.txt"
	journalctl -k --since "$since" -o short-monotonic --no-pager >"$o/kernel.log"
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
	nvme) t_nvme "$@" ;; net) t_net "$@" ;; poweroff) t_poweroff ;; soak) t_soak "$@" ;;
	*) sed -n '3,15p' "$0"; exit 2 ;;
esac
echo "== $([ $fail = 0 ] && echo PASS || echo FAIL)"
exit $fail
