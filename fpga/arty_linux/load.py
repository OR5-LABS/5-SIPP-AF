#!/usr/bin/env python3
"""load.py <serial port> <fw.bin> [log file]   loads an image through the boot ROM of af2_linux_soc and shows the console

Protocol (fpga/arty_linux/rtl/bootrom.S): at 115200 baud send 'l'; at 1.5 Mbaud the ROM sends 'R'; send the length
(8 bytes, little endian) and the image; the ROM answers with the sum of all bytes; at 115200 send 'j'. Then everything
the board prints is shown (and logged) until Ctrl-C; typed lines are sent to the board. Needs only the standard library.
"""
import os, select, struct, sys, termios, time, tty
port, img = sys.argv[1], open(sys.argv[2], "rb").read(); log = open(sys.argv[3], "ab") if len(sys.argv) > 3 else None
fd = os.open(port, os.O_RDWR | os.O_NOCTTY)
def baud(b):
    a = termios.tcgetattr(fd); tty.setraw(fd); a = termios.tcgetattr(fd); a[2] |= termios.CLOCAL | termios.CREAD; a[2] &= ~termios.HUPCL
    a[4] = a[5] = getattr(termios, f"B{b}"); termios.tcsetattr(fd, termios.TCSADRAIN, a)
def rx(t):
    return os.read(fd, 4096) if select.select([fd], [], [], t)[0] else b""
def expect(what, t):
    end, s = time.time() + t, b""
    while time.time() < end:
        s += rx(0.1)
        if what in s: return s
    sys.exit(f"no answer from the boot ROM, waited for {what!r}, received {s[-80:]!r}")
baud(115200); termios.tcflush(fd, termios.TCIOFLUSH); print("press RESET on the board if nothing happens", flush=True)
os.write(fd, b"l"); time.sleep(0.05); baud(1500000)
s = rx(1.0)
if b"R" not in s:                                    # not in the loader yet: wait for the greeting after a reset
    baud(115200); expect(b"j = jump", 60); time.sleep(0.05); os.write(fd, b"l"); time.sleep(0.05); baud(1500000); expect(b"R", 3)
t0 = time.time(); os.write(fd, struct.pack("<Q", len(img))); i = 0
while i < len(img): i += os.write(fd, img[i:i + 4096])
termios.tcdrain(fd); want = b"%08x\n" % (sum(img) & 0xFFFFFFFF); s = expect(b"\n", 30)
if want not in s: sys.exit(f"checksum differs: board {s!r}, expected {want!r}")
print(f"{len(img)} bytes in {time.time() - t0:.1f} s, checksum ok", flush=True); time.sleep(0.05); baud(115200); time.sleep(0.05); os.write(fd, b"j")
while True:
    r = select.select([fd, sys.stdin], [], [])[0]
    if fd in r:
        b = os.read(fd, 4096); sys.stdout.buffer.write(b); sys.stdout.flush()
        if log: log.write(b); log.flush()
    if sys.stdin in r:
        l = sys.stdin.readline()
        if not l: time.sleep(0.2)
        else: os.write(fd, l.rstrip("\n").encode() + b"\r")
