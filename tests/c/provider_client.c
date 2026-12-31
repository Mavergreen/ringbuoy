/* spec: docs/HOW-IT-WORKS.md "The kext" -- scripted provider and a synthetic address space. */
#include <assert.h>
#include <stdio.h>
#include <string.h>
#include <stdint.h>
#include <errno.h>
static const char *test_args;
static int safe, safe_len = sizeof(int), failed, unknown, attempts, retry, mode;
static uint64_t elapsed;
static unsigned char image[32768];
static uint64_t now_ms(void) { return elapsed; }
static void pause_ms(unsigned n) { assert(n == 100); elapsed += n; }
static int sysctlbyname(const char *key, void *out, size_t *n, void *in, size_t len)
{
	assert(!strcmp(key, "kern.safeboot") && *n == sizeof(int) && !in && !len);
	*n = (size_t)safe_len;
	*(int *)out = safe;
	return safe < 0 ? ENOENT : 0;
}
#define KF_HOST_TEST 1
#include "../../src/kfix/apply.c"
int kf_signal_target_exit_state;
const char *const kf_ste_syms[KF_STE_NSYMS] = { "a","b","c","d","e","f","g" };
int kf_signal_plan(const uint64_t *v, const struct kp_kernel *k, struct kp_site *s, const char **reason)
{
	assert(v[0] == k->text);
	for (unsigned i = 0; i < 3; ++i)
		s[i] = (struct kp_site){ .kind = KP_CHECK, .addr = k->text + i, .expect = image + i, .len = 1 };
	(void)reason;
	return 0;
}
int kp_resolve(const char *const *names, uint64_t *live, size_t n, struct kp_kernel *k, char *why, size_t limit)
{
	*k = (struct kp_kernel){ .uuid = KF_UUID_13F1911, .text = (uintptr_t)image, .text_size = sizeof image, .slide = 4096 };
	if (unknown == (n ? 2 : 1)) k->uuid[0] ^= 1;
	if (!n) return 0;
	assert(n == 12);
	for (size_t i = 0; i < n; ++i) {
		assert(names[i]);
		live[i] = k->text;
	}
	if (failed == 1) { snprintf(why, limit, "no symbols"); return ESRCH; }
	if (failed == 2) live[0] = UINT64_MAX;
	return 0;
}
int kp_apply(const struct kp_plan *p, struct kp_handle **h, struct kp_result *r)
{
	assert(h && p->abi == KP_ABI && p->leave == KP_NEVER && !strcmp(p->owner, "Ringbuoy"));
	assert(kf_uuid_eq(p->uuid, kf_kqueue_scan_restart.uuid));
	attempts++;
	const struct kp_site *s = p->sites;
	if (!strcmp(p->name, kf_kqueue_scan_restart.name)) {
		assert(p->nsites == 2 && s->addr == (uintptr_t)image + kf_kqueue_scan_restart.offset);
		assert(s->len == 24 && s[1].addr == s->addr + 24 && s[1].len == 6);
		assert(s->write_off == 20 && s->write_len == 4 && s[1].write_off == 0 && s[1].write_len == 3);
		assert(s->span == KP_ONE_INSN && s[1].span == KP_ONE_INSN);
		assert(s->expect == kf_kqueue_scan_restart.expect && s[1].expect == s->expect + 24);
		assert(s->replace == kf_kqueue_scan_restart.replace + 20 && s[1].replace == s->replace + 4);
	} else if (!strcmp(p->name, kf_kqueue_stayqueued_drop.name)) {
		assert(p->nsites == 3);
		for (int i = 0; i < 3; ++i) {
			const struct kf_site *t = &kf_kqueue_stayqueued_drop.sites[i];
			assert(s[i].addr == (uintptr_t)image + t->offset && s[i].len == t->len);
			assert(s[i].expect == t->expect && s[i].replace == t->replace + t->write_off);
			assert(s[i].write_off == t->write_off && s[i].write_len == t->write_len && s[i].span == KP_ONE_INSN);
		}
	} else if (!strcmp(p->name, "signal_target_exit")) {
		assert(p->nsites == 3);
		for (unsigned i = 0; i < 3; ++i) {
			assert(s[i].kind == KP_CHECK && s[i].addr == (uintptr_t)image + i);
			assert(s[i].expect == image + i && s[i].len == 1 && !s[i].write_len);
		}
	} else {
		int wait = !strcmp(p->name, kf_wait_result_prepost.name);
		const struct kf_patch *t = wait ? &kf_wait_result_prepost : &kf_user_attach_trigger;
		assert(!strcmp(t->name, p->name) && p->nsites == 1 && s->addr == (uintptr_t)image + t->offset);
		assert(s->len == t->len && s->expect == t->expect && s->replace == t->replace + (wait ? 0 : 18));
		assert(s->write_off == (wait ? 0u : 18u) && s->write_len == (wait ? 43u : 1u));
		assert(s->span == (wait ? KP_INTRS_OFF : KP_ONE_INSN));
	}
	r->state = attempts <= retry ? KP_CPUS : (mode < 0 ? (attempts == 1 ? KP_APPLIED : KP_CLASH) : mode);
	strcpy(r->why, "held by other product");
	return r->state == KP_APPLIED ? 0 : EBUSY;
}
static void run(int state, int retries, const char *args)
{
	for (int i = 0; i < 3; i++) *kf_fixes[i].state = 0;
	kf_signal_target_exit_state = kf_kqueue_stayqueued_drop_state = 0;
	attempts = elapsed = 0;
	mode = state;
	retry = retries;
	test_args = args;
	kf_apply_all();
}
int main(void)
{
	for (safe = -1; safe <= 1; safe += 2) { run(KP_APPLIED,0,NULL); assert(!attempts); }
	safe = -1;
	run(KP_APPLIED,0,"-x"); assert(!attempts);
	run(KP_APPLIED,0,"-v\t-x"); assert(!attempts);
	run(KP_APPLIED,0,"-x -v"); assert(!attempts);
	run(KP_APPLIED,0,"-v -x foo"); assert(!attempts);
	run(KP_APPLIED,0,""); assert(attempts == 5 && kf_any_applied());
	run(KP_APPLIED,0,"-v -xy foo-x ringbuoy=1"); assert(attempts == 5 && kf_any_applied());
	safe = 0; safe_len = 0;
	run(KP_APPLIED,0,NULL); assert(!attempts);
	run(KP_APPLIED,0,"-x"); assert(!attempts);
	run(KP_APPLIED,0,"-v"); assert(attempts == 5 && kf_any_applied());
	safe_len = sizeof(int);
	for (unknown = 1; unknown <= 2; unknown++) { run(KP_APPLIED,0,NULL); assert(!attempts); }
	unknown = 0;
	failed = 1; run(KP_APPLIED,0,NULL); assert(!attempts);
	failed = 2; run(KP_HELD,0,NULL); assert(attempts == 3 && !kf_any_applied());
	failed = 0;
	run(KP_APPLIED,0,"ringbuoy=0"); assert(!attempts);
	run(KP_HELD,0,"ringbuoy=-user_attach_trigger"); assert(attempts == 4 && !kf_any_applied() && !kf_user_attach_trigger_state);
	run(KP_APPLIED,2,NULL); assert(attempts == 7 && elapsed == 200 && kf_any_applied());
	run(KP_CPUS,0,NULL); assert(attempts == 54 && elapsed == 5000 && !kf_any_applied());
	run(-1,0,NULL); assert(attempts == 5 && kf_any_applied() && strstr(kf_why_signal_target_exit,"other product"));
	unsigned char *a = image + kf_kqueue_scan_restart.offset;
	memcpy(a,kf_kqueue_scan_restart.foreign,30);
	run(KP_DIFFERS,0,NULL); assert(kf_kqueue_scan_restart_state == KF_FOREIGN && !kf_any_applied());
	for (int i = 0; i < 30; i++) {
		a[i] ^= 1;
		run(KP_DIFFERS,0,NULL); assert(!kf_kqueue_scan_restart_state);
		a[i] ^= 1;
	}
	puts("provider client OK");
	return 0;
}
