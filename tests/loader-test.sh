#!/bin/sh
# platform: host-agnostic -- runs the LaunchDaemon's own command with stand-ins for sysctl and kextload
# spec: docs/HOW-IT-WORKS.md "Installation" -- the LaunchDaemon loads the kext at every boot except a Safe Boot, which is the way
#       back for a Mac a patched kernel keeps from starting
set -eu
cd "$(dirname "$0")/.."
t="$(mktemp -d "${TMPDIR:-/tmp}/loader.XXXXXX")"; trap 'rm -rf "$t"' EXIT
fail() { echo "FAIL: $*"; exit 1; }
py="$(command -v python3 || command -v python)" || fail "no python3 or python to read the plist"
"$py" - packaging/loader.plist "$t/cmd" <<'PY'
import plistlib, sys
f = open(sys.argv[1], 'rb')
d = plistlib.load(f) if hasattr(plistlib, 'load') else plistlib.readPlist(f)
assert d['Label'] == 'dev.mavergreen.ringbuoy.kext', d['Label']
assert d['RunAtLoad'] is True, 'RunAtLoad'
a = d['ProgramArguments']
assert a[:2] == ['/bin/sh', '-c'] and len(a) == 3, a
open(sys.argv[2], 'w').write(a[2])
PY
grep -q /usr/sbin/sysctl "$t/cmd" && grep -q /sbin/kextload "$t/cmd" || fail "the command names neither /usr/sbin/sysctl nor /sbin/kextload: $(cat "$t/cmd")"
sed -e "s|/usr/sbin/sysctl|$t/sysctl|g" -e "s|/sbin/kextload|$t/kextload|g" "$t/cmd" > "$t/run"
printf '#!/bin/sh\necho "$*" >> "%s/loads"\n' "$t" > "$t/kextload"
boot() { # boot SAFEBOOT: runs the daemon as a boot with kern.safeboot at that value would
  rm -f "$t/loads"; : > "$t/loads"
  printf '#!/bin/sh\n[ "$*" = "-n kern.safeboot" ] || exit 1\necho %s\n' "$1" > "$t/sysctl"
  chmod +x "$t/sysctl" "$t/kextload"
  /bin/sh "$t/run" > "$t/out" 2>&1 || fail "safeboot=$1: exit $?: $(cat "$t/out")"
}
boot 1
[ ! -s "$t/loads" ] || fail "a Safe Boot loaded the kext: $(cat "$t/loads")"
grep -qx 'Ringbuoy: not loading: Safe Boot' "$t/out" || fail "a Safe Boot said: $(cat "$t/out")"
boot 0
[ "$(cat "$t/loads")" = /Library/Extensions/Ringbuoy.kext ] || fail "a normal boot ran kextload '$(cat "$t/loads")'"
printf '#!/bin/sh\necho "original load error" >&2\nexit 17\n' > "$t/kextload"
rc=0; /bin/sh "$t/run" > "$t/out" 2>&1 || rc=$?
[ "$rc" = 17 ] && grep -q "original load error" "$t/out" && grep -q "Recaulk" "$t/out" || fail "load error hidden"
echo "loader OK"
