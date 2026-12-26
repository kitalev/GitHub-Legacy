
#if defined(__arm__) && __ARM_ARCH == 6

#ifdef GH_DYLD_GLUE_DYLIB
#define GH_MACH_HEADER "__mh_dylib_header"
#else
#define GH_MACH_HEADER "__mh_execute_header"
#endif

__asm__(
    "    .text\n"
    "    .align 2\n"
    "    .arm\n"
    "    .globl dyld_stub_binding_helper\n"
    "    .private_extern dyld_stub_binding_helper\n"
    "dyld_stub_binding_helper:\n"
    "    str ip, [sp, #-4]!\n"            // address of the lazy pointer
    "    ldr ip, 3f\n"
    "1:  add ip, pc, ip\n"
    "    ldr ip, [ip]\n"
    "    str ip, [sp, #-4]!\n"            // address of this image's mach header
    "    ldr ip, 4f\n"
    "2:  ldr pc, [pc, ip]\n"              // dyld's lazy symbol binding entry point
    "3:  .long gh_dyld_mach_header - (1b + 8)\n"
    "4:  .long gh_dyld_lazy_binder - (2b + 8)\n"
    "\n"
    "    .data\n"
    "    .align 2\n"
    "gh_dyld_mach_header:\n"
    "    .long " GH_MACH_HEADER "\n"
    "\n"
    "    .section __DATA,__dyld,regular,no_dead_strip\n"
    "    .align 2\n"
    "gh_dyld_lazy_binder:\n"
    "    .long 0x8fe01000\n"
    "    .long 0x8fe01008\n"
    "    .text\n"
);

#endif
