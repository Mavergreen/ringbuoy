/* spec: docs/HOW-IT-WORKS.md "The kext" -- each fix in turn, its site found through /mach_kernel's symbols (whose
   UUID matches the running kernel's): on 13F1911 only, unless
   the boot-arg turns it off, and only over the bytes it expects; its replacement already there means another
   kext applied it. RecaulkPatch checks and applies each fix. */
#include <sys/types.h>
#include <sys/errno.h>
#ifndef KF_HOST_TEST
#include <sys/sysctl.h>
#include <sys/param.h>
#include <sys/proc.h>
#include <sys/time.h>
#include <mach/mach_types.h>
#include <mach-o/loader.h>
#include <kern/debug.h>
#include <pexpert/pexpert.h>
#include <pexpert/i386/boot.h>
#endif
#include <string.h>
#include <stdarg.h>
#include <kpatch.h>
#if KP_ABI != 1u
#error "Review changed RecaulkPatch ABI"
#endif
#include "kfix.h"

#ifndef KF_HOST_TEST
extern int printf(const char *, ...);
extern int snprintf(char *, size_t, const char *, ...);
extern int vsnprintf(char *, size_t, const char *, va_list);
#endif


int kf_kqueue_scan_restart_state = KF_NOT_APPLIED;
int kf_wait_result_prepost_state = KF_NOT_APPLIED;
int kf_user_attach_trigger_state = KF_NOT_APPLIED;
int kf_kqueue_stayqueued_drop_state = KF_NOT_APPLIED;

static const struct {
	const struct kf_patch *patch;
	int *state;
} kf_fixes[] = {
	{ &kf_kqueue_scan_restart, &kf_kqueue_scan_restart_state },
	{ &kf_wait_result_prepost, &kf_wait_result_prepost_state },
	{ &kf_user_attach_trigger, &kf_user_attach_trigger_state },
};

static const struct {
	const struct kf_multipatch *patch;
	int *state;
} kf_multifixes[] = {
	{ &kf_kqueue_stayqueued_drop, &kf_kqueue_stayqueued_drop_state },
};

static void
kf_uuid_hex(char out[33], const uint8_t u[16])
{
	static const char h[] = "0123456789abcdef";
	for (int i = 0; i < 16; i++) {
		out[2 * i] = h[u[i] >> 4];
		out[2 * i + 1] = h[u[i] & 15];
	}
	out[32] = '\0';
}

#ifdef RINGBUOY_UUID_FLIP
#define KF_UUID_FLIP 1	/* tests/kfix-runtime-test.sh's uuid_variant: the table names another kernel */
#else
#define KF_UUID_FLIP 0
#endif

/* spec: docs/HOW-IT-WORKS.md "Reading and controlling it" -- debug.ringbuoy_why.<fix>: the last thing logged about each fix */
char kf_why_kqueue_scan_restart[KF_WHY_LEN] = "not looked at yet";
char kf_why_wait_result_prepost[KF_WHY_LEN] = "not looked at yet";
char kf_why_user_attach_trigger[KF_WHY_LEN] = "not looked at yet";
char kf_why_signal_target_exit[KF_WHY_LEN] = "not looked at yet";
char kf_why_kqueue_stayqueued_drop[KF_WHY_LEN] = "not looked at yet";
static const struct {
	const char *fix;
	char *why;
} kf_whys[] = {
	{ "kqueue_scan_restart", kf_why_kqueue_scan_restart },
	{ "wait_result_prepost", kf_why_wait_result_prepost },
	{ "user_attach_trigger", kf_why_user_attach_trigger },
	{ "signal_target_exit", kf_why_signal_target_exit },
	{ "kqueue_stayqueued_drop", kf_why_kqueue_stayqueued_drop },
};

void
kf_log(const char *fix, const char *fmt, ...)
{
	char line[256];
	va_list ap;
	va_start(ap, fmt);
	vsnprintf(line, sizeof line, fmt, ap);
	va_end(ap);
	if (fix != NULL)
		printf(KF_LOG "%s: %s\n", fix, line);
	else
		printf(KF_LOG "%s\n", line);
	for (size_t i = 0; i < sizeof kf_whys / sizeof kf_whys[0]; i++)
		if (fix == NULL || strcmp(fix, kf_whys[i].fix) == 0)
			strlcpy(kf_whys[i].why, line, KF_WHY_LEN);
}


#define KF_NFIX (sizeof kf_fixes / sizeof kf_fixes[0])
#define KF_NMULTIFIX (sizeof kf_multifixes / sizeof kf_multifixes[0])
#ifndef KF_HOST_TEST
static uint64_t
now_ms(void)
{
	struct timeval tv;
	microuptime(&tv);
	return (uint64_t)tv.tv_sec * 1000 + tv.tv_usec / 1000;
}

static void
pause_ms(unsigned ms)
{
	static int channel;
	struct timespec delay = { 0, ms * 1000000 };
	(void)msleep(&channel, NULL, PWAIT, "rbwait", &delay);
}
#endif

static int
known(const struct kp_kernel *k)
{
	static const uint8_t uuid[16] = KF_UUID_13F1911;
	if (KF_UUID_FLIP || !kf_uuid_eq(k->uuid, uuid)) {
		char hex[33];
		kf_uuid_hex(hex, k->uuid);
		kf_log(NULL, "no fixes for this kernel (UUID %s)", hex);
		return 0;
	}
	return 1;
}

static int
in_text(const struct kp_kernel *k, uint64_t base, uint64_t off, size_t len)
{
	if (base < k->text || off > UINT64_MAX - base || len > k->text_size)
		return 0;
	return base + off - k->text <= k->text_size - len;
}

/* Every enabled fix gets an initial attempt. Only a CPU readiness refusal can wait. */
static void
submit(const char *name, int *state, const struct kp_site *sites, unsigned count, uint64_t deadline)
{
	const struct kp_plan plan = { .abi = KP_ABI, .leave = KP_NEVER, .owner = "Ringbuoy",
	    .name = name, .uuid = KF_UUID_13F1911, .sites = sites, .nsites = count };
	struct kp_handle *handle = NULL;
	struct kp_result result = { 0 };
	for (;;) {
		(void)kp_apply(&plan, &handle, &result);
		if (result.state != KP_CPUS)
			break;
		uint64_t now = now_ms();
		if (now >= deadline)
			break;
		pause_ms(deadline - now < 100 ? (unsigned)(deadline - now) : 100);
		if (now_ms() >= deadline)
			break;
	}
	if (result.state == KP_APPLIED) {
		*state = KF_APPLIED;
		kf_log(name, "applied");
	} else if (result.state == KP_HELD || (result.state == KP_DIFFERS &&
	    state == &kf_kqueue_scan_restart_state && kf_kqueue_scan_restart.foreign &&
	    !memcmp((const void *)(uintptr_t)sites[0].addr, kf_kqueue_scan_restart.foreign, 30))) {
		*state = KF_FOREIGN;
		kf_log(name, "already applied (by another kext)");
	} else if (result.state == KP_CPUS) {
		kf_log(name, "refused (CPUs not ready before deadline)");
	} else {
		kf_log(name, "refused (%s)", result.why);
	}
}

static int
is_bootarg_space(char c)
{
	return c == ' ' || c == '\t' || c == '\n';
}

/* Match XNU's bsd_init.c Safe Boot check (-x) when kernel-space sysctlbyname("kern.safeboot") fails. */
static int
cmdline_safeboot(const char *cmdline)
{
	const char *s = cmdline;
	while (*s != '\0') {
		while (is_bootarg_space(*s))
			s++;
		const char *t = s;
		while (*t != '\0' && !is_bootarg_space(*t))
			t++;
		if ((size_t)(t - s) == 2 && s[0] == '-' && s[1] == 'x')
			return 1;
		s = t;
	}
	return 0;
}

void
kf_apply_all(void)
{
#ifdef KF_HOST_TEST
	const char *cmdline = test_args;
#elif defined(RINGBUOY_TEST_BACKSTOP_ONLY)
	/* the wait_result_prepost proof kit's backstop-only build (tests/kfix-wait-result-kit.sh): as if booted with the
	   escape hatch, so one boot can test the backstop alone without changing the guest's boot-args */
	const char *cmdline = "ringbuoy=-wait_result_prepost";
#else
	const char *cmdline = PE_state.bootArgs ? ((boot_args *)PE_state.bootArgs)->CommandLine : NULL;
#endif

	int safe = 0;
	size_t length = sizeof safe;
	int sb_err = sysctlbyname("kern.safeboot", &safe, &length, NULL, 0);
	if (sb_err == 0 && length == sizeof safe) {
		if (safe) {
			kf_log(NULL, "no fixes: this is a Safe Boot");
			return;
		}
	} else {
		if (cmdline == NULL) {
			kf_log(NULL, "no fixes: cannot determine Safe Boot status (sysctl err %d, len %zu, no boot-args)",
			    sb_err, length);
			return;
		}
#ifndef KF_HOST_TEST
		/* platform: on 10.9.5 (xnu-2422.115.15), kern.safeboot lacks CTLFLAG_KERN and sysctlbyname fails in kernel space */
		printf(KF_LOG "Safe Boot sysctl unavailable (err %d, len %zu); checking boot-args\n", sb_err, length);
#endif
		if (cmdline_safeboot(cmdline)) {
			kf_log(NULL, "no fixes: this is a Safe Boot");
			return;
		}
	}
	struct kp_kernel k;
	char why[128] = { 0 };
	const struct kf_multipatch *mp = kf_multifixes[0].patch;
	if (mp->nsites != 3 || strcmp(mp->sites[1].anchor, kf_kqueue_scan_restart.anchor)) {
		kf_log(NULL, "no fixes: unexpected anchor table");
		return;
	}
	/* Resolve the shared kqueue anchor once. All returned addresses are live. */
	const char *names[5 + KF_STE_NSYMS];
	uint64_t live[5 + KF_STE_NSYMS];
	for (unsigned i = 0; i < KF_NFIX; i++)
		names[i] = kf_fixes[i].patch->anchor;
	names[3] = mp->sites[0].anchor;
	names[4] = mp->sites[2].anchor;
	for (unsigned i = 0; i < KF_STE_NSYMS; i++)
		names[5+i] = kf_ste_syms[i];
	for (int pass = 0; pass < 2; pass++) {
		int err = kp_resolve(pass ? names : NULL, pass ? live : NULL, pass ? 5 + KF_STE_NSYMS : 0,
		    &k, why, sizeof why);
		if (err) {
			kf_log(NULL, "no fixes: cannot read the running kernel's symbols (%s, error %d)", why, err);
			return;
		}
		if (!known(&k))
			return;
	}
	if (!k.text || !k.text_size || k.text_size > UINT64_MAX - k.text) {
		kf_log(NULL, "no fixes: invalid kernel text bounds");
		return;
	}
	const uint64_t deadline = now_ms() + 5000;
	struct kp_site sites[3];
	static const unsigned sizes[] = { 30, 43, 32 };
	static const unsigned offsets[] = { 20, 0, 18 };
	static const unsigned writes[] = { 4, 43, 1 };
	for (unsigned i = 0; i < KF_NFIX; i++) {
		const struct kf_patch *p = kf_fixes[i].patch;
		if (kf_bootarg_disabled(cmdline, p->name)) {
			kf_log(p->name, "disabled (boot-arg)");
			continue;
		}
		if (!kf_uuid_eq(p->uuid, k.uuid) || p->len != sizes[i] || !in_text(&k, live[i], p->offset, p->len)) {
			kf_log(p->name, "refused (invalid site or kernel)");
			continue;
		}
		sites[0] = (struct kp_site){ .kind = KP_TEXT, .span = i == 1 ? KP_INTRS_OFF : KP_ONE_INSN,
		    .name = i ? p->name : "call", .addr = live[i] + p->offset, .expect = p->expect,
		    .len = i ? sizes[i] : 24, .replace = p->replace + offsets[i],
		    .write_off = offsets[i], .write_len = writes[i] };
		if (!i)
			sites[1] = (struct kp_site){ .kind = KP_TEXT, .span = KP_ONE_INSN, .name = "result",
			    .addr = sites[0].addr + 24, .expect = p->expect + 24, .len = 6,
			    .replace = p->replace + 24, .write_len = 3 };
		submit(p->name, kf_fixes[i].state, sites, i ? 1 : 2, deadline);
	}
	if (kf_bootarg_disabled(cmdline, mp->name)) {
		kf_log(mp->name, "disabled (boot-arg)");
	} else {
		const unsigned index[] = { 3, 0, 4 };
		unsigned j;
		for (j = 0; j < 3; j++) {
			const struct kf_site *s = &mp->sites[j];
			uint64_t base = live[index[j]];
			if (!in_text(&k, base, s->offset, s->len) || s->len > UINT32_MAX ||
			    s->write_off >= s->len || s->write_len > s->len - s->write_off)
				break;
			sites[j] = (struct kp_site){ .kind = KP_TEXT, .span = KP_ONE_INSN, .name = s->anchor,
			    .addr = base + s->offset, .expect = s->expect, .len = (uint32_t)s->len,
			    .replace = s->replace + s->write_off, .write_off = (uint32_t)s->write_off,
			    .write_len = (uint32_t)s->write_len };
		}
		if (j == 3 && kf_uuid_eq(mp->uuid, k.uuid))
			submit(mp->name, kf_multifixes[0].state, sites, 3, deadline);
		else
			kf_log(mp->name, "refused (invalid sites or kernel)");
	}
	const char *reason = NULL;
	if (kf_bootarg_disabled(cmdline, "signal_target_exit"))
		kf_log("signal_target_exit", "disabled (boot-arg)");
	else if (kf_signal_plan(live + 5, &k, sites, &reason))
		kf_log("signal_target_exit", "refused (%s)", reason);
	else
		submit("signal_target_exit", &kf_signal_target_exit_state, sites, 3, deadline);
}

int
kf_any_applied(void)
{
	for (unsigned i = 0; i < KF_NFIX; i++)
		if (*kf_fixes[i].state == KF_APPLIED)
			return 1;
	for (unsigned i = 0; i < KF_NMULTIFIX; i++)
		if (*kf_multifixes[i].state == KF_APPLIED)
			return 1;
	return kf_signal_target_exit_state == KF_APPLIED;
}
