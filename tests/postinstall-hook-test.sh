#!/bin/sh
# platform: host-agnostic -- runs the hook against a scratch volume, with a stand-in for launchctl
# spec: docs/HOW-IT-WORKS.md "Installation" -- the postinstall retires Wowfunhappy's KQueueScanContinuePatch from whatever volume it
#       installs to, and touches the running system's jobs only when that volume is the running one
set -eu
cd "$(dirname "$0")/.."
t="$(mktemp -d "${TMPDIR:-/tmp}/postinstall-hook.XXXXXX")"; trap 'rm -rf "$t"' EXIT
fail() { echo "FAIL: $*"; exit 1; }
printf '#!/bin/sh\necho "$*" >> "%s/calls"\n[ "$1" != list ] || [ -f "%s/listed" ]\n' "$t" "$t" > "$t/launchctl"
# platform: kextstat -l -b ID prints nothing, and still exits 0, when ID is not loaded
printf '#!/bin/sh\n[ "$*" = "-l -b dev.mavergreen.ringbuoy.kext" ] || exit 1\n[ ! -f "%s/kext" ] || echo "99 0 0xffffff7f80a00000 0x9000 0x9000 dev.mavergreen.ringbuoy.kext (2612.25.1)"\n' "$t" > "$t/kextstat"
chmod +x "$t/launchctl" "$t/kextstat"; : > "$t/calls"
# spec: docs/HOW-IT-WORKS.md "Installation" -- the boot volume is ROOT empty; here its files are a scratch directory's, never this Mac's
sed -e "s|/bin/launchctl|$t/launchctl|g" -e "s|/usr/sbin/kextstat|$t/kextstat|g" -e "s|\"\$ROOT/|\"\${ROOT:-$t/boot}/|g" packaging/postinstall-hook.sh > "$t/hook"
grep -v "^ *#" "$t/hook" | grep -v -e "$t/boot" -e "launchctl load " | grep -q '/Library/' && fail "a path in the hook does not start at \$ROOT, so this test would touch this Mac: $(cat "$t/hook")"
grep -q "$t/launchctl" "$t/hook" || fail "the hook never runs /bin/launchctl, so it cannot load the daemon"
V="$t/vol"
K="$V/Library/Extensions/KQueueScanContinuePatch.kext"
D="$V/Library/LaunchDaemons/wowfunhappy.KQueueScanContinuePatch-loader.plist"
mkdir -p "$K/Contents" "$V/Library/LaunchDaemons"
echo plist > "$K/Contents/Info.plist"; echo daemon > "$D"; echo other > "$V/Library/LaunchDaemons/someone.else.plist"
ROOT="$V" sh "$t/hook" || fail "another volume: the hook failed"
[ ! -e "$K" ] && [ ! -e "$D" ] || fail "another volume: his kext or its LaunchDaemon is still there"
[ -f "$V/Library/LaunchDaemons/someone.else.plist" ] || fail "another volume: another LaunchDaemon went too"
[ ! -s "$t/calls" ] || fail "another volume: the hook ran launchctl on the running system: $(cat "$t/calls")"
ROOT="$V" sh "$t/hook" || fail "another volume: the hook failed with his kext already gone"
mkdir -p "$t/boot/Library/LaunchDaemons" "$t/boot/Library/Extensions/KQueueScanContinuePatch.kext"
bd="$t/boot/Library/LaunchDaemons/wowfunhappy.KQueueScanContinuePatch-loader.plist"; echo daemon > "$bd"
L='load -w /Library/LaunchDaemons/dev.mavergreen.ringbuoy.kext.plist'
SAY='ringbuoy: Ringbuoy is already loaded; this version takes over at the next boot'
run() { : > "$t/calls"; ROOT= sh "$t/hook" 2> "$t/err" || fail "$1: the hook failed: $(cat "$t/err")"; }
# spec: docs/HOW-IT-WORKS.md "Installation" -- -w, because uninstalling disables the job with launchctl unload -w, and launchd
#       remembers that after the plist is gone: a plain load would skip the job now and at every boot
run "first install"
grep -qx "unload $bd" "$t/calls" && [ ! -e "$bd" ] || fail "first install: his job was not unloaded and removed: $(cat "$t/calls")"
grep -qx "$L" "$t/calls" || fail "first install: launchctl ran: $(cat "$t/calls")"
! grep -q 'already loaded' "$t/err" || fail "first install: the hook said: $(cat "$t/err")"
: > "$t/listed"; : > "$t/kext"; run "update"
! grep -q -e '^load' -e '^start' "$t/calls" || fail "update: the hook started a job that has already run: $(cat "$t/calls")"
grep -qxF "$SAY" "$t/err" || fail "update: the hook said: $(cat "$t/err")"
rm "$t/kext"; run "update, job listed but its kext not loaded"
grep -qx 'start dev.mavergreen.ringbuoy.kext' "$t/calls" || fail "update, kext not loaded: launchctl ran: $(cat "$t/calls")"
! grep -q 'already loaded' "$t/err" || fail "update, kext not loaded: the hook said: $(cat "$t/err")"
rm "$t/listed"; : > "$t/kext"; run "reinstall without a restart"
grep -qx "$L" "$t/calls" || fail "reinstall: launchctl ran: $(cat "$t/calls")"
grep -qxF "$SAY" "$t/err" || fail "reinstall: the hook said: $(cat "$t/err")"
echo "postinstall-hook OK"
