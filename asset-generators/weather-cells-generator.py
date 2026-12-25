"""Deterministic native Horizon shaders archive. Python stdlib only."""
from pathlib import Path
import random,struct,zlib,zipfile,tomllib,hashlib,re
root=Path(__file__).resolve().parent
def chunk(tag,data):
    return struct.pack(">I",len(data))+tag+data+struct.pack(">I",zlib.crc32(tag+data)&0xffffffff)
# Four seeded independent data channels, 128x128, wrapped by sampler;
# alpha random too, since this is data, not blended color.
rng=random.Random(0x57454154484552)
N=128
rows=b"".join(b"\x00"+bytes(rng.randrange(0,256) for _ in range(N*4)) for y in range(N))
png=b"\x89PNG\r\n\x1a\n"+chunk(b"IHDR",struct.pack(">IIBBBBB",N,N,8,6,0,0,0))+chunk(b"IDAT",zlib.compress(rows,9))+chunk(b"IEND",b"")
(root/"cells.png").write_bytes(png)
