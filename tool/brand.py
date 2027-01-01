#!/usr/bin/env python3
"""Draws the Stream App mark and writes every icon the platforms need.

One shape, one script: change the numbers here and run
    python3 tool/brand.py            # write all icons
    python3 tool/brand.py sheet.png  # only a preview sheet

The mark is a play triangle cut into three flowing bands: the stream and the
subtitle lines under a film in one sign.
"""
import json
import sys
from pathlib import Path

import numpy as np
from PIL import Image, ImageChops, ImageDraw, ImageFilter

ROOT = Path(__file__).resolve().parent.parent
RES = ROOT / "android/app/src/main/res"

INK = (11, 13, 18)
INK_TOP = (27, 31, 42)
AMBER = (255, 190, 92)
CORAL = (255, 98, 72)

N = 2048  # master size of the mark, drawn once and scaled down


def smooth(mask, radius):
    """Rounds every corner of a mask: blur, then cut at the middle."""
    a = np.asarray(mask.filter(ImageFilter.GaussianBlur(radius)), np.float32)
    return Image.fromarray((np.clip((a - 127.5) * 0.25 + 0.5, 0, 1) * 255).astype("uint8"))


def mark():
    """White mark on black, filling the square optically centred."""
    t = Image.new("L", (N, N), 0)
    d = ImageDraw.Draw(t)
    r = 190
    pts = [(525, 400), (525, 1648), (1615, 1024)]
    d.polygon(pts, fill=255)
    for i in range(3):
        d.line([pts[i], pts[(i + 1) % 3]], fill=255, width=2 * r)
    for x, y in pts:
        d.ellipse([x - r, y - r, x + r, y + r], fill=255)
    y, x = np.mgrid[0:N, 0:N].astype(np.float32)
    u = np.clip((x - 335) / 1320, 0, 1)  # the wave dies out before the tip
    wave = 104 * np.sin(u * 2 * np.pi) * (1 - u) ** 0.55
    keep = np.ones((N, N), bool)
    for c in (800, 1248):
        keep &= np.abs(y - c - wave) > 50
    t = ImageChops.multiply(t, Image.fromarray((keep * 255).astype("uint8")))
    return smooth(t, 26)


MARK = mark()


def gradient(size, a, b, angle=(0.75, 0.66)):
    y, x = np.mgrid[0:size, 0:size].astype(np.float32) / max(1, size - 1)
    k = np.clip((x * angle[0] + y * angle[1]) / sum(angle), 0, 1)[..., None]
    k = np.clip((k - 0.18) / 0.64, 0, 1)
    return Image.fromarray((np.array(a) * (1 - k) + np.array(b) * k).astype("uint8"))


def coloured(size, scale=1.0, flat=None):
    """The mark alone on a transparent square."""
    s = round(size * scale)
    m = MARK.resize((s, s), Image.LANCZOS)
    alpha = Image.new("L", (size, size), 0)
    alpha.paste(m, ((size - s) // 2, (size - s) // 2))
    fill = Image.new("RGB", (size, size), flat) if flat else gradient(size, AMBER, CORAL)
    out = fill.convert("RGBA")
    out.putalpha(alpha)
    return out


def ground(size):
    y = np.linspace(0, 1, size)[:, None, None]
    a = np.array(INK_TOP) * (1 - y) + np.array(INK) * y
    return Image.fromarray(np.broadcast_to(a, (size, size, 3)).astype("uint8")).convert("RGBA")


def tile(size, scale=0.84, radius=0.0, margin=0.0):
    """Full icon; drawn large and scaled so small sizes stay clean."""
    big = max(1024, size)
    img = ground(big)
    img.alpha_composite(coloured(big, scale))
    if radius:
        m = Image.new("L", (big * 2, big * 2), 0)
        ImageDraw.Draw(m).rounded_rectangle([0, 0, big * 2 - 1, big * 2 - 1], radius * big * 2, fill=255)
        img.putalpha(m.resize((big, big), Image.LANCZOS))
    if margin:
        inner = round(big * (1 - 2 * margin))
        out = Image.new("RGBA", (big, big), (0, 0, 0, 0))
        out.alpha_composite(img.resize((inner, inner), Image.LANCZOS), ((big - inner) // 2,) * 2)
        img = out
    return img.resize((size, size), Image.LANCZOS)


def save(img, path, opaque=False):
    path.parent.mkdir(parents=True, exist_ok=True)
    (img.convert("RGB") if opaque else img).save(path, optimize=True)


def apple(folder):
    spec = json.loads((folder / "Contents.json").read_text())
    for i in spec["images"]:
        if "filename" not in i:
            continue
        px = round(float(i["size"].split("x")[0]) * int(i["scale"][0]))
        if i["idiom"] == "mac":
            save(tile(px, 0.84, radius=0.225, margin=0.098), folder / i["filename"])
        else:
            save(tile(px), folder / i["filename"], opaque=True)


def main():
    if len(sys.argv) > 1:
        w = Image.new("RGB", (1500, 560), (120, 124, 132))
        for i, im in enumerate([tile(480, radius=0.22), tile(192, radius=0.5), tile(96, radius=0.22),
                                tile(48, radius=0.22), tile(24, radius=0.22)]):
            w.paste(im, ([20, 520, 730, 850, 920][i], 40), im)
        m = coloured(300)
        w.paste((250, 250, 250), (980, 0, 1500, 560))
        w.paste(m, (1000, 40), m)
        m = coloured(200, flat=(20, 20, 24))
        w.paste(m, (1290, 40), m)
        w.save(sys.argv[1])
        return

    for name, k in {"mdpi": 1, "hdpi": 1.5, "xhdpi": 2, "xxhdpi": 3, "xxxhdpi": 4}.items():
        d = RES / f"mipmap-{name}"
        save(tile(round(48 * k), radius=0.22), d / "ic_launcher.png")
        # Adaptive layers are 108 dp; the launcher shows the middle 66–72 dp.
        save(coloured(round(108 * k), 0.56), d / "ic_launcher_foreground.png")
        save(coloured(round(108 * k), 0.56, flat=(255, 255, 255)), d / "ic_launcher_monochrome.png")

    apple(ROOT / "ios/Runner/Assets.xcassets/AppIcon.appiconset")
    apple(ROOT / "macos/Runner/Assets.xcassets/AppIcon.appiconset")
    for k, tag in ((1, ""), (2, "@2x"), (3, "@3x")):
        save(coloured(120 * k), ROOT / f"ios/Runner/Assets.xcassets/LaunchImage.imageset/LaunchImage{tag}.png")

    sizes = [16, 24, 32, 48, 64, 128, 256]
    icons = [tile(s, 0.92 if s < 48 else 0.84, radius=0.2) for s in sizes]
    icons[-1].save(ROOT / "windows/runner/resources/app_icon.ico",
                   sizes=[(s, s) for s in sizes], append_images=icons[:-1])

    web = ROOT / "web"
    save(tile(32, 0.92, radius=0.2), web / "favicon.png")
    for s in (192, 512):
        save(tile(s, radius=0.22), web / f"icons/Icon-{s}.png")
        save(tile(s, 0.62), web / f"icons/Icon-maskable-{s}.png", opaque=True)

    save(coloured(384), ROOT / "assets/brand/mark.png")
    save(tile(1024, radius=0.22), ROOT / "assets/brand/icon.png")


if __name__ == "__main__":
    main()
