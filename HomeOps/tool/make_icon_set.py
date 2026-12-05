"""HomeOps 1.7.0: the 10 app icons to pick in Settings -> Display -> App icon
(requires Pillow).

Owner (1.7.0): "need customisable icons for the app, do it with 10 pre
defined icons as per your taste or internet taste, make it a option inside
settings".

All ten keep the HomeOps mark of tool/make_icons.py (a house with a pulse
line: homelab + monitoring); "Classic" is the icon since 1.0. Writes:

  Android  res/mipmap-<dpi>/ic_launcher_<key>.png        (before Android 8)
           res/mipmap-<dpi>/ic_launcher_<key>_bg.png      (adaptive layers)
           res/mipmap-<dpi>/ic_launcher_<key>_fg.png
           res/mipmap-<dpi>/ic_launcher_mono.png          (themed icons)
           res/mipmap-anydpi-v26/ic_launcher_<key>.xml
  iPhone   Assets.xcassets/AppIcon-<Name>.appiconset      (the nine others;
           Classic is AppIcon itself)
  App      assets/icons/<key>.png                         (the previews)
  Web      web/favicon.png, web/icons/Icon-<px>.png,      (HomeOps Web: the
           Icon-maskable-<px>.png, apple-touch-icon.png    Classic icon)

"python tool/make_icon_set.py web" writes only the web icons.
"""
import json
import os
import sys

from PIL import Image, ImageDraw, ImageFilter

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SS = 4  # supersampling factor

# key, name, background (v = top to bottom, d = top left to bottom right),
# line colour (or a gradient), extras.
ICONS = [
    dict(key="classic", name="Classic", bg=("v", (76, 141, 255), (34, 195, 166)), line=(255, 255, 255)),
    dict(key="midnight", name="Midnight", bg=("v", (18, 26, 60), (4, 7, 22)), line=(150, 244, 255), glow=(0, 190, 255)),
    dict(key="glass", name="Glass", bg=("d", (126, 186, 255), (196, 160, 255)), line=(255, 255, 255), panel=True),
    dict(key="sunset", name="Sunset", bg=("v", (255, 176, 84), (236, 64, 122)), line=(255, 255, 255)),
    dict(key="aurora", name="Aurora", bg=("d", (112, 72, 255), (0, 208, 186)), line=(255, 255, 255)),
    dict(key="forest", name="Forest", bg=("v", (52, 168, 96), (10, 82, 62)), line=(255, 255, 255)),
    dict(key="terminal", name="Terminal", bg=("v", (36, 40, 44), (12, 14, 16)), line=(96, 255, 128), glow=(30, 210, 80)),
    dict(key="light", name="Light", bg=("v", (255, 255, 255), (228, 233, 240)), line=(30, 34, 42)),
    dict(key="dark", name="Dark", bg=("v", (34, 34, 38), (6, 6, 8)), line=(255, 255, 255)),
    dict(key="gold", name="Gold", bg=("v", (30, 26, 20), (8, 7, 5)), line=("grad", (255, 228, 156), (190, 136, 46))),
]


def gradient(s: int, spec, area=None) -> Image.Image:
    """A full square of side s; area = (x0, y0, x1, y1) where the gradient
    runs (outside it the end colours continue)."""
    kind, a, b = spec
    x0, y0, x1, y1 = area or (0, 0, s, s)
    img = Image.new("RGBA", (s, s))
    px = img.load()
    if kind == "v":
        d = ImageDraw.Draw(img)
        for y in range(s):
            t = min(1.0, max(0.0, (y - y0) / max(1, (y1 - y0 - 1))))
            c = tuple(int(a[i] + (b[i] - a[i]) * t) for i in range(3)) + (255,)
            d.line([(0, y), (s, y)], fill=c)
        return img
    # Diagonal: the colour by (x + y); row y is the strip from y on.
    span = max(1, (x1 - x0) + (y1 - y0) - 2)
    strip = Image.new("RGBA", (2 * s, 1))
    sp = strip.load()
    for k in range(2 * s):
        t = min(1.0, max(0.0, (k - x0 - y0) / span))
        sp[k, 0] = tuple(int(a[i] + (b[i] - a[i]) * t) for i in range(3)) + (255,)
    for y in range(s):
        img.paste(strip.crop((y, 0, y + s, 1)), (0, y))
    del px
    return img


def glyph_mask(s: int, x0: float, y0: float, w: float) -> Image.Image:
    """The house and pulse line as a mask; the icon square is (x0, y0, w)."""
    m = Image.new("L", (s, s), 0)
    d = ImageDraw.Draw(m)

    def P(x, y):
        return (x0 + x * w, y0 + y * w)

    stroke = int(w * 0.065)
    roof = [P(0.20, 0.50), P(0.50, 0.24), P(0.80, 0.50)]
    d.line(roof, fill=255, width=stroke, joint="curve")
    body = [P(0.28, 0.46), P(0.28, 0.78), P(0.72, 0.78), P(0.72, 0.46)]
    d.line(body, fill=255, width=stroke, joint="curve")
    pulse = [P(0.28, 0.63), P(0.39, 0.63), P(0.45, 0.53), P(0.51, 0.71), P(0.57, 0.57), P(0.62, 0.63), P(0.72, 0.63)]
    pulse_w = int(stroke * 0.85)
    d.line(pulse, fill=255, width=pulse_w, joint="curve")
    for pt in (roof[0], roof[2]):
        r = stroke / 2
        d.ellipse([pt[0] - r, pt[1] - r, pt[0] + r, pt[1] + r], fill=255)
    for pt in pulse[1:-1]:
        r = pulse_w / 2
        d.ellipse([pt[0] - r, pt[1] - r, pt[0] + r, pt[1] + r], fill=255)
    return m


def paint_glyph(canvas: Image.Image, icon: dict, x0: float, y0: float, w: float):
    s = canvas.width
    mask = glyph_mask(s, x0, y0, w)
    if icon.get("glow"):
        glow = mask.filter(ImageFilter.GaussianBlur(radius=w * 0.045))
        layer = Image.new("RGBA", (s, s), icon["glow"] + (0,))
        layer.putalpha(glow.point(lambda v: min(255, int(v * 1.6))))
        canvas.alpha_composite(layer)
    if icon.get("panel"):
        # A soft shadow under the lines on the glass.
        sh = mask.filter(ImageFilter.GaussianBlur(radius=w * 0.02))
        layer = Image.new("RGBA", (s, s), (40, 30, 90, 0))
        layer.putalpha(sh.point(lambda v: int(v * 0.35)))
        canvas.alpha_composite(layer, (0, int(w * 0.012)))
    line = icon["line"]
    if line[0] == "grad":
        top = int(y0 + 0.24 * w)
        bottom = int(y0 + 0.78 * w)
        paint = gradient(s, ("v", line[1], line[2]), (0, top, s, bottom))
    else:
        paint = Image.new("RGBA", (s, s), tuple(line) + (255,))
    paint.putalpha(mask)
    canvas.alpha_composite(paint)


def paint_panel(canvas: Image.Image, x0: float, y0: float, w: float):
    """Frosted glass square behind the mark (iOS 26 Liquid Glass look)."""
    s = canvas.width
    inset = w * 0.13
    box = [x0 + inset, y0 + inset, x0 + w - inset, y0 + w - inset]
    layer = Image.new("RGBA", (s, s), (0, 0, 0, 0))
    d = ImageDraw.Draw(layer)
    r = int((w - 2 * inset) * 0.24)
    d.rounded_rectangle(box, radius=r, fill=(255, 255, 255, 70), outline=(255, 255, 255, 150), width=max(1, int(w * 0.012)))
    # The light falls from above: the top half a little brighter.
    hl = Image.new("RGBA", (s, s), (0, 0, 0, 0))
    hd = ImageDraw.Draw(hl)
    hd.rounded_rectangle([box[0], box[1], box[2], (box[1] + box[3]) / 2], radius=r, fill=(255, 255, 255, 34))
    canvas.alpha_composite(layer.filter(ImageFilter.GaussianBlur(radius=w * 0.002)))
    canvas.alpha_composite(hl)


def full(size: int, icon: dict, rounded: bool) -> Image.Image:
    """The whole icon (iPhone: square; Android before 8 and the previews:
    rounded corners)."""
    s = size * SS
    img = gradient(s, icon["bg"])
    if icon.get("panel"):
        paint_panel(img, 0, 0, s)
    paint_glyph(img, icon, 0, 0, s)
    if rounded:
        mask = Image.new("L", (s, s), 0)
        ImageDraw.Draw(mask).rounded_rectangle([0, 0, s - 1, s - 1], radius=int(s * 0.22), fill=255)
        out = Image.new("RGBA", (s, s), (0, 0, 0, 0))
        out.paste(img, (0, 0), mask)
        img = out
    return img.resize((size, size), Image.LANCZOS)


def adaptive(size: int, icon: dict):
    """Android 8+ layers on the 108 dp canvas; the icon square is its middle
    72 dp (the mark stays inside the 66 dp safe circle)."""
    s = size * SS
    x0 = s * 18 / 108
    w = s * 72 / 108
    bg = gradient(s, icon["bg"], (int(x0), int(x0), int(x0 + w), int(x0 + w)))
    if icon.get("panel"):
        paint_panel(bg, x0, x0, w)
    fg = Image.new("RGBA", (s, s), (0, 0, 0, 0))
    paint_glyph(fg, icon, x0, x0, w)
    mono = Image.new("RGBA", (s, s), (0, 0, 0, 0))
    white = Image.new("RGBA", (s, s), (255, 255, 255, 255))
    white.putalpha(glyph_mask(s, x0, x0, w))
    mono.alpha_composite(white)
    return [im.resize((size, size), Image.LANCZOS) for im in (bg, fg, mono)]


def save(img: Image.Image, path: str):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    img.save(path, optimize=True)


def main():
    res = os.path.join(ROOT, "android", "app", "src", "main", "res")
    legacy = {"mdpi": 48, "hdpi": 72, "xhdpi": 96, "xxhdpi": 144, "xxxhdpi": 192}
    count = 0
    for icon in ICONS:
        key = icon["key"]
        for dpi, px in legacy.items():
            save(full(px, icon, rounded=True), os.path.join(res, f"mipmap-{dpi}", f"ic_launcher_{key}.png"))
            bg, fg, mono = adaptive(px * 108 // 48, icon)
            save(bg, os.path.join(res, f"mipmap-{dpi}", f"ic_launcher_{key}_bg.png"))
            save(fg, os.path.join(res, f"mipmap-{dpi}", f"ic_launcher_{key}_fg.png"))
            if key == "classic":
                save(mono, os.path.join(res, f"mipmap-{dpi}", "ic_launcher_mono.png"))
            count += 3
        xml = (
            '<?xml version="1.0" encoding="utf-8"?>\n'
            "<!-- HomeOps app icon \"" + icon["name"] + "\" (1.7.0, tool/make_icon_set.py). -->\n"
            '<adaptive-icon xmlns:android="http://schemas.android.com/apk/res/android">\n'
            f'    <background android:drawable="@mipmap/ic_launcher_{key}_bg" />\n'
            f'    <foreground android:drawable="@mipmap/ic_launcher_{key}_fg" />\n'
            '    <monochrome android:drawable="@mipmap/ic_launcher_mono" />\n'
            "</adaptive-icon>\n"
        )
        path = os.path.join(res, "mipmap-anydpi-v26", f"ic_launcher_{key}.xml")
        os.makedirs(os.path.dirname(path), exist_ok=True)
        with open(path, "w", encoding="utf-8", newline="\n") as f:
            f.write(xml)

        # iPhone alternate icons (opaque, square; iOS rounds them itself).
        if key != "classic":
            name = "AppIcon-" + icon["name"]
            folder = os.path.join(ROOT, "ios", "Runner", "Assets.xcassets", name + ".appiconset")
            save(full(1024, icon, rounded=False).convert("RGB"), os.path.join(folder, name + "-1024.png"))
            contents = {
                "images": [{"filename": name + "-1024.png", "idiom": "universal", "platform": "ios", "size": "1024x1024"}],
                "info": {"author": "xcode", "version": 1},
            }
            with open(os.path.join(folder, "Contents.json"), "w", encoding="utf-8", newline="\n") as f:
                json.dump(contents, f, indent=2)
                f.write("\n")

        # The preview in Settings.
        save(full(144, icon, rounded=True), os.path.join(ROOT, "assets", "icons", f"{key}.png"))
    print("ICONS_DONE", len(ICONS), "icons,", count, "Android layers,", web_icons(), "web icons")


def web_icons() -> int:
    """HomeOps Web (1.7.0): the browser tab, the home screen of a phone or
    tablet and installed web apps get the Classic icon (a browser cannot
    switch the icon, so only Classic)."""
    icon = ICONS[0]
    web = os.path.join(ROOT, "web")
    save(full(48, icon, rounded=True), os.path.join(web, "favicon.png"))
    for px in (192, 512):
        save(full(px, icon, rounded=True), os.path.join(web, "icons", f"Icon-{px}.png"))
        # Maskable: full bleed, the mark well inside the 80 % safe circle.
        bg, fg, _ = adaptive(px, icon)
        bg.alpha_composite(fg)
        save(bg.convert("RGB"), os.path.join(web, "icons", f"Icon-maskable-{px}.png"))
    # iPhone / iPad "Add to Home Screen": opaque and square (iOS rounds it).
    save(full(180, icon, rounded=False).convert("RGB"), os.path.join(web, "icons", "apple-touch-icon.png"))
    return 6


if __name__ == "__main__":
    if "web" in sys.argv[1:]:
        print("WEB_ICONS_DONE", web_icons(), "web icons")
    else:
        main()
