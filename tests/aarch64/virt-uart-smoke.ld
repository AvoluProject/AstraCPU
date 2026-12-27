ENTRY(_start)

PHDRS
{
    text PT_LOAD FLAGS(5);
}

SECTIONS
{
    . = 0x40080000;
    .text : ALIGN(16)
    {
        *(.text.boot)
        *(.text*)
        *(.rodata*)
    } :text
    .data : ALIGN(16) { *(.data*) } :text
    .bss (NOLOAD) : ALIGN(16) { *(.bss*) *(COMMON) } :text
    /DISCARD/ : { *(.comment*) *(.note*) *(.eh_frame*) }
}
