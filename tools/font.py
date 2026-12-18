"""Bake the editor's lettering into src/assets/font.bin.

Usage: python3 tools/font.py JetBrainsMono[wght].ttf MajorMonoDisplay-Regular.ttf

Needs Pillow. Both fonts are published under the SIL Open Font License
(docs/FONT-LICENSE.txt). Each face is a run of 8-bit coverage cells in the
order of CHARS. src/font.zig repeats the cell sizes, so change both together.
"""
import sys
from pathlib import Path
from PIL import Image, ImageDraw, ImageFont

CHARS = "".join(map(chr, range(32, 127))) + "·×→←▶■●▾"
# Pixel size, weight, cell width, cell height. The editor draws at two pixels per point.
FACES = [(20, 500, 12, 26), (22, 500, 13, 28), (25, 600, 15, 32)]
LOGO = (46, "grain", 34, 50)


def cell(font, ch, w, h):
    image = Image.new("L", (w, h))
    ascent, descent = font.getmetrics()
    ImageDraw.Draw(image).text((w / 2, (h - ascent - descent) / 2 + ascent), ch, 255, font=font, anchor="ms")
    return image.tobytes()


def main():
    text, logo = sys.argv[1:]
    out = bytearray()
    for size, weight, w, h in FACES:
        font = ImageFont.truetype(text, size)
        font.set_variation_by_axes([weight])
        missing = bytes(font.getmask("\uffff"))
        for ch in CHARS:
            assert ch == " " or bytes(font.getmask(ch)) != missing, f"no glyph for {ch}"
            out += cell(font, ch, w, h)
    size, word, w, h = LOGO
    font = ImageFont.truetype(logo, size)
    for ch in word:
        out += cell(font, ch, w, h)
    path = Path(__file__).parent.parent / "src/assets/font.bin"
    path.write_bytes(out)
    print(path, len(out), "bytes,", len(CHARS), "glyphs")


main()
