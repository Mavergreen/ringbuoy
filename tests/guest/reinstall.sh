#!/bin/sh
# platform: macOS-only -- installs a pkg in the 10.9 guest right after uninstall.sh, with the old kext still in the kernel
#   usage: reinstall.sh PKG
# spec: docs/HOW-IT-WORKS.md "Installation" -- uninstalling disables the LaunchDaemon for good, and a reinstall must undo that. That
#       it also loads the kext at the next boot is after-reboot.sh's to prove; here the kernel still runs the old one
set -eu
sudo -n installer -pkg "$1" -target / || { echo "FAIL: reinstalling failed"; exit 1; }
sudo -n launchctl list dev.mavergreen.ringbuoy.kext > /dev/null || { echo "FAIL: after a reinstall launchd does not have the LaunchDaemon"; exit 1; }
sudo -n tail -60 /var/log/install.log | grep -qF 'ringbuoy: Ringbuoy is already loaded; this version takes over at the next boot' \
  || { echo "FAIL: the reinstall did not say when it takes effect: $(sudo -n grep -i ringbuoy: /var/log/install.log | tail -5)"; exit 1; }
echo "reinstall OK"
