import sys
data = open(sys.argv[1], "rb").read()
if len(data) % 8: data += b"\x00" * (8 - len(data) % 8)
words = [int.from_bytes(data[i:i+8], "little") for i in range(0, len(data), 8)]
open(sys.argv[2], "w").write("\n".join(f"{w:016x}" for w in words) + "\n")
print(f"{sys.argv[2]}: {len(words)} words")
