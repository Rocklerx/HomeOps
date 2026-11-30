"""Generates the HomeOps app icon for all platforms (requires Pillow).

Design: rounded square with a blue-to-teal gradient, a white house outline
and a pulse line through it (homelab + monitoring).
"""
import json
import os

from PIL import Image, ImageDraw

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SS = 4  # supersampling factor


def render(size: int, rounded: bool = True, padding: float = 0.0) -> Image.Image:
    s = size * SS
    img = Image.new("RGBA", (s, s), (0, 0, 0, 0))
    # Gradient background
    top = (76, 141, 255)
    bottom = (34, 195, 166)
    grad = Image.new("RGBA", (s, s))
    gd = ImageDraw.Draw(grad)
    for y in range(s):
        t = y / (s - 1)
        c = tuple(int(top[i] + (bottom[i] - top[i]) * t) for i in range(3)) + (255,)
        gd.line([(0, y), (s, y)], fill=c)
    mask = Image.new("L", (s, s), 0)
    md = ImageDraw.Draw(mask)
    inset = int(s * padding)
    if rounded:
        md.rounded_rectangle([inset, inset, s - 1 - inset, s - 1 - inset], radius=int((s - 2 * inset) * 0.22), fill=255)
    else:
        md.rectangle([inset, inset, s - 1 - inset, s - 1 - inset], fill=255)
    img.paste(grad, (0, 0), mask)

    d = ImageDraw.Draw(img)
    w = s - 2 * inset

    def P(x, y):
        return (inset + x * w, inset + y * w)

    stroke = int(w * 0.065)
    white = (255, 255, 255, 255)
    # House outline
    roof = [P(0.20, 0.50), P(0.50, 0.24), P(0.80, 0.50)]
    d.line(roof, fill=white, width=stroke, joint="curve")
    body = [P(0.28, 0.46), P(0.28, 0.78), P(0.72, 0.78), P(0.72, 0.46)]
    d.line(body, fill=white, width=stroke, joint="curve")
    # Heartbeat line inside the house, joining both walls
    pulse = [P(0.28, 0.63), P(0.39, 0.63), P(0.45, 0.53), P(0.51, 0.71), P(0.57, 0.57), P(0.62, 0.63), P(0.72, 0.63)]
    pulse_w = int(stroke * 0.85)
    d.line(pulse, fill=white, width=pulse_w, joint="curve")
    for pt in (roof[0], roof[2]):
        r = stroke / 2
        d.ellipse([pt[0] - r, pt[1] - r, pt[0] + r, pt[1] + r], fill=white)
    for pt in pulse[1:-1]:
        r = pulse_w / 2
        d.ellipse([pt[0] - r, pt[1] - r, pt[0] + r, pt[1] + r], fill=white)
    return img.resize((size, size), Image.LANCZOS)


def save(img: Image.Image, path: str):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    img.save(path)
    print("wrote", os.path.relpath(path, ROOT))


def main():
    # In-app logo
    save(render(512), os.path.join(ROOT, "assets", "images", "logo.png"))

    # Android launcher icons (legacy square-with-rounded-corners)
    android = {"mdpi": 48, "hdpi": 72, "xhdpi": 96, "xxhdpi": 144, "xxxhdpi": 192}
    for density, px in android.items():
        save(render(px), os.path.join(ROOT, "android", "app", "src", "main", "res", f"mipmap-{density}", "ic_launcher.png"))
    # Android adaptive icon foreground (108dp canvas, safe zone 66dp)
    for density, px in android.items():
        size = int(px * 108 / 48)
        fg = Image.new("RGBA", (size, size), (0, 0, 0, 0))
        inner = render(int(size * 0.72), rounded=True)
        fg.paste(inner, ((size - inner.width) // 2, (size - inner.height) // 2), inner)
        save(fg, os.path.join(ROOT, "android", "app", "src", "main", "res", f"mipmap-{density}", "ic_launcher_foreground.png"))

    # iOS app icons (opaque, square; iOS applies its own mask)
    iconset = os.path.join(ROOT, "ios", "Runner", "Assets.xcassets", "AppIcon.appiconset")
    with open(os.path.join(iconset, "Contents.json")) as f:
        contents = json.load(f)
    for entry in contents["images"]:
        fname = entry.get("filename")
        if not fname:
            continue
        base = float(entry["size"].split("x")[0])
        scale = int(entry["scale"].replace("x", ""))
        px = int(round(base * scale))
        img = render(px, rounded=False).convert("RGB")
        save(img, os.path.join(iconset, fname))

    # Windows .ico (multi-resolution)
    ico_path = os.path.join(ROOT, "windows", "runner", "resources", "app_icon.ico")
    big = render(256)
    big.save(ico_path, sizes=[(16, 16), (20, 20), (24, 24), (32, 32), (40, 40), (48, 48), (64, 64), (128, 128), (256, 256)])
    print("wrote", os.path.relpath(ico_path, ROOT))
    # Installer wizard images
    save(render(256), os.path.join(ROOT, "installer", "logo_256.png"))


if __name__ == "__main__":
    main()
