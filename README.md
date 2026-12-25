# Ringbuoy

**This README has not been read or edited by a human.**

Fixes for bugs in the Mac OS X 10.9.5 Mavericks kernel that cause panics, hangs and lost wakeups.

- It patches the running kernel, in memory. It never changes `/mach_kernel`.
- It fixes exactly one kernel: 13F1911, the one the last 10.9.5 security update installed. On any other it does nothing.
- An update takes effect at the next restart, because a kext that has patched the kernel can't unload.
- If you suspect it of causing trouble, start in Safe Boot (hold Shift), which never loads it, and uninstall it:
  `sudo /usr/local/bin/mavergreen uninstall ringbuoy`.

Install the `.pkg` from the [latest release](https://github.com/Mavergreen/ringbuoy/releases/latest). It checks for
updates and offers them. To see what it did on your Mac:

    sysctl debug.ringbuoy_why

## The kext

`Ringbuoy.kext` (`dev.mavergreen.ringbuoy.kext`) fixes the 13F1911 kernel (xnu-2422.115.15, `LC_UUID`
8926E512-6714-34FC-B27C-6AE90EB51D5E). On any other 10.9 kernel it applies nothing and logs
`no fixes for this kernel (UUID <hex>)`. On any other Darwin it refuses to start.

It finds each site through `/mach_kernel`'s symbol table, read on a kernel thread of its own. It trusts the
result only when the live addresses of `printf` and `panic` agree on the KASLR slide and the running kernel's
UUID matches the file's. It writes only over the bytes it expects, with every CPU parked in a rendezvous, and
`CR0.WP` lifted only for the write.

## Its fixes

- **`user_attach_trigger`**: initial `EV_ADD` with `NOTE_TRIGGER` for `EVFILT_USER` returns success but
  loses the wake. The kernel saves input flags in `kn_sfflags`, then attach reads the cleared
  `kn_fflags`. A one-byte field displacement correction reads the saved flags. The complete 32-byte
  attach function and existing kernel UUID are guarded; delivery and locking are unchanged.
  [Source, exact offline address proof and acceptance cases](docs/EVFILT_USER.md).

- **`kqueue_scan_restart`**: `kqueue_scan_continue` panics `invalid wait_result (3)` when a `kevent` wait ends
  `THREAD_RESTART` (`bsd/kern/kern_event.c`, line 2167 in 13F1911). Chromium Legacy's helpers hit it
  (blueboxd/chromium-legacy#44). The fix returns `EBADF` instead, as 10.12 and later do. The program that called
  `kevent` sees `EBADF` and must cope with it: Chromium treats it as fatal, so the helper exits where the kernel
  used to panic (blueboxd/chromium-legacy#44, comment 1066959291). This fix is ported from Wowfunhappy's KQueueScanContinuePatch,
  made with krackers and declared CC-0 (gist 8212f5bea4c601ac9a6297789f232321, comment 6488041). With
  `wait_result_prepost` applied it should never fire, so it is a backstop: where the kernel would have panicked it
  prints the panic's own message, `"kqueue_scan_continue: - invalid wait_result (3)"@...kern_event.c:2167` (with no
  newline, so the system log joins it to the line after), and returns `EBADF`. His kext's silent replacement counts
  as this fix already applied.
- **`wait_result_prepost`**: the cause of that panic. `wait_queue_assert_wait64_locked` returns `THREAD_AWAKENED`
  for a wait queue set that already has a post, without storing it in the thread's `wait_result`
  (`osfmk/kern/wait_queue.c`, line 1199). `kqueue_scan` ignores the return and blocks; `thread_block`, finding
  the thread still runnable, runs `kqueue_scan_continue` with whatever the thread's previous wait left there. A
  leftover `THREAD_RESTART` (a Mach receive on a port another thread destroyed) is the panic above; a leftover
  `THREAD_TIMED_OUT` makes a `kevent` with no timeout return 0 events, and `THREAD_INTERRUPTED` makes it fail
  `EINTR`, with no signal. It takes a kqueue watching a Mach port set (`EVFILT_MACHPORT`) whose message lands
  while `kevent` is between its scan and its wait. The fix stores `THREAD_AWAKENED` before returning it, as 10.10
  does (xnu-2782.1.97). The function has no symbol, so the site is `_wait_queue_set_unlink_one+0x13e`; the 43
  bytes it rewrites test the same bits, in one comparison, to make room for the store. Found by Wowfunhappy and
  krackers (gist 8212f5bea4c601ac9a6297789f232321, comment 6490893). `tests/kfix-wait-result-kit.sh` builds the
  kit that proves it on a disposable guest: the bug reproduced without the fix, the panic turned to `EBADF` by
  the backstop alone, and neither with both. Its silent race needs no privileges: on a 12-core 10.9.5 Mac with
  only the backstop, about 25 of 14,600 untimed `kevent`s in 20 seconds returned 0 events.
- **`signal_target_exit`**: `psignal_internal` picks a thread to signal without a reference, then calls
  `thread_abort_safely` on it (`bsd/kern/kern_sig.c`). If the thread exits and is freed in between, the
  kernel panics `trying to interlock destroyed mutex`. It takes a thread asleep in the kernel, picked for a
  signal (say, a child's `SIGCHLD`) just as another thread's `exit` tears the process down; Go programs such as
  `docker`, run often, hit it every few days. The fix makes an exiting thread wait out any signal in
  flight to its process before its state is torn down. It hooks the one call to `uthread_cleanup` in
  `thread_terminate_self`: the call is retargeted, in one store, to a jump placed in the unused padding before
  `timer_call_init`. A thread in `vfork`, the one its child's signals pick, also waits out the child's. If
  DTrace's fbt could mistake a byte of that jump for a function return, which depends on where the kext lands,
  it refuses with a reason, and loading it again places it elsewhere.
- **`kqueue_stayqueued_drop`**: closing or `dup2`ing a kqueue-registered character device (notably a PTY from
  `/dev/ptmx`, whose `filt_specattach` calls `knote_markstayqueued` to set `KN_STAYQUEUED`) without first
  issuing `EV_DELETE` (as Go's runtime netpoller does) runs `knote_fdclose` -> `kqlock2knotedrop`, setting
  `KN_DROPPING` under `kqlock` without clearing `KN_STAYQUEUED` or setting `KN_DISABLED`. A concurrent
  `kevent()` -> `kqueue_scan` -> `knote_process` tests only `KN_DISABLED`, skips dequeueing because
  `KN_STAYQUEUED` is set while rewriting `kn_status`, sees `KN_DROPPING` in `kqlock2knoteuse`, returns
  `EJUSTRETURN` with `kqlock` still held, and spins forever on the same knote until `knote_drop` hits the
  12-second `Spinlock acquisition timed out` panic. Meanwhile `filt_specdetach` runs without `kqlock` and
  clears `KN_STAYQUEUED` with an unlocked non-atomic byte write (`andb`), racing with `kqlock`-protected
  `kn_status` updates (including `KN_USEWAIT` and `knote_process`'s store), and any knote that reaches
  `knote_drop` with `KN_STAYQUEUED` still set skips dequeueing before being freed (use-after-free). The fix
  rewrites 6 bytes across three coupled `13F1911` sites in a single `mp_rendezvous_no_intrs` rendezvous (after
  checking all three guarded windows, so no CPU can observe `filt_specdetach` without `knote_drop`'s
  unconditional dequeue): `knote_drop` (`_kqueue_dealloc+0x32a`, 1 byte) tests `KN_QUEUED` instead of
  `KN_STAYQUEUED | KN_QUEUED` so every queued knote is dequeued before free; `knote_process`
  (`_kqueue_scan+0x250`, 1 byte) tests `KN_DISABLED | KN_DROPPING` instead of `KN_DISABLED` alone so dropping
  knotes take the existing `inprocess` fast path without rewriting `kn_status`; and `filt_specdetach`
  (`_spec_kqfilter+0x15da`, 4 bytes, reached via `_spec_filtops`'s `f_detach`) `nop`s out the unlocked `andb`
  because every `f_detach` caller enters `knote_drop` under `kqlock` immediately afterward. This also covers
  `EVFILT_MACHPORT`, `EV_ONESHOT` with `f_touch` (`!f_isfd`) livelocks in `knote_process`, and `f_attach`
  failure drop races (Apple fixed the root cause in OS X 10.11, `xnu-3247.1.106`). XNU 10.9's pre-existing
  `kqueue_select` quirk (omitting `kn->kn_tq = &inprocessq` when `select()` or `poll()` watches a kqueue fd
  itself) is unchanged. Programs built with Recaulk avoid this bug from userspace too, on machines without this kext.

## Reading and controlling it

Its log lines begin `Ringbuoy: `:

- `<fix>: applied`;
- `<fix>: already applied (by another kext)`;
- `<fix>: refused (<reason>)`, including `refused (its writes share kernel text with <other fix>)` when a fix would
  write over, or in the same 64-byte cache line as, kernel text an earlier fix wrote or found already patched;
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
Ringbuoy removes it, and the kernel is unpatched at the next boot.

## Installation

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

## Building

`VERSION=YYYYMMDD.N sh build/build-kext.sh OUT` builds `OUT/Ringbuoy.kext` on Linux, a modern Mac or 10.9. clang22
compiles it. 10.9's loader accepts only `MH_KEXT_BUNDLE`, which clang22's lld can't write, so Mavergreen cctools' ld64
links it with `-kext`. Both are pinned in `components/`, and two builds are byte-identical.

## Tests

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

## Licence

ISC; see `LICENSE`. `src/kfix/NOTICE.md` credits what is ported from others.
