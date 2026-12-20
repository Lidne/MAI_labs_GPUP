import struct
import sys

from PIL import Image

with open(sys.argv[1], "rb") as f:
    w, h = struct.unpack("<ii", f.read(8))
    img = Image.frombytes("RGBA", (w, h), f.read())

img.convert("RGB").save(sys.argv[2])
