/* ============================================================================
 * link.ld — 5-SIPP-AF C-runtime supervisor link map.
 *
 * 5-SIPP-AF's TB loads a single image into IRAM (0x0..0xFFFF, 64 KB) via +IMEM;
 * DRAM (0x80000000..) starts UNINITIALISED, and — critically — code at 0x0 and
 * DRAM at 0x80000000 are 2 GB apart, at the edge of what -mcmodel=medany's
 * PC-relative addressing (+/-2 GB) can reach.  A global in DRAM referenced from
 * code at 0x0 therefore relocation-overflows.
 *
 * Fix: keep ALL code + data + bss together in low IRAM (so every PC-relative
 * reference is in range and one hex image carries everything, bss zeroed by the
 * packer).  DRAM (reached only via absolute `li` of fixed addresses in the C
 * kernel) is used purely as scratch for the stack and the Sv39 page tables.
 * ============================================================================ */

OUTPUT_ARCH("riscv")
ENTRY(_start)

MEMORY
{
  IRAM (rwx) : ORIGIN = 0x00000000, LENGTH = 64K
}

SECTIONS
{
  .text 0x00000000 : {
    KEEP(*(.text.init))      /* boot.S _start pinned at 0x0 */
    *(.text .text.*)
    . = ALIGN(8);
    *(.rodata .rodata.*)
    *(.srodata .srodata.*)
    . = ALIGN(8);
    *(.data .data.*)
    *(.sdata .sdata.*)
    . = ALIGN(8);
    _bss_start = .;
    *(.bss .bss.*)
    *(.sbss .sbss.*)
    *(COMMON)
    . = ALIGN(8);
    _bss_end = .;
  } > IRAM

  _image_end = .;

  _guard1 = ASSERT(_image_end <= 0x00010000, "ERROR: image overflows 64 KB IRAM");

  /DISCARD/ : { *(.comment) *(.note*) *(.eh_frame) *(.riscv.attributes) }
}
