# What Ringbuoy fixes

| Fix | What goes wrong without it |
|---|---|
| `kqueue_scan_restart` | a kernel panic, `invalid wait_result (3)`, set off by Chromium-based apps |
| `wait_result_prepost` | the cause of that panic; also `kevent` returning early with nothing |
| `signal_target_exit` | a kernel panic, `trying to interlock destroyed mutex`, seen with `docker` and other Go programs |
| `kqueue_stayqueued_drop` | a kernel panic, `Spinlock acquisition timed out`, when a program closes a terminal it is watching |
| `user_attach_trigger` | a lost wakeup, so a program waits forever |

[NOTICE.md](../src/kfix/NOTICE.md) credits what is ported from others.

## Its fixes

- **`user_attach_trigger`**: initial `EV_ADD` with `NOTE_TRIGGER` for `EVFILT_USER` returns success but
  loses the wake. The kernel saves input flags in `kn_sfflags`, then attach reads the cleared
  `kn_fflags`. A one-byte field displacement correction reads the saved flags. The complete 32-byte
  attach function and existing kernel UUID are guarded; delivery and locking are unchanged.
  [Source, exact offline address proof and acceptance cases](EVFILT_USER.md).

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
