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
