import struct
import sys

from PIL import Image

img = Image.open(sys.argv[1]).convert("RGBA")

with open(sys.argv[2], "wb") as f:
    f.write(struct.pack("<ii", img.width, img.height))
    f.write(img.tobytes())
