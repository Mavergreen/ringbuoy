# platform: macOS-only -- sent to the 10.9 guest's sh after state-lib.sh; OLD_BOOT is kern.boottime before the reboot
# spec: docs/HOW-IT-WORKS.md "Installation" -- the LaunchDaemon loads the kext at every boot
#   exit 75: the guest has not rebooted yet, so ask again
now="$(sysctl -n kern.boottime)" || { echo "FAIL: cannot read boot time"; exit 1; }
[ -n "$now" ] && [ -n "${OLD_BOOT:-}" ] || { echo "FAIL: missing boot time"; exit 1; }
[ "$now" != "$OLD_BOOT" ] || exit 75
[ "$(sysctl -n kern.safeboot)" = 0 ] || { echo "FAIL: the guest came up in Safe Boot"; exit 1; }
for _ in 1 2 3 4 5 6 7 8 9 10 11 12; do if all_applied "after a reboot" > /dev/null; then break; fi; sleep 5; done
all_applied "after a reboot" || exit 1
loaded_pair "after a reboot" || exit 1
sc="$(signature_complaints /var/log/system.log | tail -1)"
[ -z "$sc" ] || { echo "FAIL: kextd complained of its signature: $sc"; exit 1; }
echo "after-reboot OK"
