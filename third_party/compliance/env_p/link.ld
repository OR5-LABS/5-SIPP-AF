/* 5-SIPP-AF adaptation of riscv-tests env/p/link.ld: everything is linked at
   0x0 (5-SIPP-AF IRAM, 64 KB, where the testbench loads the image and the core
   starts after reset) instead of 0x8000_0000. */
OUTPUT_ARCH( "riscv" )
ENTRY(_start)

SECTIONS
{
  . = 0x0;
  .text.init : { *(.text.init) }
  . = ALIGN(0x1000);
  .tohost : { *(.tohost) }
  . = ALIGN(0x1000);
  .text : { *(.text) }
  . = ALIGN(0x1000);
  .data : { *(.data) }
  .bss : { *(.bss) }
  _end = .;
}
