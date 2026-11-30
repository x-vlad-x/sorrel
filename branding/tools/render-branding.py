#!/usr/bin/env python3
"""Generate the Firefox branding directory for Furifox from the design masters.

Input : branding/design/furifox-logo-master.svg, furifox-symbolic.svg (CC BY-SA 4.0, ours)
        Adwaita Sans (SIL OFL 1.1) for the "Furifox" wordmark outlines
Output: branding/furifox/   -> copied verbatim to <firefox>/browser/branding/furifox
        branding/icons/     -> hicolor PNG/SVG set for packaging (desktop/launcher icons)

Usage:  python3 -I branding/tools/render-branding.py
Needs:  rsvg-convert (librsvg), Pillow, fontTools. Deterministic: same inputs -> same bytes
        (PNG metadata stripped), so regenerating is safe and reviewable.
"""
import io
import os
import shutil
import subprocess
import sys

from fontTools.pens.svgPathPen import SVGPathPen
from fontTools.pens.transformPen import TransformPen
from fontTools.ttLib import TTFont
from fontTools.varLib import instancer
from PIL import Image

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
DESIGN = os.path.join(ROOT, "branding", "design")
OUT = os.path.join(ROOT, "branding", "furifox")
ICONS = os.path.join(ROOT, "branding", "icons")
MASTER = os.path.join(DESIGN, "furifox-logo-master.svg")
SYMBOLIC = os.path.join(DESIGN, "furifox-symbolic.svg")
# Furifox default prefs are appended to the branding's pref/firefox-branding.js. That file is in
# the packager's manifest (browser/installer/package-manifest.in lists default-pref files one by
# one, so an extra file would silently not be packaged) and is read after firefox.js (reverse
# alphabetical order, modules/libpref/Preferences.cpp), so it overrides Firefox's defaults while
# user prefs still override it. debugger.js, read last, only holds devtools prefs.
PREFS = os.path.join(ROOT, "config", "prefs", "furifox.js")
FONT = "/usr/share/fonts/Adwaita/AdwaitaSans-Regular.ttf"
# Upstream Firefox 161 "unofficial" branding: only for files we keep byte-identical (MPL-2.0).
UNOFFICIAL = os.path.join(os.environ.get("FURIFOX_SRC", os.path.expanduser("~/furifox-work/firefox")),
                          "browser", "branding", "unofficial")

NAVY = "#1b2a3b"
MPL = ("# This Source Code Form is subject to the terms of the Mozilla Public\n"
       "# License, v. 2.0. If a copy of the MPL was not distributed with this\n"
       "# file, You can obtain one at http://mozilla.org/MPL/2.0/.\n\n")
MPL_C = ("/* This Source Code Form is subject to the terms of the Mozilla Public\n"
         " * License, v. 2.0. If a copy of the MPL was not distributed with this\n"
         " * file, You can obtain one at http://mozilla.org/MPL/2.0/. */\n\n")
ART_HEADER_SVG = ("<!-- Furifox artwork. Copyright (c) 2026 Furifox project, CC BY-SA 4.0 (branding/LICENSE).\n"
                  "     Not the Firefox logo; not affiliated with Mozilla or FuriLabs. -->\n")


def render_svg(svg_path, size):
    png = subprocess.run(["rsvg-convert", "-w", str(size), "-h", str(size), svg_path],
                         capture_output=True, check=True).stdout
    return Image.open(io.BytesIO(png)).convert("RGBA")


def save_png(img, path):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    img.save(path, format="PNG", optimize=True)  # Pillow writes no timestamps


def wordmark_svg(fill, text="Furifox", weight=700):
    """Outline `text` in Adwaita Sans at `weight` as one SVG path (y down, cap height = top)."""
    font = TTFont(FONT)
    if "fvar" in font:
        font = instancer.instantiateVariableFont(font, {"wght": weight}, inplace=False)
    gs = font.getGlyphSet()
    cmap = font.getBestCmap()
    hmtx = font["hmtx"]
    upm = font["head"].unitsPerEm
    ascent = font["OS/2"].sCapHeight or int(upm * 0.7)
    # lower-case "f" ascenders reach above cap height: use the real ascender for the box
    top = max(ascent, int(font["hhea"].ascent * 0.78))
    pen = SVGPathPen(gs)
    x = 0
    for ch in text:
        gname = cmap[ord(ch)]
        gs[gname].draw(TransformPen(pen, (1, 0, 0, -1, x, top)))
        x += hmtx[gname][0]
    height = top + int(upm * 0.02)
    return (f'{ART_HEADER_SVG}<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 {x} {height}"'
            f' fill="{fill}">\n  <path d="{pen.getCommands()}"/>\n</svg>\n')


def main():
    if not shutil.which("rsvg-convert"):
        sys.exit("rsvg-convert not found")
    if os.path.isdir(OUT):
        shutil.rmtree(OUT)
    for d in ("content", os.path.join("locales", "en-US"), "pref"):
        os.makedirs(os.path.join(OUT, d))

    # --- application icons (GTK window/default icons + about/internal pages)
    for s in (16, 22, 24, 32, 48, 64, 128, 256):
        save_png(render_svg(MASTER, s), os.path.join(OUT, f"default{s}.png"))
    for name, s in (("about-logo.png", 192), ("about-logo@2x.png", 384),
                    ("about-logo-private.png", 192), ("about-logo-private@2x.png", 384)):
        save_png(render_svg(MASTER, s), os.path.join(OUT, "content", name))
    about = Image.new("RGBA", (300, 236), (0, 0, 0, 0))
    about.alpha_composite(render_svg(MASTER, 236), (32, 0))
    save_png(about, os.path.join(OUT, "content", "about.png"))
    shutil.copy(MASTER, os.path.join(OUT, "content", "about-logo.svg"))
    # document.ico: image of the migration wizard's "import from file" entry
    render_svg(MASTER, 256).save(os.path.join(OUT, "document.ico"), format="ICO",
                                 sizes=[(16, 16), (32, 32), (48, 48), (256, 256)])

    # --- wordmarks (outlined text, context-fill like upstream)
    with open(os.path.join(OUT, "content", "about-wordmark.svg"), "w") as f:
        f.write(wordmark_svg("context-fill"))
    with open(os.path.join(OUT, "content", "firefox-wordmark.svg"), "w") as f:
        f.write(wordmark_svg("context-fill light-dark(#1b2a3b, #fbfbfe)"))

    # --- generic PDF document icon: upstream file carries no Mozilla marks (MPL-2.0); keep it
    shutil.copy(os.path.join(UNOFFICIAL, "content", "document_pdf.svg"),
                os.path.join(OUT, "content", "document_pdf.svg"))

    files = {
        "configure.sh": MPL + "MOZ_APP_DISPLAYNAME=Furifox\nMOZ_MACBUNDLE_ID=furifox\n",
        "moz.build": MPL + 'DIRS += ["content", "locales"]\n\nDIST_SUBDIR = "browser"\nexport("DIST_SUBDIR")\n\n'
                           'include("../branding-common.mozbuild")\nFirefoxBranding()\n',
        "content/moz.build": MPL + 'JAR_MANIFESTS += ["jar.mn"]\n',
        "content/jar.mn": MPL +
            "browser.jar:\n% content branding %content/branding/ contentaccessible=yes\n"
            "  content/branding/about.png\n  content/branding/about-logo.png\n"
            "  content/branding/about-logo.svg\n  content/branding/about-logo@2x.png\n"
            "  content/branding/about-wordmark.svg\n  content/branding/about-logo-private.png\n"
            "  content/branding/about-logo-private@2x.png\n"
            "  content/branding/document.ico                  (../document.ico)\n"
            "  content/branding/document_pdf.svg\n  content/branding/firefox-wordmark.svg\n"
            "  content/branding/icon16.png                    (../default16.png)\n"
            "  content/branding/icon32.png                    (../default32.png)\n"
            "  content/branding/icon48.png                    (../default48.png)\n"
            "  content/branding/icon64.png                    (../default64.png)\n"
            "  content/branding/icon128.png                   (../default128.png)\n"
            "  content/branding/aboutDialog.css\n",
        "content/aboutDialog.css": MPL_C +
            "@media not ((prefers-contrast) and (prefers-color-scheme: light)) {\n"
            f"  #aboutDialogContainer {{\n    background-color: {NAVY};\n    color: #fff;\n"
            "    color-scheme: dark;\n  }\n\n"
            "  #bottomBox {\n    background-color: hsla(212, 37%, 10%, 0.5);\n  }\n}\n\n"
            "#rightBox {\n  background-size: auto 44px;\n  margin-inline: 30px;\n  padding-top: 64px;\n}\n\n"
            "#bottomBox {\n  padding: 15px 10px;\n}\n",
        "locales/moz.build": MPL + 'JAR_MANIFESTS += ["jar.mn"]\n',
        "locales/jar.mn": MPL +
            "[localization] @AB_CD@.jar:\n  branding                                          (en-US/**/*.ftl)\n\n"
            "@AB_CD@.jar:\n% locale branding @AB_CD@ %locale/branding/\n"
            "  locale/branding/brand.properties (en-US/brand.properties)\n",
        "locales/en-US/brand.ftl": MPL +
            "## Furifox brand. Furifox is an independent build of Firefox; it must not use\n"
            "## the Firefox or Mozilla names as its own product or vendor name.\n\n"
            "-brand-shorter-name = Furifox\n-brand-short-name = Furifox\n"
            "-brand-shortcut-name = Furifox\n-brand-full-name = Furifox\n"
            "# This brand name can be used in messages where the product name needs to\n"
            "# remain unchanged across different versions (Nightly, Beta, etc.).\n"
            "-brand-product-name = Furifox\n-vendor-short-name = Furifox\n"
            "trademarkInfo = Furifox is an independent build of Mozilla Firefox for FuriOS. "
            "Firefox and the Firefox logos are trademarks of the Mozilla Foundation. "
            "Furifox is not affiliated with or endorsed by Mozilla or FuriLabs.\n",
        "locales/en-US/brand.properties": MPL +
            "brandShorterName=Furifox\nbrandShortName=Furifox\nbrandFullName=Furifox\n",
        "pref/firefox-branding.js": MPL_C +
            "// Furifox branding prefs. Updates come from the FuriOS package manager\n"
            "// (the updater is disabled at build time), so there are no update URLs.\n"
            'pref("startup.homepage_override_url", "");\n'
            'pref("startup.homepage_welcome_url", "");\n'
            'pref("startup.homepage_welcome_url.additional", "");\n'
            'pref("app.update.url.manual", "");\n'
            'pref("app.update.url.details", "");\n'
            "// Number of usages of the web console.\n"
            "// If this is less than 5, then pasting code into the web console is disabled\n"
            'pref("devtools.selfxss.count", 5);\n'
            "\n// ===== Furifox default prefs: generated from config/prefs/furifox.js =====\n\n"
            + open(PREFS).read(),
    }
    for rel, text in files.items():
        with open(os.path.join(OUT, rel), "w") as f:
            f.write(text)

    # --- packaging icon set (hicolor theme, app id "furifox")
    if os.path.isdir(ICONS):
        shutil.rmtree(ICONS)
    for s in (16, 22, 24, 32, 48, 64, 128, 256, 512):
        save_png(render_svg(MASTER, s), os.path.join(ICONS, "hicolor", f"{s}x{s}", "apps", "furifox.png"))
    for sub, src, name in (("scalable", MASTER, "furifox.svg"), ("symbolic", SYMBOLIC, "furifox-symbolic.svg")):
        os.makedirs(os.path.join(ICONS, "hicolor", sub, "apps"))
        shutil.copy(src, os.path.join(ICONS, "hicolor", sub, "apps", name))
    print("wrote", OUT, "and", ICONS)


if __name__ == "__main__":
    main()
