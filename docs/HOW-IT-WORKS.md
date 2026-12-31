# How Ringbuoy works

## The kext

`Ringbuoy.kext` (`dev.mavergreen.ringbuoy.kext`) fixes the 13F1911 kernel (xnu-2422.115.15, `LC_UUID`
8926E512-6714-34FC-B27C-6AE90EB51D5E). On any other 10.9 kernel it applies nothing and logs
`no fixes for this kernel (UUID <hex>)`. On any other Darwin it refuses to start.

RecaulkPatch returns live addresses and checks each fix against the running kernel.
Ringbuoy submits each fix separately. If processors are still starting, the five fixes share a
five-second retry window. Each enabled fix gets an initial attempt even after that window closes.

It patches the running kernel, in memory, and never changes `/mach_kernel`. [FIXES.md](FIXES.md) says what it fixes.

## Installation

Install the required Recaulk version first. The package checks the version before replacing files.
Restart after updating either product. Earlier fixes can remain active until restart.
Remove Ringbuoy first, restart, then remove Recaulk if nothing else requires it.
Use Shipyard 1.0.1287 or newer for dependency-aware removal.

The pkg installs `/Library/Extensions/Ringbuoy.kext`. The LaunchDaemon `dev.mavergreen.ringbuoy.kext` loads it at
every boot, except a Safe Boot. On the boot volume the postinstall loads that daemon at once, unless Ringbuoy is already
running: then the installer's log says the new version takes over at the next boot. The postinstall also
retires Wowfunhappy's KQueueScanContinuePatch, whose fix is `kqueue_scan_restart`: it unloads
`wowfunhappy.KQueueScanContinuePatch-loader` and removes that daemon and
`/Library/Extensions/KQueueScanContinuePatch.kext`. A kernel his kext already patched stays patched until reboot, and
Ringbuoy reports that fix as state 2 meanwhile.

10.9 loads an unsigned kext from `/Library/Extensions` only when its bundle id is in `OSKextSigExceptionList`, in
`/System/Library/Extensions/AppleKextExcludeList.kext/Contents/Info.plist`. Otherwise kextd logs `invalid
signature ... will not load`, unless the Mac boots with `kext-dev-mode=1`. So the package declares
`dev.mavergreen.ringbuoy.kext` with shipyard's `stage_product.sh --boot-kext`: shipyard's postinstall adds it
there at the installed version and restarts kextd so it reads the list again, and uninstalling Ringbuoy removes the
entry. This is Wowfunhappy's mechanism (gist ee66f57e5e7a04e42a7a5e2b98a10874).

An update takes effect at the next restart, because a kext that has patched the kernel can't unload.

## Reading and controlling it

Missing sysctls mean Ringbuoy did not register them. Check the boot log, Safe Boot and the installed
Recaulk version. A state of 0 means Ringbuoy registered the fix and did not apply it.

Its log lines begin `Ringbuoy: `:

- `<fix>: applied`;
- `<fix>: already applied (by another kext)`;
- `<fix>: refused (<reason>)`, including the owner when another plan claims the same location;
- `<fix>: disabled (boot-arg)`;
- `no fixes for this kernel (UUID <hex>)`;
- `not starting: this kernel is Darwin <n> ...`.

`sysctl debug.ringbuoy.<fix>` reports each fix (`kqueue_scan_restart`, `wait_result_prepost`,
`signal_target_exit`, `user_attach_trigger`, `kqueue_stayqueued_drop`): 0 not applied, 1 applied, and 2 applied by another kext (`user_attach_trigger` and `kqueue_stayqueued_drop` also recognize their corrected bytes).

`sysctl debug.ringbuoy_why` lists every fix with its last log line's words, such as `applied` or `refused (...)`,
so one command says what each fix did and why; `debug.ringbuoy_why.<fix>` reads one.

The boot-arg `ringbuoy=0` turns every fix off: `sudo nvram boot-args="ringbuoy=0"`, which replaces any boot-args you
have, then restart. `sudo nvram -d boot-args` removes them all again. `ringbuoy=-<fix>[,-<fix>]` turns off the fixes named.
A Safe Boot (hold Shift) never loads it, and if something loads it anyway it applies nothing.

Once it has applied a fix it refuses to unload, because the kernel's patched code depends on it. Uninstalling
Ringbuoy removes its files. Restart to clear the running copy. Other extensions may still apply their own fixes.

## Building

Set `RECAULK_PREFIX` to the absolute staging directory containing `share/recaulk/kernel/kpatch.h`
and `share/recaulk/version`. The build checks the header digest. The package uses the staged
version as its development minimum. Set `RECAULK_TEST_PKG` to the matching installer for local package tests.

CI needs the first compatible published Recaulk installer. Record its version and SHA-256 in
`build/recaulk.pin` on one line, separated by a space, with 64 lowercase hex digits.
For the first release with this dependency, put the same minimum version alone in
`release-notes/next/requires/recaulk`. Check that “Before you update” in the generated notes
agrees with the package requirement. Add a fresh requirement when raising that minimum.
Run `sh build/stage-provider.sh build/recaulk.pin /absolute/new/directory` to fetch and verify it.
An optional third argument supplies a local installer. Offline staging also needs Shipyard and its
pinned Stevedore cached or available through `STEVEDORE`. Set `RECAULK_PREFIX` to
the printed path and `RECAULK_PINNED=1` to recheck the installer and record its origin when packaging.

`VERSION=YYYYMMDD.N sh build/build-kext.sh OUT` builds `OUT/Ringbuoy.kext` on Linux, a modern Mac or 10.9. clang22
compiles it. 10.9's loader accepts only `MH_KEXT_BUNDLE`, which clang22's lld can't write, so Mavergreen cctools' ld64
links it with `-kext`. Both are pinned in `components/`, and two builds are byte-identical. The build itself is
shipyard's `build-kext.sh`, which Recaulk shares.

## Tests

Both disposable guests verify the same installer against the pin before installing it.
They check the installed product and bundle versions before Ringbuoy preflight.

`sh "$SHIPYARD_SCRIPTS/run-repo-tests.sh"` runs every test in `tests/`. On any host but 10.9, a test with a runtime half
only builds it; CI runs those halves on 10.9.5 guests that are thrown away afterwards. Only there are kexts loaded, with
`RINGBUOY_KEXT_LOAD=1`.

- `tests/kfix-engine-test.sh` checks the engine on synthetic bytes, and on 13F1911 checks the pinned sites in
  `/mach_kernel` by reading the file.
- `tests/kfix-runtime-test.sh` loads the kext, in two rounds that each need a fresh boot, since a patched kernel stays
  patched. `RINGBUOY_ROUND=fresh` tests the installed pkg: all five fixes apply, `kevent` still works,
  `tests/c/kfix_stayqueued_drop.c` survives concurrent stress on two or more CPUs, and the kext refuses to unload.
  `RINGBUOY_ROUND=foreign` checks that a kernel with another UUID gets no fixes, and that the kext stands down where
  Wowfunhappy's kext has already patched.
- For `signal_target_exit` it loads a test-only kext, `tests/kext/widen`, that delays the abort 5 ms, then classifies
  the thread it would abort and skips the abort if that thread is already freed. `tests/c/kfix_exit_race.c`, the race's
  minimal shape, then makes 200 such picks. Unfixed, most picked threads are already freed (182 of 200 on 13F1911);
  fixed, none are. It needs two or more CPUs: on one, the exiting thread is never freed in the window, so an unfixed
  kernel would pass too. In its mode 1 the widener calls through, and an unfixed kernel panics within seconds, the same
  panic as the field's; that check is run by hand, never in CI.
- `tests/kfix-wait-result-kit.sh` builds the kit that proves `wait_result_prepost`, run by hand because it panics an
  unfixed guest.
