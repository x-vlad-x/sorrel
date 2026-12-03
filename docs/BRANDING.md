# Sorrel branding

## Name and descriptor

The name is **Sorrel**, written with a capital S in text and in lower case (`sorrel`) for the
package, the command and other identifiers. The app id is `io.github.x_vlad_x.Sorrel`.

Where the name needs explaining, use this descriptor and disclaimer:

> Sorrel, an independent web browser for the FuriPhone FLX1s, built from the Mozilla Firefox source
> code. Not affiliated with Mozilla or FuriLabs. Firefox is a trademark of the Mozilla Foundation.

## Why the name changed

The project was called Furifox before its first public release. Mozilla's trademark guidance does
not allow a modified build to use the Firefox name or logo as its own brand, and a "-fox" name or
fox imagery suggests a Mozilla product; "Furi-" in turn suggested a FuriLabs product. Sorrel is
unrelated to both. See [D30](DECISIONS.md#d30-rename-to-sorrel).

## Artwork

The icon is a pale sorrel leaf (*Rumex acetosa*) inlaid in a rust-red enamel tile. It is an
original design, not derived from the Firefox logo. The wordmark is the lower-case word "sorrel",
outlined from Adwaita Sans (SIL Open Font License 1.1).

The artwork is © 2026 Vladislav Shadiuk, licensed under
[CC BY-SA 4.0](https://creativecommons.org/licenses/by-sa/4.0/); the build files of the branding
directory are MPL 2.0. Details are in [`branding/LICENSE`](../branding/LICENSE).

The SVG masters are `branding/design/sorrel-*.svg` (icon, symbolic icon, wordmarks, lockups).
Everything else is generated from them:

```bash
/usr/bin/python3 -I branding/tools/render-branding.py
```

This needs `rsvg-convert` (librsvg) and Pillow, and writes `branding/sorrel/` (copied into the
Firefox tree as `browser/branding/sorrel`, see [BUILDING.md](BUILDING.md#changing-a-patch)) and the
hicolor icon set in `branding/icons/hicolor/`. The output is deterministic, so the generated files
can be reviewed in a diff.

## Colours

| Use | Colour |
|---|---|
| Ink: wordmark on light backgrounds | `#a3502c` |
| Dark: about dialog background | `#241f31` |
| Wordmark on dark backgrounds | `#f6f5f4` |
| Icon tile | `#a9532d`, edge `#6e321c`, highlight `#c46a3e` |
| Icon leaf | `#f6f5f4`, `#e3d6c8`, veins `#c9a68c` |

## Using the name and the artwork

- Do not show the Sorrel icon or wordmark next to, or combined with, the Firefox or Mozilla logos,
  and do not call Sorrel "Firefox" or a Mozilla or FuriLabs product.
- Saying that Sorrel is built from the Firefox source code is fine; use the descriptor above.
- Do not change the colours or proportions of the icon when it represents Sorrel. Derived artwork
  is welcome under the terms of CC BY-SA 4.0, but it must not look like the official Sorrel icon.
- A modified build that you distribute should use its own name and icon.
