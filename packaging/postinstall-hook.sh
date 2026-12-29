#!/bin/sh
# platform: host-agnostic
# spec: docs/HOW-IT-WORKS.md "Installation" -- kqueue_scan_restart replaces Wowfunhappy's KQueueScanContinuePatch, so his kext and
#       its LaunchDaemon go from any target volume. On the boot volume his job is unloaded first; a kernel his kext
#       already patched stays patched until reboot. A failure here is logged, never fatal.
_wd="$ROOT/Library/LaunchDaemons/wowfunhappy.KQueueScanContinuePatch-loader.plist"
if [ -z "$ROOT" ] && [ -f "$_wd" ]; then
  # platform: guarded macOS-only call -- only when $ROOT is empty: the boot volume, where installer runs on 10.9
  /bin/launchctl unload "$_wd" 2>/dev/null || echo "ringbuoy: could not unload $_wd" >&2
fi
rm -f "$_wd" || echo "ringbuoy: could not remove $_wd" >&2
rm -rf "$ROOT/Library/Extensions/KQueueScanContinuePatch.kext" || echo "ringbuoy: could not remove KQueueScanContinuePatch.kext" >&2
# spec: docs/HOW-IT-WORKS.md "Installation" -- shipyard's generated postinstall (stage_product --boot-kext) has already listed the
#       kext as an allowed unsigned one and restarted kextd on the boot volume
if [ -z "$ROOT" ]; then
  _id=dev.mavergreen.ringbuoy.kext
  echo "ringbuoy: restart after updating Ringbuoy or Recaulk to use the new versions" >&2
  # spec: docs/HOW-IT-WORKS.md "Installation" -- the kernel keeps a kext that has patched it, so over a running one this version waits
  # platform: guarded macOS-only call -- only when $ROOT is empty: the boot volume, where installer runs on 10.9
  _on="$(/usr/sbin/kextstat -l -b $_id 2>/dev/null | grep $_id)" || _on=
  [ -z "$_on" ] || echo "ringbuoy: Ringbuoy is already loaded; this version takes over at the next boot" >&2
  # platform: launchctl unload -w, as uninstall does, disables the job for good, plist or no plist; only load -w undoes
  #           that, so a plain load after a reinstall would load nothing, now or at any boot
  # platform: guarded macOS-only call -- only when $ROOT is empty: the boot volume, where installer runs on 10.9
  if ! /bin/launchctl list $_id >/dev/null 2>&1; then
    # platform: guarded macOS-only call -- only when $ROOT is empty: the boot volume, where installer runs on 10.9
    /bin/launchctl load -w /Library/LaunchDaemons/$_id.plist \
      || echo "ringbuoy: could not load the LaunchDaemon, so the kernel fixes may not be running; see sysctl debug.ringbuoy_why" >&2
  elif [ -z "$_on" ]; then
    # platform: guarded macOS-only call -- only when $ROOT is empty: the boot volume, where installer runs on 10.9
    /bin/launchctl start $_id || echo "ringbuoy: could not start the LaunchDaemon; it runs at the next boot" >&2
  fi
fi
