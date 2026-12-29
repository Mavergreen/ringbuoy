/* spec: docs/HOW-IT-WORKS.md "The kext" -- signal_target_exit: 10.9's psignal_internal picks a target thread
   (get_signalthread, check_actforsig in osfmk/kern/bsd_kern.c) without taking a reference, then calls
   thread_abort_safely on it (xnu-2422.115.4 bsd/kern/kern_sig.c:2164), all while holding the target process's
   P_LINSIGNAL (kern_sig.c:1774-1802 to 2167). If that thread exits and is freed in between, thread_abort_safely
   locks a destroyed mutex: panic "trying to interlock destroyed mutex". The fix makes an exiting thread, before its
   uthread is torn down, wait out any psignal in flight on its process: proc_signalstart then proc_signalend. It
   hooks the one call to uthread_cleanup in thread_terminate_self (thread->active is already clear there, so no
   later psignal picks it), not uthread_cleanup's entry, which thread_create_internal's failure paths reach during
   fork while holding the child's P_LINSIGNAL (osfmk/kern/thread.c:730, 766). kernel_task's threads skip it. */
#include <sys/types.h>
#include <sys/errno.h>
#include <string.h>
#include "kfix.h"
#include <kpatch.h>

extern int printf(const char *, ...);
extern int snprintf(char *, size_t, const char *, ...);

/* platform: 10.9.5 13F1911, otool -tV: _thread_terminate_self+0xf1 is
     48 8b 93 f0 02 00 00   movq 0x2f0(%rbx), %rdx   (task->bsd_info, the proc)
     48 89 df               movq %rbx, %rdi          (the task)
     e8 xx xx xx xx         callq _uthread_cleanup    (rsi, the uthread, loaded at +0xe0)
   the only call to _uthread_cleanup before _thread_sched_call */
static const uint8_t ste_before[10] = { 0x48, 0x8b, 0x93, 0xf0, 0x02, 0x00, 0x00, 0x48, 0x89, 0xdf };

/* platform: 10.9.5 13F1911, otool -tV: _uthread_cleanup+0xee reads the uthread's vfork state, which fixes
   struct uthread's offsets on this kernel (bsd/sys/user.h: uu_flag, UT_VFORK 0x02000000; uu_proc):
     f6 83 23 01 00 00 02   testb $0x2, 0x123(%rbx)   (uu_flag at 0x120, UT_VFORK)
     74 18                  je ...
     48 8b bb f8 00 00 00   movq 0xf8(%rbx), %rdi     (uu_proc) */
static const uint8_t ste_vfork_check[16] = { 0xf6, 0x83, 0x23, 0x01, 0x00, 0x00, 0x02, 0x74, 0x18, 0x48, 0x8b, 0xbb,
	0xf8, 0x00, 0x00, 0x00 };
#define STE_VFORK_CHECK_AT 0xee
#define STE_UU_FLAG 0x120
#define STE_UU_PROC 0xf8
#define STE_UT_VFORK 0x02000000

typedef void (*kf_cleanup_fn)(void *task, void *uthread, void *proc);
static kf_cleanup_fn ste_real_cleanup;
static void (*ste_signalstart)(void *proc, int locked);
static void (*ste_signalend)(void *proc, int locked);
static void *const *ste_kernproc;

/* uthread_cleanup's replacement at the hooked call: the barrier, then the kernel's own */
static void
kf_signal_handler(void *task, void *uthread, void *proc)
{
	if (proc != NULL && proc != *ste_kernproc) {
		ste_signalstart(proc, 0);
		ste_signalend(proc, 0);
	}
	/* A thread in vfork is the target psignal picks for its vfork child (p_vforkact), under the
	   child's P_LINSIGNAL, so it waits out the child's too; one at a time, never nested */
	if (uthread != NULL && (*(const int *)((const char *)uthread + STE_UU_FLAG) & STE_UT_VFORK) != 0) {
		void *child = *(void *const *)((const char *)uthread + STE_UU_PROC);
		if (child != NULL && child != proc && child != *ste_kernproc) {
			ste_signalstart(child, 0);
			ste_signalend(child, 0);
		}
	}
	ste_real_cleanup(task, uthread, proc);
}

const char *const kf_ste_syms[KF_STE_NSYMS] = {
	"_thread_terminate_self", "_thread_sched_call", "_uthread_cleanup", "_timer_call_init",
	"_proc_signalstart", "_proc_signalend", "_kernproc",
};
enum { S_FN, S_FN_END, S_CLEANUP, S_GAP_FN, S_START, S_END, S_KERNPROC };

int kf_signal_target_exit_state = KF_NOT_APPLIED;

int
kf_signal_plan(const uint64_t *v, const struct kp_kernel *k, struct kp_site *sites, const char **why)
{
	for (int i = 0; i < KF_STE_NSYMS; i++) {
		if (i == S_KERNPROC)
			continue;
		if (v[i] < k->text || v[i] - k->text >= k->text_size) {
			*why = "a function it needs lies outside the kernel's __TEXT";
			return ESRCH;
		}
	}
	if (k->text_size < STE_VFORK_CHECK_AT + sizeof ste_vfork_check ||
            v[S_CLEANUP] - k->text > k->text_size - STE_VFORK_CHECK_AT - sizeof ste_vfork_check ||
            v[S_FN_END] <= v[S_FN] || v[S_FN_END] - v[S_FN] > 4096 || v[S_GAP_FN] < k->text + 15) {
		*why = "thread_terminate_self's extent or the padding's place is not believable";
		return ESRCH;
	}
	uint64_t fn = v[S_FN], call;
	int err = kf_find_call((const uint8_t *)(uintptr_t)fn, (size_t)(v[S_FN_END] - v[S_FN]), fn, v[S_CLEANUP],
	    ste_before, sizeof ste_before, &call, why);
	if (err != 0)
		return err;
	/* the trampoline: the padding before timer_call_init, after the previous function's ret */
	uint8_t *gap = (uint8_t *)(uintptr_t)(v[S_GAP_FN] - KF_TRAMPOLINE_LEN);
	if (!kf_gap_ok(gap - 1, KF_TRAMPOLINE_LEN)) {
		*why = "the padding before timer_call_init is not a ret and 14 NOPs";
		return ESRCH;
	}
	if (memcmp((const uint8_t *)(uintptr_t)(v[S_CLEANUP] + STE_VFORK_CHECK_AT), ste_vfork_check,
	    sizeof ste_vfork_check) != 0) {
		*why = "uthread_cleanup's vfork check is not 13F1911's, so struct uthread's offsets are unknown";
		return ESRCH;
	}
	int32_t disp;
	if ((err = kf_rel32(call + 5, (uint64_t)(uintptr_t)gap, &disp)) != 0) {
		*why = "the padding is out of the call's reach";
		return err;
	}
	if (!kf_store_ok(call + 1, 4)) {
		*why = "the call's displacement straddles a cache line";
		return ESRCH;
	}
	ste_real_cleanup = (kf_cleanup_fn)(uintptr_t)(v[S_CLEANUP]);
	ste_signalstart = (void (*)(void *, int))(uintptr_t)(v[S_START]);
	ste_signalend = (void (*)(void *, int))(uintptr_t)(v[S_END]);
	ste_kernproc = (void *const *)(uintptr_t)(v[S_KERNPROC]);
	static uint8_t tr[KF_TRAMPOLINE_LEN];
	kf_trampoline(tr, (uint64_t)(uintptr_t)&kf_signal_handler);
	if (!kf_trampoline_fbt_safe(tr, gap[KF_TRAMPOLINE_LEN])) {
		*why = "this load's handler address could be taken by DTrace's fbt for a return site; reload to move it";
		return ESRCH;
	}
	/* Preserve the validated call and padding until the library has checked
	   all three ranges together, including on a retry. */
	static uint8_t old_call[15], old_gap[15];
	static int32_t replacement;
	memcpy(old_call, ste_before, sizeof ste_before);
	old_call[10] = 0xe8;
	int32_t original;
	if (kf_rel32(call + 5, v[S_CLEANUP], &original)) {
		*why = "unexpected cleanup call";
		return ESRCH;
	}
	memcpy(old_call + 11, &original, sizeof original);
	old_gap[0] = 0xc3;
	memset(old_gap + 1, 0x90, sizeof old_gap - 1);
	replacement = disp;
	sites[0] = (struct kp_site){ .kind=KP_TEXT, .span=KP_ONE_INSN, .name="call",
	    .addr=call-10, .expect=old_call, .len=sizeof old_call,
	    .replace=(const uint8_t *)&replacement, .write_off=11, .write_len=sizeof replacement };
	sites[1] = (struct kp_site){ .kind=KP_TEXT, .span=KP_UNREACHED, .name="padding",
	    .addr=(uint64_t)(uintptr_t)(gap-1), .expect=old_gap, .len=sizeof old_gap,
	    .replace=tr, .write_off=1, .write_len=sizeof tr };
	sites[2] = (struct kp_site){ .kind=KP_CHECK, .name="vfork",
	    .addr=v[S_CLEANUP]+STE_VFORK_CHECK_AT, .expect=ste_vfork_check, .len=sizeof ste_vfork_check };
	return 0;
}
