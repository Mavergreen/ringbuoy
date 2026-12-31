#!/bin/sh
# platform: macOS-only -- installs a pkg in the 10.9 guest, twice
#   usage: install-twice.sh PKG
# spec: docs/HOW-IT-WORKS.md "Installation" -- the first install loads the kext at once; an update succeeds while the kext runs, leaves
#       it running, and tells the installer's log when the new one starts
set -eu
. "$(dirname "$0")/state-lib.sh"
. "$(dirname "$0")/../../build/check-provider.sh"
read_provider_pin "$(dirname "$0")/../../build/recaulk.pin"
PROVIDER_VER=$version
LOG=/var/log/install.log
SAY='ringbuoy: Ringbuoy is already loaded; this version takes over at the next boot'
said() { sudo -n grep -cF "$SAY" $LOG || :; }
sudo -n installer -pkg "$1" -target / || { echo "FAIL: the first install failed"; exit 1; }
# platform: launchctl load returns before the job's kextload has finished
for _ in 1 2 3 4 5 6 7 8 9 10; do if all_applied "first install" > /dev/null; then break; fi; sleep 2; done
all_applied "first install" || exit 1
loaded_pair "first install" || exit 1
[ "$(said)" = 0 ] || { echo "FAIL: the first install said the kext was already loaded"; exit 1; }
sudo -n installer -pkg "$1" -target / || { echo "FAIL: installing over a loaded kext failed"; exit 1; }
all_applied "update" || exit 1
[ "$(said)" = 1 ] || { echo "FAIL: the update did not say when it takes effect: $(sudo -n grep -i ringbuoy $LOG | tail -5)"; exit 1; }
/usr/local/bin/mavergreen check || { echo "FAIL: mavergreen check"; exit 1; }
echo "install-twice OK"
