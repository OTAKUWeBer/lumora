"""Turn Codex source art into app assets.

White-on-black art  -> white PNG with alpha = brightness (tinted per theme in Flutter).
Logo                -> cropped 1024 master for launcher icons.

Run:  py -I tool/process_art.py [logo_a|logo_b|logo_c]
"""
import sys
from pathlib import Path

from PIL import Image, ImageOps

ROOT = Path(__file__).resolve().parent.parent
SRC = ROOT / "assets" / "art" / "source"
OUT = ROOT / "assets" / "icons"
OUT.mkdir(parents=True, exist_ok=True)

MASKS = {
    "nav_library": 128, "nav_search": 128, "nav_lyrics": 128,
    "nav_playlists": 128, "nav_settings": 128,
    "empty_library": 512, "no_lyrics": 512,
}


def to_mask(name: str, size: int) -> None:
    gray = ImageOps.grayscale(Image.open(SRC / f"{name}.png"))
    bbox = gray.point(lambda v: 255 if v > 40 else 0).getbbox()
    gray = gray.crop(bbox)
    # pad to square with 8% margin
    side = int(max(gray.size) * 1.08)
    canvas = Image.new("L", (side, side), 0)
    canvas.paste(gray, ((side - gray.width) // 2, (side - gray.height) // 2))
    alpha = canvas.resize((size, size), Image.LANCZOS)
    alpha = alpha.point(lambda v: 0 if v < 24 else min(255, int(v * 1.1)))
    img = Image.new("RGBA", (size, size), (255, 255, 255, 0))
    img.putalpha(alpha)
    img.save(OUT / f"{name}.png")


def logo(name: str) -> None:
    src = Image.open(SRC / f"{name}.png").convert("RGB").resize((1024, 1024), Image.LANCZOS)
    src.save(OUT / "app_icon.png")
    # Android adaptive foreground: the mark only, on transparent, inside the 66% safe zone.
    bg = src.getpixel((8, 8))
    fg = Image.new("RGBA", src.size, (0, 0, 0, 0))
    px, fpx = src.load(), fg.load()
    for y in range(src.height):
        for x in range(src.width):
            r, g, b = px[x, y]
            if abs(r - bg[0]) + abs(g - bg[1]) + abs(b - bg[2]) > 40:
                fpx[x, y] = (r, g, b, 255)
    mark = fg.crop(fg.getbbox())
    target = int(1024 * 0.55)
    mark.thumbnail((target, target), Image.LANCZOS)
    adaptive = Image.new("RGBA", (1024, 1024), (0, 0, 0, 0))
    adaptive.paste(mark, ((1024 - mark.width) // 2, (1024 - mark.height) // 2), mark)
    adaptive.save(OUT / "app_icon_foreground.png")
    # In-app logo mark as a tintable mask (cream parts only, amber dot kept separately in code).
    print("background colour", "#%02X%02X%02X" % bg)


if __name__ == "__main__":
    for n, s in MASKS.items():
        to_mask(n, s)
    logo(sys.argv[1] if len(sys.argv) > 1 else "logo_a")
    print("done ->", OUT)
