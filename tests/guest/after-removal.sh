# platform: macOS-only -- send after state-lib.sh on an isolated 10.9 guest, with OLD_BOOT from before the removal restart
# spec: docs/HOW-IT-WORKS.md "Installation" -- uninstall removes the files immediately, live state disappears after restart.
new_boot || exit 1
[ "$(sysctl -n kern.osversion)" = 13F1911 ] || { echo "FAIL: unexpected guest build"; exit 1; }
rows="$(kextstat -l)" || { echo "FAIL: cannot read loaded extensions"; exit 1; }
printf '%s\n' "$rows" | awk '
  $6 == "com.apple.kpi.bsd" { seen=1 }
  $6 == "dev.mavergreen.ringbuoy.kext" { loaded=1 }
  END { exit (!seen || loaded) }
' || { echo "FAIL: missing BSD control or Ringbuoy still loaded"; exit 1; }
for node in debug.ringbuoy debug.ringbuoy_why; do
  for fix in kqueue_scan_restart wait_result_prepost user_attach_trigger signal_target_exit kqueue_stayqueued_drop; do
    key="$node.$fix"
    if reply="$(LC_ALL=C sysctl -n "$key" 2>&1)"; then
      echo "FAIL: $key still exists after removal"
      exit 1
    fi
    case "$reply" in
      *"unknown oid"*"$key"*|*"unknown name"*"$key"*|*"second level name ${node#debug.} in $key is invalid"*) ;;
      *) echo "FAIL: cannot verify absence of $key: $reply"; exit 1 ;;
    esac
  done
done
echo "after-removal OK"
