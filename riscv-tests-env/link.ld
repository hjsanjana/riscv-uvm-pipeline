/* 128 KiB RAM at address 0, shared by the golden model and the RTL testbench */
OUTPUT_ARCH( "riscv" )
ENTRY(_start)

MEMORY { RAM (rwx) : ORIGIN = 0x00000000, LENGTH = 128K }

SECTIONS
{
  . = 0x00000000;
  .text.init : { *(.text.init) } > RAM
  . = ALIGN(0x100);
  .tohost : { *(.tohost) } > RAM
  . = ALIGN(0x100);
  .text : { *(.text) } > RAM
  . = ALIGN(0x100);
  .data : { *(.data) } > RAM
  .bss : { *(.bss) } > RAM
  _end = .;
}
