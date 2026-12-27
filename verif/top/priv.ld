OUTPUT_ARCH(riscv)
ENTRY(_start)
PHDRS { all PT_LOAD FLAGS(7); }
SECTIONS {
  . = 0x80000000;
  .text   : { *(.text.init) *(.text) } :all
  .tohost ALIGN(0x1000) : { *(.tohost) } :all
  .data   ALIGN(0x1000) : { *(.data) *(.bss) } :all
}
