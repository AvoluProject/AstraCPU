/* Tiny freestanding AArch64 guest for QEMU's generic virt machine. */
.section .text.boot, "ax"
.global _start
.type _start, %function
_start:
    ldr     x0, =0x09000000
    mov     w3, #0x101               // UARTEN | TXE
    str     w3, [x0, #0x30]          // UARTCR: enable the PL011 transmitter
    ldr     x1, =success_message
1:
    ldrb    w2, [x1], #1
    cbz     w2, 3f
2:
    ldr     w3, [x0, #0x18]          // UARTFR
    tbnz    w3, #5, 2b               // wait while TXFF is set
    str     w2, [x0]                 // UARTDR
    b       1b
3:
    dsb     sy
4:
    wfe
    b       4b
.align 4
success_message:
    .asciz "IDROID-X AARCH64 VIRT GUEST BOOT OK\r\n"
.size _start, . - _start
