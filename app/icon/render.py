"""Render the app icon's PNGs from the SVGs beside this script.

Edit dead_bug_icon.svg, dead_bug_icon_foreground.svg or
dead_bug_icon_monochrome.svg, then from the api folder, whose pyproject.toml
lists Playwright in its "icon" dependency group:

    uv run --group icon ../app/icon/render.py

The first time, also install the browser it draws with:

    uv run --group icon playwright install chromium

See README.md beside this script for the whole workflow.

It draws each SVG in headless Chromium (so clip paths and masks look exactly as
they do in a browser) and writes:

- Android adaptive icon layers, per density: ic_launcher_foreground.png and
  ic_launcher_monochrome.png (108 dp square, transparent)
- Android legacy icons for Android 7 and older: ic_launcher.png (48 dp, a
  rounded square)
- Web: favicon.png, icons/Icon-192.png and Icon-512.png (rounded squares),
  and icons/Icon-maskable-192.png and -512.png (full bleed)

The adaptive icon's background colour isn't an image: it's
android/app/src/main/res/values/ic_launcher_background.xml.
"""

import asyncio
from pathlib import Path

from playwright.async_api import async_playwright

HERE = Path(__file__).resolve().parent
APP = HERE.parent
RES = APP / "android/app/src/main/res"

DENSITIES = {"mdpi": 1, "hdpi": 1.5, "xhdpi": 2, "xxhdpi": 3, "xxxhdpi": 4}

# Corner radius for icons shown as they are (not cropped by a launcher).
ROUNDED = "22%"


def jobs() -> list[tuple[str, Path, int, str]]:
    """(svg name, output path, size in px, corner radius)."""
    out = []
    for name, scale in DENSITIES.items():
        mipmap = RES / f"mipmap-{name}"
        out += [
            ("dead_bug_icon.svg", mipmap / "ic_launcher.png", round(48 * scale), ROUNDED),
            (
                "dead_bug_icon_foreground.svg",
                mipmap / "ic_launcher_foreground.png",
                round(108 * scale),
                "0",
            ),
            (
                "dead_bug_icon_monochrome.svg",
                mipmap / "ic_launcher_monochrome.png",
                round(108 * scale),
                "0",
            ),
        ]
    web = APP / "web"
    out += [
        ("dead_bug_icon.svg", web / "favicon.png", 32, ROUNDED),
        ("dead_bug_icon.svg", web / "icons/Icon-192.png", 192, ROUNDED),
        ("dead_bug_icon.svg", web / "icons/Icon-512.png", 512, ROUNDED),
        ("dead_bug_icon.svg", web / "icons/Icon-maskable-192.png", 192, "0"),
        ("dead_bug_icon.svg", web / "icons/Icon-maskable-512.png", 512, "0"),
    ]
    return out


def sized(svg: str, size: int) -> str:
    """The SVG element alone (no leading comment), drawn at size x size px."""
    svg = svg[svg.index("<svg") :]
    return svg.replace('width="108" height="108"', f'width="{size}" height="{size}"', 1)


async def main() -> None:
    sources = {name: (HERE / name).read_text() for name in {svg for svg, *_ in jobs()}}
    async with async_playwright() as p:
        browser = await p.chromium.launch()
        page = await browser.new_page()
        for svg, path, size, radius in jobs():
            await page.set_viewport_size({"width": size, "height": size})
            await page.set_content(
                '<html><body style="margin:0;background:transparent">'
                f'<div style="width:{size}px;height:{size}px;'
                f'border-radius:{radius};overflow:hidden">'
                f"{sized(sources[svg], size)}</div></body></html>"
            )
            path.parent.mkdir(parents=True, exist_ok=True)
            await page.screenshot(
                path=str(path),
                omit_background=True,
                clip={"x": 0, "y": 0, "width": size, "height": size},
            )
            print(f"{path.relative_to(APP)}  {size}px")
        await browser.close()


if __name__ == "__main__":
    asyncio.run(main())
