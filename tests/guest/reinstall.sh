#!/bin/sh
# platform: macOS-only -- installs a pkg in the 10.9 guest right after uninstall.sh, with the old kext still in the kernel
#   usage: reinstall.sh PKG
# spec: docs/HOW-IT-WORKS.md "Installation" -- uninstalling disables the LaunchDaemon for good, and a reinstall must undo that. That
#       it also loads the kext at the next boot is after-reboot.sh's to prove; here the kernel still runs the old one
set -eu
# spec: tests/guest/install-twice.sh -- the previous install already wrote this message and it may still be in the log tail.
notices() {
  sudo -n awk -v msg='ringbuoy: Ringbuoy is already loaded; this version takes over at the next boot' \
    'index($0,msg) { n++ } END { print n+0 }' /var/log/install.log
}
before="$(notices)"
sudo -n installer -pkg "$1" -target / || { echo "FAIL: reinstalling failed"; exit 1; }
sudo -n launchctl list dev.mavergreen.ringbuoy.kext > /dev/null || { echo "FAIL: after a reinstall launchd does not have the LaunchDaemon"; exit 1; }
after="$(notices)"
[ "$after" -gt "$before" ] || { echo "FAIL: reinstall wrote no new restart notice"; exit 1; }
echo "reinstall OK"
