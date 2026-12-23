ENTRY(_start)
SECTIONS
{
  . = 0x80000000;
  .text : {
    *(.text.start)
    *(.text*)
  }
  . = ALIGN(64);
  .data : {
    *(.data*)
  }
  . = ALIGN(64);
  .tohost : {
    tohost = .;
    LONG(0);
    LONG(0);
    fromhost = .;
    LONG(0);
    LONG(0);
  }
  . = ALIGN(16);
  .scratch : {
    scratch_base = .;
    . = . + 4096;
  }
}
