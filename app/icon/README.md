# App icon

A beetle on its back, legs kicking, in a sweatband: the dead bug. The SVGs here are
the source of truth; the PNGs Android and the web use are rendered from them.

| File | What |
|---|---|
| `dead_bug_icon.svg` | The full icon: the beetle on its near-black ground |
| `dead_bug_icon_foreground.svg` | The beetle alone, on transparent: Android's adaptive icon foreground |
| `dead_bug_icon_monochrome.svg` | One colour, details cut out: Android 13+ themed icons |
| `render.py` | Renders every PNG from the three SVGs |

All three are drawn on a 108 × 108 grid, Android's adaptive icon size in dp. Launchers
crop the outer edge to their own shape (circle, squircle…), so everything that matters
stays inside the central circle of diameter 66 (the safe zone).

Colours: ground `#1C1E1D`, body `#8FD3BE`, shell `#4F9580`, sweatband `#F0B46A`. The
adaptive icon's background isn't an image: it's the colour in
`../android/app/src/main/res/values/ic_launcher_background.xml`.

## Render the PNGs

Needs [uv](https://docs.astral.sh/uv/). The script's one dependency, Playwright, is in
the `icon` dependency group of `api/pyproject.toml`, so run it from the `api` folder:

```sh
cd api
uv run --group icon playwright install chromium   # once: the browser it draws with
uv run --group icon ../app/icon/render.py
```

It draws each SVG in headless Chromium, so clip paths and masks come out exactly as in
a browser, and writes 25 PNGs:

- `../android/app/src/main/res/mipmap-*/` (five densities): `ic_launcher_foreground.png`
  and `ic_launcher_monochrome.png` (the adaptive icon's layers, 108 dp), and
  `ic_launcher.png` (a rounded square for Android 7 and older, 48 dp)
- `../android/app/src/main/res/drawable-*/ic_notification.png` (five densities): the
  workout timer notification's status bar icon, 24 dp, the monochrome beetle cropped
  close so it fills the slot
- `../web/favicon.png`, `../web/icons/Icon-192.png` and `Icon-512.png` (rounded
  squares), and `Icon-maskable-192.png` and `-512.png` (full bleed, for installed web
  apps that crop to a shape)

To see a new icon on a phone, run the app again; if the launcher still shows the old one,
uninstall the app first (launchers cache icons). In a browser, hard-refresh.

## Editing

By hand: the SVGs are short and commented. The beetle sits in one group scaled into the
safe zone; the head and everything on it (sweatband, eye, antennae) is a group rotated
back 15° at the neck.

In Figma: drag `dead_bug_icon.svg` in and keep it in a 108 × 108 frame. When done,
select the frame, Export → SVG with "Include id" off, save over the file here, and run
`render.py`. Figma restructures what it exports (renamed ids, flattened groups), so the
first diff is noisy but it renders the same. Then update the foreground (the same
drawing without the background rectangle) and the monochrome version to match: the
monochrome one cuts details out with a mask, which is easier to edit by hand than in
Figma.
