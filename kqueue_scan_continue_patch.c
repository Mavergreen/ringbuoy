#include <IOKit/IOLib.h>
#include <mach-o/loader.h>

//Copied from github.com/leiless/ksymresolver/blob/master/ksymresolver/ksymresolver.h
#define KERN_TEXT_BASE ((vm_offset_t) 0xffffff8000200000ULL)

//Taken from Hopper
#define KQUEUE_SCAN_CONTINUE_PANIC_BINARY_ADDR 0xffffff80005c7a9c

static size_t KASLRAlignment = 0x100000;



//Adapted from github.com/acidanthera/Lilu/blob/137b4d9deb7022bb97fa9899303934534ff20ec7/Lilu/Sources/kern_mach.cpp
static vm_offset_t get_kernel_base() {
    
    // The function choice is mostly arbitrary, but IOLog frequently has a low address.
    vm_offset_t tmp = (vm_offset_t)(IOLog);
    
    // Align the address
    tmp &= ~(KASLRAlignment - 1);
    
    // Search backwards for the kernel base address (mach-o header)
    while (tmp >= KASLRAlignment) {
        if (*(uint32_t *)(tmp) == MH_MAGIC_64) {
            // make sure it's the header and not some reference to the MAGIC number
            struct segment_command_64 segmentCommand = *(struct segment_command_64 *)(tmp + sizeof(struct mach_header_64));
            if (!strncmp(segmentCommand.segname, "__TEXT", sizeof(segmentCommand.segname))) {
                printf("mach: found kernel mach-o header address at %lx\n", tmp);
                break;
            }
        }
        tmp -= KASLRAlignment;
    }
    return tmp - KERN_TEXT_BASE;
}

kern_return_t kqueue_scan_continue_patch_start(kmod_info_t * ki, void *d)
{
    printf("kqueue_scan_continue-patch START\n");
    
    vm_offset_t kqueue_scan_continue_panic_location = get_kernel_base() + KQUEUE_SCAN_CONTINUE_PANIC_BINARY_ADDR;
    uint8_t *kqueue_scan_continue_panic_bytes = (uint8_t*) kqueue_scan_continue_panic_location;
    printf("Dumping bytes at kqueue_scan_continue %02x %02x %02x\n", kqueue_scan_continue_panic_bytes[0], kqueue_scan_continue_panic_bytes[1], kqueue_scan_continue_panic_bytes[2]);
    
    char replacement_bytes[6] = {0x41, 0xBC, 0x09, 0x00, 0x00, 0x00}; // assembled mov r12d, 0x9 with padding
    
    ml_set_interrupts_enabled(false);
    
    memcpy(&kqueue_scan_continue_panic_location, replacement_bytes, 6);
    memset(&kqueue_scan_continue_panic_location, 0x90 /*noop*/, 0xffffff80005c7ab4 - 0xffffff80005c7aa3);
    
    ml_set_interrupts_enabled(true);
    
    uint8_t *kqueue_scan_continue_panic_bytes2 = (uint8_t*) kqueue_scan_continue_panic_location;
    printf("Dumping bytes again at kqueue_scan_continue %02x %02x %02x\n", kqueue_scan_continue_panic_bytes2[0], kqueue_scan_continue_panic_bytes2[1], kqueue_scan_continue_panic_bytes2[2]);
    
    return KERN_SUCCESS;
}

kern_return_t kqueue_scan_continue_patch_stop(kmod_info_t *ki, void *d)
{
    printf("kqueue_scan_continue-patch STOP\n");
    return KERN_SUCCESS;
}