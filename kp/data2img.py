from pathlib import Path
from struct import unpack

from PIL import Image

for frame in Path("kp/frames").glob("frame_*.data"):
    with frame.open("rb") as source:
        width, height = unpack("<II", source.read(8))
        image = Image.frombytes("RGBA", (width, height), source.read())
    image.save(frame.with_suffix(".png"))
