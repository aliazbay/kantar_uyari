#!/usr/bin/env python3
"""Draws the app icon (a truck sounding its horn) and writes every size to icons/.
Usage: python3 tool/make_icon.py, then python3 tool/patch_platforms.py
Needs: Pillow (pip install Pillow)
"""
import json
import math
import os
import shutil

from PIL import Image, ImageDraw

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), ".."))
OUT = os.path.join(ROOT, "icons")

TOP, BOTTOM = (0xFF, 0xCF, 0x3A), (0xFF, 0x9F, 0x0A)  # background gradient
DARK, LIGHT = (0x17, 0x14, 0x0C), (0xFF, 0xF6, 0xDC)
N = 1024  # drawing area
K = 4  # antialiasing: drawn 4 times larger, then scaled down

ANDROID = {"mdpi": 1, "hdpi": 1.5, "xhdpi": 2, "xxhdpi": 3, "xxxhdpi": 4}


class Drawing:
    """Single-colour mask centred on (cx, cy): fill=1 draws, fill=0 erases."""

    def __init__(self, cx, cy):
        self.im = Image.new("L", (N * K, N * K), 0)
        self.d = ImageDraw.Draw(self.im)
        self.cx, self.cy = cx, cy

    def _p(self, x, y):
        return (self.cx + x) * K, (self.cy + y) * K

    def box(self, x, y, w, h, r, fill=1):
        self.d.rounded_rectangle((*self._p(x, y), *self._p(x + w, y + h)), r * K, fill=255 * fill)

    def line(self, points, width, fill=1):
        """A line with round ends and corners."""
        r = width * K / 2
        ps = [self._p(*n) for n in points]
        self.d.line(ps, fill=255 * fill, width=round(width * K))
        for x, y in ps:
            self.d.ellipse((x - r, y - r, x + r, y + r), fill=255 * fill)

    def polygon(self, points, grow=0, fill=1):
        self.d.polygon([self._p(*n) for n in points], fill=255 * fill)
        if grow:
            self.line([*points, points[0]], 2 * grow, fill)


def curve(a, b, c, n=12):
    """A curve from a to c, bent toward b."""
    return [tuple((1 - t) ** 2 * p + 2 * t * (1 - t) * q + t * t * r for p, q, r in zip(a, b, c))
            for t in (i / n for i in range(n + 1))]


def truck(c):
    """A truck from the front. The headlights are returned as a separate mask."""
    c.box(-208, -256, 416, 392, 34)  # trailer
    for s in (-1, 1):
        c.box(s * 150 - 42, 150, 84, 84, 20)  # wheel
    cab = [*curve((118, -188), (136, -188), (142, -170)), (166, -78), (166, 150),
           (-166, 150), (-166, -78), *curve((-142, -170), (-136, -188), (-118, -188))]
    c.polygon(cab, grow=18, fill=0)  # gap between cab and trailer
    c.polygon(cab)
    c.polygon([(-104, -142), (104, -142), (128, -48), (-128, -48)], grow=10, fill=0)  # windscreen
    for y in (2, 38, 74):
        c.box(-84, y - 10, 168, 20, 10, fill=0)  # grille
    c.box(-208, 112, 416, 74, 22)  # bumper
    headlights = Drawing(c.cx, c.cy)
    for s in (-1, 1):
        c.box(s * 244 - 19, -150, 38, 124, 17)  # mirror
        c.box(s * 216 - 20, -112, 40, 18, 0)
        c.box(s * 146 - 36, 130, 72, 36, 16, fill=0)
        headlights.box(s * 146 - 36, 130, 72, 36, 16)
    return headlights


def sound_waves(c, cy):
    for r in (338, 424):
        for side in (0, 180):
            angles = [math.radians(side + a) for a in range(-24, 25)]
            c.line([(r * math.cos(a), cy + r * math.sin(a)) for a in angles], 38)


def paint(mask, color):
    im = Image.new("RGBA", mask.size, (*color, 0))
    im.putalpha(mask)
    return im


def write_png(im, size, *path_parts):
    path = os.path.join(OUT, *path_parts)
    os.makedirs(os.path.dirname(path), exist_ok=True)
    im.resize((size, size), Image.LANCZOS).save(path, optimize=True)


def main():
    shutil.rmtree(OUT, ignore_errors=True)
    c = Drawing(512, 524)
    headlights = truck(c)
    sound_waves(c, -24)
    shrink = lambda m: m.resize((N, N), Image.LANCZOS)
    dark, light = shrink(c.im), shrink(headlights.im)

    foreground = Image.alpha_composite(paint(dark, DARK), paint(light, LIGHT))
    background = Image.new("RGB", (1, N))
    for y in range(N):
        background.putpixel((0, y), tuple(round(a + (b - a) * y / (N - 1)) for a, b in zip(TOP, BOTTOM)))
    full = background.resize((N, N)).convert("RGBA")
    full.alpha_composite(foreground)

    # iOS: the system rounds the corners; transparency is not allowed.
    opaque = full.convert("RGB")
    for name, size in ios_sizes():
        write_png(opaque, size, "ios", name)

    # Android 8+: the foreground fits the middle 72 dp of a 108 dp area; phones crop the rest.
    def padded(im):
        canvas = Image.new("RGBA", (N * 3 // 2, N * 3 // 2), (0, 0, 0, 0))
        canvas.paste(im, (N // 4, N // 4))
        return canvas

    # Older Android: a ready-made icon with rounded corners.
    corners = Image.new("L", (N * K, N * K), 0)
    ImageDraw.Draw(corners).rounded_rectangle((0, 0, N * K - 1, N * K - 1), int(N * K * 0.2), fill=255)
    rounded = full.copy()
    rounded.putalpha(shrink(corners))

    write_png(rounded, 256, "kantar_ikon.png")  # README

    # Notification icon: Android only uses its transparency and tints it; small, so no sound waves.
    b = Drawing(512, 512 + 11)
    truck(b)
    notification = paint(shrink(b.im), (255, 255, 255)).crop((234, 234, 790, 790))

    for name, scale in ANDROID.items():
        write_png(rounded, round(48 * scale), "android", f"mipmap-{name}", "ic_launcher.png")
        write_png(padded(foreground), round(108 * scale), "android", f"mipmap-{name}", "ic_launcher_foreground.png")
        write_png(padded(paint(dark, (255, 255, 255))), round(108 * scale), "android", f"mipmap-{name}", "ic_launcher_monochrome.png")
        # The second one replaces the background service plugin's own icon.
        for filename in ("ic_stat_kantar.png", "ic_bg_service_small.png"):
            write_png(notification, round(24 * scale), "android", f"drawable-{name}", filename)

    color = lambda r: "#%02X%02X%02X" % r
    write_xml({
        "mipmap-anydpi-v26/ic_launcher.xml":
            '<adaptive-icon xmlns:android="http://schemas.android.com/apk/res/android">\n'
            '    <background android:drawable="@drawable/ic_launcher_background" />\n'
            '    <foreground android:drawable="@mipmap/ic_launcher_foreground" />\n'
            '    <monochrome android:drawable="@mipmap/ic_launcher_monochrome" />\n'
            '</adaptive-icon>\n',
        "drawable/ic_launcher_background.xml":
            '<shape xmlns:android="http://schemas.android.com/apk/res/android">\n'
            f'    <gradient android:angle="270" android:startColor="{color(TOP)}" android:endColor="{color(BOTTOM)}" />\n'
            '</shape>\n',
    })
    print("icons/ written")


def write_xml(files):
    for name, content in files.items():
        path = os.path.join(OUT, "android", name)
        os.makedirs(os.path.dirname(path), exist_ok=True)
        with open(path, "w", encoding="utf-8") as f:
            f.write('<?xml version="1.0" encoding="utf-8"?>\n' + content)


def ios_sizes():
    """File names and pixel sizes from Xcode's icon list."""
    path = os.path.join(ROOT, "ios", "Runner", "Assets.xcassets", "AppIcon.appiconset", "Contents.json")
    for g in json.load(open(path, encoding="utf-8"))["images"]:
        yield g["filename"], round(float(g["size"].split("x")[0]) * int(g["scale"][0]))


if __name__ == "__main__":
    main()
