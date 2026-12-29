/* spec: docs/HOW-IT-WORKS.md "The kext" -- what kmod.c and the fixes share; all of it stays private */
#ifndef RINGBUOY_H
#define RINGBUOY_H
#define KF_LOG "Ringbuoy: "
#include "engine.h"
/* platform: 10.9.5 13F1911's kernel (xnu-2422.115.15): LC_UUID 8926E512-6714-34FC-B27C-6AE90EB51D5E */
#define KF_UUID_13F1911 { 0x89, 0x26, 0xe5, 0x12, 0x67, 0x14, 0x34, 0xfc, 0xb2, 0x7c, 0x6a, 0xe9, 0x0e, 0xb5, 0x1d, 0x5e }
extern const struct kf_patch kf_kqueue_scan_restart;
extern int kf_kqueue_scan_restart_state;
extern const struct kf_patch kf_wait_result_prepost;
extern int kf_wait_result_prepost_state;
extern const struct kf_patch kf_user_attach_trigger;
extern int kf_user_attach_trigger_state;
extern const struct kf_multipatch kf_kqueue_stayqueued_drop;
extern int kf_kqueue_stayqueued_drop_state;

#define KF_STE_NSYMS 7
extern const char *const kf_ste_syms[KF_STE_NSYMS];
extern int kf_signal_target_exit_state;
struct kp_kernel;
struct kp_site;
int kf_signal_plan(const uint64_t *, const struct kp_kernel *, struct kp_site *, const char **);
void kf_apply_all(void);
/* spec: docs/HOW-IT-WORKS.md "Reading and controlling it" -- logs "Ringbuoy: <fix>: <what>", or the line alone for a
   NULL fix, and makes <what> (or the line) that fix's (or every fix's) debug.ringbuoy_why */
#define KF_WHY_LEN 160
void kf_log(const char *fix, const char *fmt, ...) __attribute__((format(printf, 2, 3)));
extern char kf_why_kqueue_scan_restart[KF_WHY_LEN];
extern char kf_why_wait_result_prepost[KF_WHY_LEN];
extern char kf_why_user_attach_trigger[KF_WHY_LEN];
extern char kf_why_signal_target_exit[KF_WHY_LEN];
extern char kf_why_kqueue_stayqueued_drop[KF_WHY_LEN];
int kf_any_applied(void);
int kf_sysctl_start(void);
void kf_sysctl_stop(void);
#endif
