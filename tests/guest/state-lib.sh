#!/bin/sh
# platform: host-agnostic -- sourced, or sent ahead of a script, in the 10.9 guest; tests/guest-lib-test.sh sources it anywhere
# spec: docs/HOW-IT-WORKS.md "Reading and controlling it" -- all_applied LABEL: every fix's sysctl is 1
all_applied() {
  for _f in kqueue_scan_restart wait_result_prepost user_attach_trigger signal_target_exit kqueue_stayqueued_drop; do
    _v="$(sysctl -n debug.ringbuoy.$_f 2>/dev/null || echo absent)"
    [ "$_v" = 1 ] || { echo "FAIL: $1: debug.ringbuoy.$_f is $_v, want 1: $(sysctl -n debug.ringbuoy_why.$_f 2>&1)"; return 1; }
  done
}

# spec: tests/guest-lib-test.sh -- signature_complaints LOG: kextd's lines about Ringbuoy.kext's signature, by path or by
#       bundle id; never RingbuoyWiden.kext's, the test-only kext a runtime test loads unsigned
signature_complaints() {
  grep -i 'invalid signature' "$1" | grep -e 'dev\.mavergreen\.ringbuoy\.kext' -e '/Ringbuoy\.kext' || :
}

# platform: macOS-only in the guest. Host tests supply both observations.
disk_bundle_version() {
  [ -x /usr/libexec/PlistBuddy ] || return 1
  # platform: guarded macOS-only call -- checked above, replaced by fixtures on the host.
  /usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "/Library/Extensions/$1.kext/Contents/Info.plist"
}

# spec: tests/guest-lib-test.sh -- the five sysctls alone cannot identify a stale loaded pair.
loaded_pair() {
  _rows="$(kextstat -l)" || { echo "FAIL: $1: cannot list loaded extensions"; return 1; }
  for _bundle in RecaulkPatch Ringbuoy; do
    case "$_bundle" in
      RecaulkPatch) _release=$PROVIDER_VER; _id=dev.mavergreen.recaulk.patch ;;
      Ringbuoy) _release=$VER; _id=dev.mavergreen.ringbuoy.kext ;;
    esac
    # platform: Shipyard build-kext.sh maps YYYYMMDD.N to YYMM.DD.N without leading zeroes.
    _want="$(printf '%s\n' "$_release" | sed -n 's/^20\([0-9][0-9][01][0-9]\)\([0-3][0-9]\)\.\([1-9][0-9]\{0,1\}\)$/\1.\2.\3/p' | sed 's/^0*//; s/\.0\([0-9]\)\./.\1./')" || return 1
    _disk="$(disk_bundle_version "$_bundle")" || { echo "FAIL: $1: cannot read $_id version"; return 1; }
    _live="$(printf '%s\n' "$_rows" | awk -v id="$_id" '$6 == id { print "row:" $7 }')" || return 1
    if [ -z "$_want" ] || [ "$_disk" != "$_want" ] || [ "$_live" != "row:($_disk)" ]; then
      echo "FAIL: $1: $_id loaded '${_live:-absent}', installed '$_disk', expected '$_want'"
      return 1
    fi
    echo "$1: $_id loaded $_disk"
  done
}

# platform: on 10.9 the boot time can move with the clock. The session UUID stays fixed.
valid_session() {
  [ "${#1}" = 36 ] && printf '%s\n' "$1" | grep -Eiq '^[a-f0-9]{8}(-[a-f0-9]{4}){3}-[a-f0-9]{12}$'
}

# spec: tests/guest/after-reboot.sh -- exit 75 only for a confirmed unchanged boot.
new_boot() {
  now="$(sysctl -n kern.bootsessionuuid)" || { echo "FAIL: cannot read boot session"; exit 1; }
  valid_session "$now" && valid_session "${OLD_BOOT:-}" || { echo "FAIL: invalid boot session"; exit 1; }
  [ "$now" != "$OLD_BOOT" ] || exit 75
  [ "$(sysctl -n kern.safeboot)" = 0 ] || { echo "FAIL: the guest came up in Safe Boot"; exit 1; }
}
