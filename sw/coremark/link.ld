ENTRY(_start)
MEMORY
{
  ram (rwx) : ORIGIN = 0x80000000, LENGTH = 64K
}
SECTIONS
{
  .text : {
    *(.text.start)
    *(.text*)
    *(.rodata*)
    *(.srodata*)
  } > ram
  . = ALIGN(16);
  .data : {
    *(.data*)
    *(.sdata*)
  } > ram
  . = ALIGN(64);
  .tohost : {
    tohost = .;
    LONG(0);
    LONG(0);
    fromhost = .;
    LONG(0);
    LONG(0);
  } > ram
  . = ALIGN(16);
  .bss : {
    __bss_start = .;
    *(.sbss*)
    *(.bss*)
    *(COMMON)
    . = ALIGN(16);
    __bss_end = .;
  } > ram
  . = ALIGN(16);
  . += 8192;
  __stack_top = .;
}
