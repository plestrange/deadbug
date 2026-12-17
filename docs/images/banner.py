# /// script
# dependencies = ["pillow"]
# ///
"""Draw the repository banner (1280 x 640, GitHub's social preview size): the beetle from
the adaptive icon's foreground, the name and a line about the app, on the icon's ground.

It's the README's header and the image uploaded as the repo's social preview (Settings,
General, Social preview), which GitHub can't take from a file. After changing it, upload
it there again.

    uv run docs/images/banner.py      # from the repo root; writes docs/images/banner.png

It draws from the rendered icon, so if the beetle changes, run app/icon/render.py first.
"""

from pathlib import Path

from PIL import Image, ImageDraw, ImageFont

ROOT = Path(__file__).resolve().parents[2]
FOREGROUND = ROOT / "app/android/app/src/main/res/mipmap-xxxhdpi/ic_launcher_foreground.png"
FONTS = ROOT / "app/assets/fonts"
OUT = ROOT / "docs/images/banner.png"

WIDTH, HEIGHT = 1280, 640
GROUND = (0x1C, 0x1E, 0x1D)
BODY = (0x8F, 0xD3, 0xBE)
SWEATBAND = (0xF0, 0xB4, 0x6A)
TEXT = (0xE6, 0xE8, 0xE7)


def main() -> None:
    banner = Image.new("RGB", (WIDTH, HEIGHT), GROUND)
    beetle = Image.open(FOREGROUND).convert("RGBA")
    # The foreground is 108 dp with the beetle inside the central 66 (the safe zone).
    margin = round(beetle.width * (108 - 66) / 2 / 108)
    beetle = beetle.crop((margin, margin, beetle.width - margin, beetle.width - margin))
    beetle = beetle.resize((380, 380), Image.LANCZOS)
    banner.paste(beetle, (110, (HEIGHT - 380) // 2), beetle)

    draw = ImageDraw.Draw(banner)
    title = ImageFont.truetype(FONTS / "Manrope-ExtraBold.ttf", 112)
    line = ImageFont.truetype(FONTS / "Manrope-Medium.ttf", 38)
    x = 560
    draw.text((x, 208), "Dead Bug", font=title, fill=BODY)
    draw.text((x, 350), "Circuits, holds and per-side timers,", font=line, fill=TEXT)
    draw.text((x, 400), "offline first. Flutter + FastAPI.", font=line, fill=TEXT)
    draw.rectangle((x, 470, x + 120, 478), fill=SWEATBAND)

    OUT.parent.mkdir(parents=True, exist_ok=True)
    banner.save(OUT, optimize=True)
    print(f"Wrote {OUT.relative_to(ROOT)}")


if __name__ == "__main__":
    main()
