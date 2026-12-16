"""Pack the AppKit-rendered PNG variants into a macOS icon."""
import pathlib
import struct
import sys

root = pathlib.Path(sys.argv[1])
chunks = bytearray()
names = [f"icon_{size}x{size}{scale}.png"
         for size in (16, 32, 128, 256, 512) for scale in ("", "@2x")]
kinds = "icp4 ic11 icp5 ic12 ic07 ic13 ic08 ic14 ic09 ic10".split()
for kind, name in zip(kinds, names):
    png = (root / "Folio.iconset" / name).read_bytes()
    chunks += struct.pack(">4sI", kind.encode(), len(png) + 8) + png
(root / "Folio.icns").write_bytes(struct.pack(">4sI", b"icns", len(chunks) + 8) + chunks)
