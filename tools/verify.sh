#!/bin/bash
# End-to-end test: set the hard-mute bit by hand, load the module, confirm it is
# cleared.
#
# Requires ec_sys, which is only used to create the test condition and to read
# back the result. On distributions without ec_sys this test cannot run; there,
# rely on dmesg and on actually listening to the speakers.
#
# The speakers are muted for a few seconds. Fully reversible.
set -uo pipefail

MOD=thinkpad_x14_speaker_unmute
IO=/sys/kernel/debug/ec/ec0/io
OFF=59            # 0x3b
KO="$(cd "$(dirname "$0")/../src" && pwd)/${MOD}.ko"

[ "$(id -u)" -eq 0 ] || { echo "root privileges required" >&2; exit 1; }

rd() { dd if=$IO bs=1 skip=$OFF count=1 2>/dev/null | od -An -tx1 | tr -d ' '; }
wr() { printf "$(printf '\\x%02x' "$1")" | dd of=$IO bs=1 seek=$OFF count=1 conv=notrunc 2>/dev/null; }

load()   { [ -f "$KO" ] && insmod "$KO" || modprobe "$MOD"; }
unload() { rmmod "$MOD" 2>/dev/null || true; }

rmmod ec_sys 2>/dev/null
modprobe ec_sys write_support=1 || { echo "ec_sys unavailable, cannot run this test" >&2; exit 1; }

unload
orig=$((0x$(rd)))
fail=0

echo "### Case 1: hard-mute bit set -> the module should clear it"
wr $((orig | 1)); sleep 1
echo "  before load: EC[0x3b] = 0x$(rd)"
dmesg -C >/dev/null
load; sleep 1
after=$(rd)
echo "  after load:  EC[0x3b] = 0x$after"
dmesg | grep "$MOD" | sed 's/^\[[^]]*\] /  dmesg: /'
if [ $((0x$after & 1)) -eq 0 ]; then echo "  [PASS]"; else echo "  [FAIL]"; fail=1; fi
unload

echo
echo "### Case 2: hard-mute bit already clear -> the module should skip"
dmesg -C >/dev/null
load; sleep 1
dmesg | grep "$MOD" | sed 's/^\[[^]]*\] /  dmesg: /'
if dmesg | grep -q "already clear"; then echo "  [PASS]"; else echo "  [FAIL]"; fail=1; fi
unload

echo
echo "### Restoring"
wr $((orig & ~1)); sleep 1
echo "  EC[0x3b] = 0x$(rd)"
rmmod ec_sys 2>/dev/null; modprobe ec_sys 2>/dev/null

echo
[ $fail -eq 0 ] && echo "All cases passed." || { echo "Some cases failed." >&2; exit 1; }
