OUTPUT_ARCH("riscv")
ENTRY(_start)
MEMORY { RAM (rwx) : ORIGIN = 0x00000000, LENGTH = 128K }
SECTIONS
{
  .text.init : { *(.text.init) } > RAM
  .tohost ALIGN(64) : { *(.tohost) } > RAM
  .text   : { *(.text .text.*) } > RAM
  .rodata : { *(.rodata .rodata.* .srodata .srodata.*) } > RAM
  .data   : { *(.data .data.* .sdata .sdata.*) } > RAM
  .bss    : { _bss_start = .; *(.bss .bss.* .sbss .sbss.* COMMON) ; . = ALIGN(4); _bss_end = .; } > RAM
  _stack_top = ORIGIN(RAM) + LENGTH(RAM) - 16;
}
