#!/bin/sh
# platform: host-agnostic -- reads kextd's messages, as 10.9 words them, from a sample log
# spec: docs/HOW-IT-WORKS.md "Installation" -- the guest scripts notice kextd refusing or warning about Ringbuoy.kext, and nothing else
set -eu
cd "$(dirname "$0")/.."
. tests/guest/state-lib.sh
t="$(mktemp -d "${TMPDIR:-/tmp}/guest-lib.XXXXXX")"; trap 'rm -rf "$t"' EXIT
fail() { echo "FAIL: $*"; exit 1; }
# platform: kext_tools 10.9 (kextd_request.c, security.c) -- a warning names the kext's path, a refusal its bundle id
cat > "$t/ours" <<'LOG'
Dec 25 12:00:01 guest com.apple.kextd[12]: WARNING - Invalid signature -67062 0xFFFFFFFFFFFEFA0A for kext "/Library/Extensions/Ringbuoy.kext"
Dec 25 12:00:02 guest com.apple.kextd[12]: ERROR: invalid signature for dev.mavergreen.ringbuoy.kext, will not load
LOG
cat > "$t/others" <<'LOG'
Dec 25 12:00:03 guest com.apple.kextd[12]: WARNING - Invalid signature -67062 0xFFFFFFFFFFFEFA0A for kext "/private/tmp/kfix-runtime.x/RingbuoyWiden.kext"
Dec 25 12:00:04 guest kernel[0]: Ringbuoy: kqueue_scan_restart: applied
LOG
[ "$(signature_complaints "$t/ours" | wc -l | tr -d ' ')" = 2 ] || fail "missed a complaint about Ringbuoy.kext: $(signature_complaints "$t/ours")"
[ -z "$(signature_complaints "$t/others")" ] || fail "took another kext's line for ours: $(signature_complaints "$t/others")"
echo "guest-lib OK"
