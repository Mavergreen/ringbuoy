/* spec: docs/HOW-IT-WORKS.md "The kext" -- debug.ringbuoy.<fix> reports each fix: 0 not applied,
   1 applied by this kext, 2 already in the kernel when it looked (another kext applied it) */
#include <sys/types.h>
#include <sys/sysctl.h>
#include "kfix.h"

SYSCTL_DECL(_debug);
SYSCTL_NODE(_debug, OID_AUTO, ringbuoy, CTLFLAG_RW | CTLFLAG_LOCKED, 0, "Ringbuoy.kext");
SYSCTL_INT(_debug_ringbuoy, OID_AUTO, kqueue_scan_restart, CTLFLAG_RD | CTLFLAG_LOCKED,
    &kf_kqueue_scan_restart_state, 0, "0 not applied, 1 applied, 2 applied by another kext");
SYSCTL_INT(_debug_ringbuoy, OID_AUTO, wait_result_prepost, CTLFLAG_RD | CTLFLAG_LOCKED,
    &kf_wait_result_prepost_state, 0, "0 not applied, 1 applied");
SYSCTL_INT(_debug_ringbuoy, OID_AUTO, user_attach_trigger, CTLFLAG_RD | CTLFLAG_LOCKED,
    &kf_user_attach_trigger_state, 0, "0 not applied, 1 applied, 2 already corrected");
SYSCTL_INT(_debug_ringbuoy, OID_AUTO, signal_target_exit, CTLFLAG_RD | CTLFLAG_LOCKED,
    &kf_signal_target_exit_state, 0, "0 not applied, 1 applied");
SYSCTL_INT(_debug_ringbuoy, OID_AUTO, kqueue_stayqueued_drop, CTLFLAG_RD | CTLFLAG_LOCKED,
    &kf_kqueue_stayqueued_drop_state, 0, "0 not applied, 1 applied, 2 already applied");

/* spec: docs/HOW-IT-WORKS.md "Reading and controlling it" -- `sysctl debug.ringbuoy_why` lists every fix and what happened */
SYSCTL_NODE(_debug, OID_AUTO, ringbuoy_why, CTLFLAG_RW | CTLFLAG_LOCKED, 0, "Ringbuoy.kext, in words");
SYSCTL_STRING(_debug_ringbuoy_why, OID_AUTO, kqueue_scan_restart, CTLFLAG_RD | CTLFLAG_LOCKED,
    kf_why_kqueue_scan_restart, KF_WHY_LEN, "");
SYSCTL_STRING(_debug_ringbuoy_why, OID_AUTO, wait_result_prepost, CTLFLAG_RD | CTLFLAG_LOCKED,
    kf_why_wait_result_prepost, KF_WHY_LEN, "");
SYSCTL_STRING(_debug_ringbuoy_why, OID_AUTO, user_attach_trigger, CTLFLAG_RD | CTLFLAG_LOCKED,
    kf_why_user_attach_trigger, KF_WHY_LEN, "");
SYSCTL_STRING(_debug_ringbuoy_why, OID_AUTO, signal_target_exit, CTLFLAG_RD | CTLFLAG_LOCKED,
    kf_why_signal_target_exit, KF_WHY_LEN, "");
SYSCTL_STRING(_debug_ringbuoy_why, OID_AUTO, kqueue_stayqueued_drop, CTLFLAG_RD | CTLFLAG_LOCKED,
    kf_why_kqueue_stayqueued_drop, KF_WHY_LEN, "");

int
kf_sysctl_start(void)
{
	sysctl_register_oid(&sysctl__debug_ringbuoy);
	sysctl_register_oid(&sysctl__debug_ringbuoy_kqueue_scan_restart);
	sysctl_register_oid(&sysctl__debug_ringbuoy_wait_result_prepost);
	sysctl_register_oid(&sysctl__debug_ringbuoy_user_attach_trigger);
	sysctl_register_oid(&sysctl__debug_ringbuoy_signal_target_exit);
	sysctl_register_oid(&sysctl__debug_ringbuoy_kqueue_stayqueued_drop);
	sysctl_register_oid(&sysctl__debug_ringbuoy_why);
	sysctl_register_oid(&sysctl__debug_ringbuoy_why_kqueue_scan_restart);
	sysctl_register_oid(&sysctl__debug_ringbuoy_why_wait_result_prepost);
	sysctl_register_oid(&sysctl__debug_ringbuoy_why_user_attach_trigger);
	sysctl_register_oid(&sysctl__debug_ringbuoy_why_signal_target_exit);
	sysctl_register_oid(&sysctl__debug_ringbuoy_why_kqueue_stayqueued_drop);
	return 0;
}

void
kf_sysctl_stop(void)
{
	sysctl_unregister_oid(&sysctl__debug_ringbuoy_why_kqueue_stayqueued_drop);
	sysctl_unregister_oid(&sysctl__debug_ringbuoy_why_signal_target_exit);
	sysctl_unregister_oid(&sysctl__debug_ringbuoy_why_user_attach_trigger);
	sysctl_unregister_oid(&sysctl__debug_ringbuoy_why_wait_result_prepost);
	sysctl_unregister_oid(&sysctl__debug_ringbuoy_why_kqueue_scan_restart);
	sysctl_unregister_oid(&sysctl__debug_ringbuoy_why);
	sysctl_unregister_oid(&sysctl__debug_ringbuoy_kqueue_stayqueued_drop);
	sysctl_unregister_oid(&sysctl__debug_ringbuoy_signal_target_exit);
	sysctl_unregister_oid(&sysctl__debug_ringbuoy_user_attach_trigger);
	sysctl_unregister_oid(&sysctl__debug_ringbuoy_wait_result_prepost);
	sysctl_unregister_oid(&sysctl__debug_ringbuoy_kqueue_scan_restart);
	sysctl_unregister_oid(&sysctl__debug_ringbuoy);
}
