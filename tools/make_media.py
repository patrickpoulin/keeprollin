"""Draws the addon's textures. Needs Pillow: python3 tools/make_media.py"""
from pathlib import Path

from PIL import Image, ImageDraw

MEDIA = Path(__file__).resolve().parent.parent / "KeepRollin" / "Media"
SCALE = 8  # draw large, then shrink for smooth edges


def save(image, size, name):
    image.resize((size, size), Image.LANCZOS).save(MEDIA / f"{name}.tga")


def pip():
    size = 32 * SCALE
    image = Image.new("RGBA", (size, size), (255, 255, 255, 0))
    ImageDraw.Draw(image).ellipse((SCALE, SCALE, size - SCALE, size - SCALE), fill="white")
    return image


def die():
    size = 64 * SCALE
    image = Image.new("RGBA", (size, size), (110, 100, 90, 0))
    draw = ImageDraw.Draw(image)
    edge = size - SCALE
    draw.rounded_rectangle((SCALE, SCALE, edge, edge), 12 * SCALE, fill=(110, 100, 90, 255))
    inner = edge - 2 * SCALE
    draw.rounded_rectangle((3 * SCALE, 3 * SCALE, inner, inner), 10 * SCALE, fill=(250, 246, 236, 255))
    return image


def icon():
    size = 64 * SCALE
    image = Image.new("RGBA", (size, size), (120, 20, 25, 255))
    face = die().resize((52 * SCALE, 52 * SCALE), Image.LANCZOS)
    image.alpha_composite(face, (6 * SCALE, 6 * SCALE))
    draw = ImageDraw.Draw(image)
    for x, y in ((20, 20), (44, 20), (32, 32), (20, 44), (44, 44)):
        draw.ellipse([v * SCALE for v in (x - 5, y - 5, x + 5, y + 5)], fill=(25, 20, 20, 255))
    return image


MEDIA.mkdir(exist_ok=True)
save(pip(), 32, "Pip")
save(die(), 64, "Die")
save(icon(), 64, "Icon")
