/*
 * dhry_port.c — Bare-metal RISC-V port for 5-SIPP-AF SoC (RV64).
 */
#include "dhry.h"
#include <stdarg.h>
#include <stdint.h>
#include <stddef.h>

#define UART_BASE 0x10000000U

void uart_putc(char c)
{
    volatile uint8_t *uart = (volatile uint8_t *)UART_BASE;
    while ((*uart) & 1u)
        ;
    *uart = (uint8_t)c;
}

/* Timer: read mcycle CSR */
uint32_t read_mtime(void)
{
    uint64_t c;
    __asm__ volatile ("csrr %0, mcycle" : "=r"(c));
    return (uint32_t)c;
}

/* Bare-metal libc helpers */
char *strcpy(char *dest, const char *src)
{
    char *d = dest;
    while ((*d++ = *src++))
        ;
    return dest;
}

int strcmp(const char *s1, const char *s2)
{
    while (*s1 && (*s1 == *s2)) {
        s1++;
        s2++;
    }
    return *(const unsigned char *)s1 - *(const unsigned char *)s2;
}

void * __attribute__((optimize("no-tree-loop-distribute-patterns"))) memcpy(void *dest, const void *src, size_t n)
{
    unsigned char *d = (unsigned char *)dest;
    const unsigned char *s = (const unsigned char *)src;
    while (n--) *d++ = *s++;
    return dest;
}

void * __attribute__((optimize("no-tree-loop-distribute-patterns"))) memset(void *s, int c, size_t n)
{
    unsigned char *p = (unsigned char *)s;
    while (n--) *p++ = (unsigned char)c;
    return s;
}
