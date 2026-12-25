#!/bin/sh
# platform: macOS-only -- uninstalls Ringbuoy from the 10.9 guest
#   usage: uninstall.sh BUILD     BUILD: the build tree holding test-bin
# spec: docs/HOW-IT-WORKS.md "Reading and controlling it" -- uninstalling removes the kext, its LaunchDaemon and its entry in Apple's
#       exception list; the kernel stays patched, and working, until the next boot
set -eu
. "$(dirname "$0")/state-lib.sh"
ID=dev.mavergreen.ringbuoy.kext
XL=/System/Library/Extensions/AppleKextExcludeList.kext/Contents/Info.plist
grep -q "<key>$ID</key>" $XL || { echo "FAIL: before: Apple's exception list lacks $ID, so its absence later proves nothing"; exit 1; }
sudo -n /usr/local/bin/mavergreen uninstall ringbuoy || { echo "FAIL: mavergreen uninstall failed"; exit 1; }
for f in /Library/Extensions/Ringbuoy.kext /Library/LaunchDaemons/$ID.plist /usr/local/mavergreen/ringbuoy \
  "/Library/Application Support/Mavergreen/ringbuoy-updater.app"; do
  [ ! -e "$f" ] || { echo "FAIL: $f is still there"; exit 1; }
done
if grep -q "$ID" $XL; then echo "FAIL: Apple's exception list still has $ID"; exit 1; fi
if sudo -n launchctl list $ID > /dev/null 2>&1; then echo "FAIL: launchd still has $ID"; exit 1; fi
all_applied "after uninstalling" || exit 1
"$1/test-bin/kfix-runtime-test/kq" || { echo "FAIL: kevent misbehaves after uninstalling"; exit 1; }
echo "uninstall OK"
