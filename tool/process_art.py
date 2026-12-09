"""Turn Codex source art into app assets.

White-on-black art  -> white PNG with alpha = brightness (tinted per theme in Flutter).
Logo                -> cropped 1024 master for launcher icons.

Run:  py -I tool/process_art.py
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
    src.save(ROOT / "assets" / "art" / "app_icon.png")  # not bundled into the app
    # Android adaptive foreground: the whole artwork at 70%, on its own background colour,
    # so the mark sits inside the safe zone. Keep adaptive_icon_background in pubspec.yaml
    # equal to this colour.
    bg = src.getpixel((6, 6))
    fg = Image.new("RGB", src.size, bg)
    fg.paste(src.resize((716, 716), Image.LANCZOS), (154, 154))
    fg.save(ROOT / "assets" / "art" / "app_icon_foreground.png")
    print("adaptive background: #%02x%02x%02x" % bg)


def windows_icon() -> None:
    """The Windows .ico. Small sizes are drawn as clean shapes (the glow in the artwork
    turns to mush at 16-48 px); large sizes use the artwork, cropped so the mark fills the tile."""
    from PIL import ImageChops, ImageDraw

    art = Image.open(SRC / "logo.png").convert("RGB")
    bg = art.getpixel((6, 6))

    def tile(size: int) -> Image.Image:
        big = size * 8
        mask = Image.new("L", (big, big), 0)
        ImageDraw.Draw(mask).rounded_rectangle([0, 0, big - 1, big - 1], radius=int(big * 0.22), fill=255)
        if size >= 64:
            crop = art.crop((132, 132, 892, 892)).resize((big, big), Image.LANCZOS)  # mark at ~85%
            out = crop.convert("RGBA")
        else:
            out = Image.new("RGBA", (big, big), bg + (255,))
            r = big * 0.43
            cx = cy = big / 2
            # ring: amber on the left to coral on the right, thick on the left
            grad = Image.new("RGB", (big, big))
            gd = ImageDraw.Draw(grad)
            for x in range(big):
                k = x / (big - 1)
                gd.line([(x, 0), (x, big)], fill=(255, int(170 - 70 * k), int(40 + 50 * k)))
            ring = Image.new("L", (big, big), 0)
            rd = ImageDraw.Draw(ring)
            rd.ellipse([cx - r, cy - r, cx + r, cy + r], fill=255)
            ir, ix = r * 0.84, cx + r * 0.11
            rd.ellipse([ix - ir, cy - ir, ix + ir, cy + ir], fill=0)
            out.paste(grad, (0, 0), ring)
            d = ImageDraw.Draw(out)
            heights = [0.34, 0.62, 0.9, 0.62, 0.34] if size >= 32 else [0.5, 0.9, 0.5]
            w = r * (0.14 if size >= 32 else 0.22)
            gap = r * (0.09 if size >= 32 else 0.14)
            x = ix - (len(heights) * w + (len(heights) - 1) * gap) / 2
            for h in heights:
                d.rounded_rectangle([x, cy - r * h / 2, x + w, cy + r * h / 2], radius=w / 2, fill=(237, 230, 216, 255))
                x += w + gap
        out.putalpha(ImageChops.multiply(out.getchannel("A"), mask))
        return out.resize((size, size), Image.LANCZOS)

    sizes = [16, 20, 24, 32, 40, 48, 64, 128, 256]
    tiles = [tile(s) for s in sizes]
    ico = ROOT / "windows" / "runner" / "resources" / "app_icon.ico"
    tiles[-1].save(ico, format="ICO", sizes=[(s, s) for s in sizes], append_images=tiles[:-1])
    print("wrote", ico)


if __name__ == "__main__":
    for n, s in MASKS.items():
        to_mask(n, s)
    logo(sys.argv[1] if len(sys.argv) > 1 else "logo")
    windows_icon()
    print("done ->", OUT)
