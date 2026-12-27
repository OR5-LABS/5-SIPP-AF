#!/usr/bin/env python3
"""load.py <serial port> [image] [--log F] [--until TEXT] [--seconds N] [--type LINE]...

Talks to the boot ROM of af2_linux_soc (fpga/arty_linux/rtl/bootrom.S). Without an image it waits for the banner and
the result of the DDR3 check and stops (exit 0 if both checks are ok). With an image it loads it at 1.5 Mbaud, checks
the sum, starts it and shows the console. --until ends the run with exit 0 when the text appears, --seconds ends it with
exit 1. Each --type line is sent when the prompt "# " appears. Without --until the terminal stays connected
(Ctrl-C to leave) and typed lines go to the board. Only the standard library is needed.
"""
import argparse, os, select, struct, sys, termios, time, tty
a = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
a.add_argument("port"); a.add_argument("image", nargs="?"); a.add_argument("--log"); a.add_argument("--until"); a.add_argument("--seconds", type=float, default=0); a.add_argument("--type", action="append", default=[])
a = a.parse_args(); log = open(a.log, "ab") if a.log else None; fd = os.open(a.port, os.O_RDWR | os.O_NOCTTY); t0 = time.time(); seen = b""
def baud(b):
    tty.setraw(fd); m = termios.tcgetattr(fd); m[2] |= termios.CLOCAL | termios.CREAD; m[2] &= ~(termios.HUPCL | termios.CRTSCTS)
    m[4] = m[5] = getattr(termios, f"B{b}"); termios.tcsetattr(fd, termios.TCSADRAIN, m)
def say(s): print(f"[{time.time() - t0:7.1f} s] {s}", flush=True)
def rx(t, show=True):
    global seen
    b = os.read(fd, 65536) if select.select([fd], [], [], t)[0] else b""
    if b and show:
        sys.stdout.buffer.write(b.replace(b"\r", b"")); sys.stdout.flush()
        if log: log.write(b); log.flush()
    seen = (seen + b)[-100000:]; return b
def expect(what, t, show=True):
    end = time.time() + t
    while what not in seen:
        if time.time() > end: say(f"NO ANSWER: waited {t:.0f} s for {what!r}; last received {seen[-60:]!r}"); sys.exit(2)
        rx(0.1, show)
baud(115200); say("waiting for the boot ROM (press RESET if the board is already running)")
expect(b"j = jump", 60 if not a.seconds else min(60, a.seconds))
if b"FAILED at" in seen: say("DDR3 CHECK FAILED"); sys.exit(1)
if seen.count(b": ok") < 2: say("banner without two DDR3 results"); sys.exit(1)
say("boot ROM and DDR3 check ok")
if not a.image: sys.exit(0)
img = open(a.image, "rb").read(); time.sleep(0.1); seen = b""; os.write(fd, b"l"); time.sleep(0.05); baud(1500000); termios.tcflush(fd, termios.TCIFLUSH); seen = b""; expect(b"R", 3, False)
say(f"loading {len(img)} bytes at 1.5 Mbaud, about {len(img) / 150000:.0f} s"); t1 = time.time(); seen = b""; os.write(fd, struct.pack("<Q", len(img))); i = 0
while i < len(img): i += os.write(fd, img[i:i + 4096])
termios.tcdrain(fd); expect(b"\n", 30, False); want = b"%08x" % (sum(img) & 0xFFFFFFFF)
if want not in seen: say(f"CHECKSUM WRONG: board {seen!r}, expected {want!r}"); sys.exit(1)
say(f"loaded in {time.time() - t1:.1f} s, checksum ok; starting"); time.sleep(0.05); baud(115200); time.sleep(0.05); seen = b""; os.write(fd, b"j"); t2 = time.time(); typed = list(a.type); src = [fd] + ([sys.stdin] if sys.stdin.isatty() else [])
while True:
    r = select.select(src, [], [], 0.2)[0]
    if fd in r: rx(0)
    if sys.stdin in r: os.write(fd, sys.stdin.readline().rstrip("\n").encode() + b"\r")
    if typed and seen.endswith(b"# "): seen = b""; os.write(fd, typed.pop(0).encode() + b"\r")
    if a.until and a.until.encode() in seen: rx(0.5); say(f"found {a.until!r}, {time.time() - t2:.1f} s after the start"); sys.exit(0)
    if a.seconds and time.time() - t2 > a.seconds: say(f"END OF TIME, {a.seconds:.0f} s after the start"); sys.exit(1)
