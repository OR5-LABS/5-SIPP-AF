/* AstraV compliance link script — all sections contiguous at 0x8000_0000 into
   one unified RAM (instructions + data together, as riscv-tests expect). */
OUTPUT_ARCH(riscv)
ENTRY(_start)
SECTIONS {
  . = 0x80000000;
  .text.init : { *(.text.init) }
  .text      : { *(.text) *(.text.*) }
  .rodata    : { *(.rodata) *(.rodata.*) *(.srodata*) }
  . = ALIGN(8);
  .data      : { *(.data) *(.data.*) *(.sdata*) *(.sdata.*) }
  .bss       : { *(.bss) *(.bss.*) *(.sbss*) *(COMMON) }
  . = ALIGN(8);
  _end = .;
}
