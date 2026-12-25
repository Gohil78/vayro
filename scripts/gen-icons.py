#!/usr/bin/env python3
"""Vayro app + web icons in the soft design (1.0.18).

The mark is icons/logo-mark.svg (a speech bubble with a check cut out),
drawn in coral #F04E3E on the soft page colour #E8E6E3, with the soft
raised shadows (shade #C6C3BF bottom right, light #FFFFFF top left).

  python3 scripts/gen-icons.py      (needs Pillow)

Writes the Android launcher icons (adaptive foreground + legacy, all
densities) and the website icons (favicon, apple-touch, 192/512, maskable).
"""
from pathlib import Path
from PIL import Image, ImageDraw, ImageFilter

ROOT = Path(__file__).resolve().parent.parent
BG = (0xE8, 0xE6, 0xE3, 255)
ACCENT = (0xF0, 0x4E, 0x3E, 255)
LO = (0xC6, 0xC3, 0xBF, 255)
HI = (0xFF, 0xFF, 0xFF, 255)
SS = 4  # supersampling


def mark_mask(size, k):
    """Alpha mask of the mark: viewBox 512 scaled by k*size/512, centred."""
    n = size * SS
    s = k * n / 512
    ox = n / 2 - 256 * s
    oy = n / 2 - 268 * s  # the tail makes the mark taller; centre its body
    P = lambda x, y: (ox + x * s, oy + y * s)
    m = Image.new('L', (n, n), 0)
    d = ImageDraw.Draw(m)
    d.rounded_rectangle([P(84, 92), P(428, 384)], radius=128 * s, fill=255)
    d.polygon([P(150, 330), P(104, 438), P(103, 444), P(108, 444), P(250, 372)], fill=255)
    # the check is cut out (round caps and joins, 48 wide)
    w = 48 * s
    pts = [P(178, 238), P(238, 300), P(338, 194)]
    d.line(pts, fill=0, width=round(w), joint='curve')
    for x, y in pts:
        d.ellipse([x - w / 2, y - w / 2, x + w / 2, y + w / 2], fill=0)
    return m


def render(size, k, bg=True, soft=True, corner=0.0):
    """One icon. bg: soft page colour behind; soft: raised shadows; corner:
    rounded square radius as a fraction of the size (0 = full square)."""
    n = size * SS
    out = Image.new('RGBA', (n, n), BG if bg else (0, 0, 0, 0))
    m = mark_mask(size, k)
    if soft:
        d = max(1, round(n * .022))
        blur = n * .03
        for col, off in ((LO, (d, d)), (HI, (-d, -d))):
            sh = Image.new('L', (n, n), 0)
            sh.paste(m, off)
            sh = sh.filter(ImageFilter.GaussianBlur(blur))
            layer = Image.new('RGBA', (n, n), col)
            out.paste(layer, (0, 0), sh)
    out.paste(Image.new('RGBA', (n, n), ACCENT), (0, 0), m)
    if corner:
        cm = Image.new('L', (n, n), 0)
        ImageDraw.Draw(cm).rounded_rectangle([0, 0, n - 1, n - 1], radius=n * corner, fill=255)
        out.putalpha(cm)
    return out.resize((size, size), Image.LANCZOS)


def main():
    res = ROOT / 'app_flutter/android/app/src/main/res'
    for name, dp in (('mdpi', 1), ('hdpi', 1.5), ('xhdpi', 2), ('xxhdpi', 3), ('xxxhdpi', 4)):
        # Adaptive foreground (108 dp, mark inside the 66 dp safe zone). Flat
        # coral with the check cut out, so the themed (monochrome) icon works.
        render(round(108 * dp), .56, bg=False, soft=False).save(res / f'mipmap-{name}/ic_launcher_foreground.png', optimize=True)
        # Legacy launcher icon (48 dp), soft shadows on the page colour.
        render(round(48 * dp), .76).convert('RGB').save(res / f'mipmap-{name}/ic_launcher.png', optimize=True)
    (res / 'values/ic_launcher_background.xml').write_text(
        '<?xml version="1.0" encoding="utf-8"?>\n<resources>\n    <color name="ic_launcher_background">#E8E6E3</color>\n</resources>\n')
    icons = ROOT / 'icons'
    render(432, .56, bg=False, soft=False).save(icons / 'android/ic_launcher_foreground.png', optimize=True)
    render(512, .8).convert('RGB').save(icons / 'icon-512.png', optimize=True)
    render(192, .8).convert('RGB').save(icons / 'icon-192.png', optimize=True)
    render(512, .62).convert('RGB').save(icons / 'maskable-512.png', optimize=True)
    render(180, .8).convert('RGB').save(icons / 'apple-touch-icon.png', optimize=True)
    render(32, .9, soft=False, corner=.22).save(icons / 'favicon-32.png', optimize=True)


if __name__ == '__main__':
    main()
