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
# platform: replay the post-reboot check with synthetic 10.9 output and no host queries.
cat > "$t/loaded" <<'LOG'
  80 1 0x0 0x1000 0x1000 dev.mavergreen.recaulk.patch (2612.30.1) <1>
  81 0 0x0 0x1000 0x1000 dev.mavergreen.ringbuoy.kext (2612.29.2) <80>
LOG
replay() (
  OLD_BOOT=old
  VER=${test_ver:-20261229.2}
  PROVIDER_VER=${test_pin:-20261230.1}
  sysctl() { case "$2" in kern.boottime) echo "${boot-new}"; return "${boot_rc:-0}" ;; kern.safeboot) echo 0 ;; *) echo 1 ;; esac; }
  signature_complaints() { :; }
  disk_bundle_version() {
    case "$1" in RecaulkPatch) echo 2612.30.1 ;; Ringbuoy) echo 2612.29.2 ;; *) return 1 ;; esac
  }
  kextstat() { cat "$t/sample"; return "${probe_exit:-0}"; }
  . tests/guest/after-reboot.sh
)
cp "$t/loaded" "$t/sample"
replay > "$t/report" || fail 'matching loaded versions refused'
if (boot=; replay) > "$t/report"; then fail 'empty boot time passed'; fi
if (boot_rc=1; replay) > "$t/report"; then fail 'failed boot query passed'; fi
if (boot=old; replay) > "$t/report"; then fail 'same boot passed'; else [ "$?" = 75 ] || fail 'lost retry status'; fi
for id in dev.mavergreen.recaulk.patch dev.mavergreen.ringbuoy.kext; do
  for change in stale missing duplicate truncated; do
    case "$change" in
      stale) sed "/$id/s/(.*)/(2512.30.1)/" "$t/loaded" ;;
      missing) grep -Fv "$id" "$t/loaded" ;;
      truncated) cat "$t/loaded"; echo " 82 0 0x0 0x1000 0x1000 $id" ;;
      duplicate) cat "$t/loaded"; grep -F "$id" "$t/loaded" ;;
    esac > "$t/sample"
    if replay > "$t/report"; then fail "$change $id passed"; fi
    grep -Fq "$id" "$t/report" || fail "no diagnostic for $change $id"
  done
done
cp "$t/loaded" "$t/sample"
if (test_ver=20261228.1; replay) > "$t/report"; then fail 'wrong Ringbuoy release passed'; fi
if (test_pin=20261228.1; replay) > "$t/report"; then fail 'wrong provider release passed'; fi
if (probe_exit=1; replay) > "$t/report"; then fail 'failed kextstat passed'; fi
echo "guest-lib OK"
