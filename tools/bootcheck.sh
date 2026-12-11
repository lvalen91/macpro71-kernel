#!/bin/bash
# SPDX-License-Identifier: GPL-2.0-only
# Boot check: every kernel warning/error and userspace error of one boot,
# mapped to docs/issues.md via tools/known-messages.txt. Unmapped = NEW.
# Usage: tools/bootcheck.sh [boot offset, default 0]. Exit 1 if anything is NEW.
set -uo pipefail
B=${1:-0}
HERE=$(cd "$(dirname "$0")" && pwd)
KNOWN=$HERE/known-messages.txt

# Kernel: priority <= 4, plus checker headers some code prints at debug
# priority with the stack at warning (lockdep "BUG: MAX_LOCKDEP_ENTRIES too low!"),
# so a report is never seen without its header.
KDBG='^(BUG:|turning off the locking correctness validator)'
kmsgs() {
	journalctl -k -b "$B" --no-pager -o json --output-fields=PRIORITY,MESSAGE |
		jq -r --arg re "$KDBG" '(.MESSAGE | if type == "array" then implode else . end) as $m
			| select((.PRIORITY | tonumber) <= 4 or ($m | test($re))) | $m'
}
msgs() {
	kmsgs
	journalctl -b "$B" -p 3 --no-pager -o cat \
		_TRANSPORT=syslog + _TRANSPORT=journal + _TRANSPORT=stdout
}

echo "== boot $B: $(journalctl -k -b "$B" -o cat --no-pager | grep -m1 -o 'Linux version [^ ]*')"
journalctl -k -b "$B" -o cat --no-pager | grep -m1 -o 'Command line: .*' | sed 's/netconsole=[^ ]*/netconsole=<set>/'

new=0
declare -A count

# Match one message (a line, or a block joined with " | ") against KNOWN.
classify() {
	local n re
	while IFS=$'\t' read -r n re; do
		[[ -z "$n" || "$n" == \#* ]] && continue
		if grep -qE -- "$re" <<<"$1"; then echo "$n"; return; fi
	done < "$KNOWN"
}

# Multi-line messages are matched as one block, so a known entry can name
# the whole report (e.g. a BUG plus a frame of its stack) and generic lines
# (stack frames, registers, banner borders) never match on their own.
# Kernel report: BUG:/WARNING:/Oops/"cut here" up to </TASK> or "end trace".
# Banner: a line of 20+ '*' up to the next such line.
REPORT_START='^(BUG:|WARNING:|Oops|-+\[ cut here \]-+)'
REPORT_END='^ *</TASK>|---\[ end trace'
BANNER='^\*{20,}$'
block=() kind=""

emit() {	# $1 = text to match; remaining args = lines to print if NEW
	local text=$1 id
	shift
	id=$(classify "$text")
	if [ -n "$id" ]; then
		count[$id]=$(( ${count[$id]:-0} + 1 ))
	else
		printf 'NEW: %s\n' "$@"
		new=$((new + 1))
	fi
}

flush() {
	[ ${#block[@]} -eq 0 ] && return
	local joined
	joined=$(printf '%s | ' "${block[@]}")
	emit "$joined" "${block[@]}"
	block=() kind=""
}

while IFS= read -r line; do
	[ -z "$line" ] && continue
	if [ -n "$kind" ]; then
		block+=("$line")
		if [ "$kind" = report ] && grep -qE -- "$REPORT_END" <<<"$line"; then flush
		elif [ "$kind" = banner ] && [ ${#block[@]} -gt 1 ] && grep -qE -- "$BANNER" <<<"$line"; then flush
		fi
		continue
	fi
	if grep -qE -- "$REPORT_START" <<<"$line"; then kind=report block=("$line"); continue; fi
	if grep -qE -- "$BANNER" <<<"$line"; then kind=banner block=("$line"); continue; fi
	emit "$line" "$line"
done < <(msgs)
flush

echo "== known (issue#: messages; a multi-line block counts once)"
for k in $(printf '%s\n' "${!count[@]}" | sort -n); do printf '  #%s: %s\n' "$k" "${count[$k]}"; done

echo "== health"
printf '  failed units: %s\n' "$(systemctl --failed --no-legend 2>/dev/null | wc -l)"
printf '  AER errors: %s\n' "$(journalctl -k -b "$B" -o cat --no-pager | grep -cE 'AER: (Corrected|Uncorrect|Multiple)|PCIe Bus Error')"
printf '  WARNING/Oops/BUG: %s\n' "$(kmsgs | grep -cE '^(WARNING:|Oops|BUG:)|kernel BUG')"
printf '  hung task / wq stall: %s\n' "$(journalctl -k -b "$B" -o cat --no-pager | grep -cE 'blocked for more than|workqueue lockup|BUG: workqueue')"
journalctl -k -b "$B" -o cat --no-pager | grep -E 'EC noirq polling guard|Bluetooth: hci0: BCM.*build|Apple: power via ACPI|BCM: Using EFI device address' | sed 's/^/  /'
[ "$B" = 0 ] && systemd-analyze 2>/dev/null | head -1 | sed 's/^/  /'

echo "== NEW: $new"
[ "$new" -eq 0 ]
