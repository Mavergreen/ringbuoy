#include <IOKit/IOLib.h>
#include <mach-o/loader.h>
#include <i386/proc_reg.h>

#define LENGTH(arr) sizeof(arr) / sizeof(*arr)

// Copied from github.com/leiless/ksymresolver/blob/master/ksymresolver/ksymresolver.h
#define KERN_TEXT_BASE ((vm_offset_t) 0xffffff8000200000ULL)

#define	CR0_WP	0x00010000

static size_t KASLRAlignment = 0x100000;

#define NUM_SUPPORTED_KERNELS 3

// Taken from Hopper
static vm_offset_t possible_kqueue_scan_continue_panic_start_locations[NUM_SUPPORTED_KERNELS] = {
    0xffffff80005c8000, //Placeholder for testing
    0xffffff80005c9000, //Placeholder for testing
    0xffffff80005c7a9c //10.9.5 13F1911, xnu-2422.115.15
};
static vm_offset_t possible_kqueue_scan_continue_panic_end_locations[NUM_SUPPORTED_KERNELS] = {
    0xffffff80005c8010, //Placeholder for testing
    0xffffff80005c9020, //Placeholder for testing
    0xffffff80005c7ab4 //10.9.5 13F1911, xnu-2422.115.15
};

static char possible_search_bytes[NUM_SUPPORTED_KERNELS][24] = {
    
     //Placeholder for testing
    {
        0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
        0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
        0x00, 0x00, 0x00,
        0x00, 0x00,
        0x00, 0x00, 0x00, 0x00, 0x00
    },
    
    //Placeholder for testing
    {
        0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
        0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
        0x00, 0x00, 0x00,
        0x00, 0x00,
        0x00, 0x00, 0x00, 0x00, 0x00
    },
    
    //10.9.5 13F1911, xnu-2422.115.15
    {
        0x48, 0x8d, 0x3d, 0xbb, 0xf3, 0x19, 0x00, //lea rdi, qword
        0x48, 0x8d, 0x35, 0x11, 0xf4, 0x19, 0x00, //lea rsi, qword
        0x44, 0x89, 0xfa,                         //mov edx, r15d
        0x30, 0xc0,                               //xor al, al
        0xe8, 0xbc, 0xb5, 0xc5, 0xff              //call _panic
    },
};

// Optimistically assuming for now that this won't have to change between supported kernels.
static char replacement_bytes[7] = {0x49, 0xC7, 0xC4, 0x09, 0x00, 0x00, 0x00}; // mov r12, 0x9



// Adapted from github.com/acidanthera/Lilu/blob/137b4d9deb7022bb97fa9899303934534ff20ec7/Lilu/Sources/kern_mach.cpp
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
                printf("kqueue_scan_continue-tune: found kernel mach-o header address at %lx\n", tmp);
                break;
            }
        }
        tmp -= KASLRAlignment;
    }
    return tmp - KERN_TEXT_BASE;
}

boolean_t write_protection_is_enabled() {
    return (get_cr0() & CR0_WP) != 0;
}

kern_return_t kqueue_scan_continue_patch_start(kmod_info_t * ki, void *d)
{
    printf("kqueue_scan_continue-tune START\n");
    
    vm_offset_t kernel_base = get_kernel_base();
    vm_offset_t kqueue_scan_continue_panic_start_location;
    vm_offset_t kqueue_scan_continue_panic_end_location;
    char search_bytes[sizeof(possible_search_bytes[NUM_SUPPORTED_KERNELS])];
    uint8_t *kscpb;
    
    for (int i = 0; i < LENGTH(possible_kqueue_scan_continue_panic_start_locations); i++) {
        kqueue_scan_continue_panic_start_location = kernel_base + possible_kqueue_scan_continue_panic_start_locations[i];
        kqueue_scan_continue_panic_end_location = kernel_base + possible_kqueue_scan_continue_panic_end_locations[i];
        memcpy(search_bytes, possible_search_bytes[i], sizeof(search_bytes));
        
        kscpb = (uint8_t*) kqueue_scan_continue_panic_start_location;
        if (memcmp(kscpb, search_bytes, sizeof(search_bytes)) == 0) {
            break;
        }
        if (i == LENGTH(possible_kqueue_scan_continue_panic_start_locations) - 1) {
            printf("kqueue_scan_continue-tune: Memory region not found. You are probably using an unsupported kernel, or your kernel has already been patched.\n");
            return KERN_FAILURE;
        }
    }
    
    printf("kqueue_scan_continue-tune: Pre-Patch: Bytes at kqueue_scan_continue panic location: %02x %02x %02x %02x %02x %02x %02x %02x %02x %02x\n", kscpb[0], kscpb[1], kscpb[2], kscpb[3], kscpb[4], kscpb[5], kscpb[6], kscpb[7], kscpb[8], kscpb[9]);
    unsigned long extra_space_to_fill = kqueue_scan_continue_panic_end_location - kqueue_scan_continue_panic_start_location - sizeof(replacement_bytes);
    
    if (kqueue_scan_continue_panic_end_location != kqueue_scan_continue_panic_start_location + sizeof(search_bytes)) {
        printf("kqueue_scan_continue-tune: kqueue_scan_continue_panic_end_location != kqueue_scan_continue_panic_start_location + sizeof(search_bytes)\n");
        return KERN_FAILURE;
    }
    if (kqueue_scan_continue_panic_start_location + sizeof(replacement_bytes) + extra_space_to_fill != kqueue_scan_continue_panic_end_location) {
        printf("kqueue_scan_continue_panic_start_location + sizeof(replacement_bytes) + extra_space_to_fill != kqueue_scan_continue_panic_end_location\n");
        return KERN_FAILURE;
    }

    boolean_t interrupts_were_enabled = ml_get_interrupts_enabled();
    if (interrupts_were_enabled) {
        ml_set_interrupts_enabled(false);
        
        if (! ml_get_interrupts_enabled()) {
            printf("kqueue_scan_continue-tune: Disabled interrupts\n");
        } else {
            printf("kqueue_scan_continue-tune: Failed to disable interrupts\n");
            return KERN_FAILURE;
        }
    }
    
    boolean_t write_protection_was_enabled = write_protection_is_enabled();
    if (write_protection_was_enabled) {
        set_cr0(get_cr0() & ~CR0_WP); // disable write protection
        
        if (!write_protection_is_enabled()) {
            printf("kqueue_scan_continue-tune: Disabled write protection\n");
        } else {
            printf("kqueue_scan_continue-tune: Failed to disable write protection\n");
            
            //Re-enable interrupts before exiting.
            if (interrupts_were_enabled && !ml_get_interrupts_enabled()) {
                ml_set_interrupts_enabled(true);
                
                if (ml_get_interrupts_enabled()) {
                    printf("kqueue_scan_continue-tune: Re-enabled interrupts after failing to disable write protection.\n");
                } else {
                    panic("kqueue_scan_continue-tune: Failed to re-enable interrupts after failing to disable write protection!\n");
                }
            }
            
            return KERN_FAILURE;
        }
    }
    
    
    //commence memory rewriting
    
    memcpy((void *)kqueue_scan_continue_panic_start_location, replacement_bytes, sizeof(replacement_bytes));
    memset((void *)kqueue_scan_continue_panic_start_location + sizeof(replacement_bytes), 0x90 /*no-op*/, extra_space_to_fill);
    printf("kqueue_scan_continue-tune: Memory rewritten\n");
    
    //conclude memory rewriting
    
    
    if (write_protection_was_enabled && !write_protection_is_enabled()) {
        set_cr0(get_cr0() | CR0_WP); // re-enable write protection
        
        if (write_protection_is_enabled()) {
            printf("kqueue_scan_continue-tune: Re-enabled write protection\n");
        } else {
            panic("kqueue_scan_continue-tune: failed to re-enable write protection!\n");
        }
    }
    
    if (interrupts_were_enabled && !ml_get_interrupts_enabled()) {
        ml_set_interrupts_enabled(true);
        
        if (ml_get_interrupts_enabled()) {
            printf("kqueue_scan_continue-tune: Re-enabled interrupts\n");
        } else {
            panic("kqueue_scan_continue-tune: Failed to re-enable interrupts!\n");
        }
    }
    
    printf("kqueue_scan_continue-tune: Post-Patch: Bytes at kqueue_scan_continue panic location: %02x %02x %02x %02x %02x %02x %02x %02x %02x %02x\n", kscpb[0], kscpb[1], kscpb[2], kscpb[3], kscpb[4], kscpb[5], kscpb[6], kscpb[7], kscpb[8], kscpb[9]);
    
    return KERN_SUCCESS;
}

kern_return_t kqueue_scan_continue_patch_stop(kmod_info_t *ki, void *d)
{
    printf("kqueue_scan_continue-tune STOP\n");
    return KERN_SUCCESS;
}