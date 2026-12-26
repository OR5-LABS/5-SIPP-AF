/* one 128 KB RAM at 0x8000_0000 for code, data and stack; .data is copied from its load image */
OUTPUT_ARCH(riscv)
ENTRY(_start)
MEMORY {
  rom (rx) : ORIGIN = 0x80000000, LENGTH = 64K
  ram (rw) : ORIGIN = 0x80010000, LENGTH = 64K
}
SECTIONS {
  .text : { KEEP(*(.text.init)) *(.text .text.*) *(.rodata .rodata.*) *(.srodata .srodata.*) . = ALIGN(8); } > rom
  .data : { . = ALIGN(8); _data_start = .; __global_pointer$ = . + 0x800; *(.data .data.*) *(.sdata .sdata.*) . = ALIGN(8); _data_end = .; } > ram AT > rom
  _data_lma = LOADADDR(.data);
  .bss (NOLOAD) : { . = ALIGN(8); _bss_start = .; *(.sbss .sbss.*) *(.bss .bss.*) *(COMMON) . = ALIGN(8); _bss_end = .; } > ram
  _stack_top = 0x80020000;
}
