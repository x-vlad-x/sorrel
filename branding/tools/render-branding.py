#!/usr/bin/env python3
"""Generate the Firefox branding directory for Sorrel from the design masters.

Input : branding/design/sorrel-icon.svg, sorrel-symbolic.svg, sorrel-wordmark.svg (CC BY-SA 4.0,
        ours; the wordmark is already outlined from Adwaita Sans, SIL OFL 1.1)
Output: branding/sorrel/    -> copied verbatim to <firefox>/browser/branding/sorrel
        branding/icons/     -> hicolor PNG/SVG set for packaging (desktop/launcher icons)

Usage:  python3 -I branding/tools/render-branding.py
Needs:  rsvg-convert (librsvg), Pillow. Deterministic: same inputs -> same bytes
        (PNG metadata stripped), so regenerating is safe and reviewable.
"""
import io
import os
import re
import shutil
import subprocess
import sys

from PIL import Image

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
DESIGN = os.path.join(ROOT, "branding", "design")
OUT = os.path.join(ROOT, "branding", "sorrel")
ICONS = os.path.join(ROOT, "branding", "icons")
MASTER = os.path.join(DESIGN, "sorrel-icon.svg")
SYMBOLIC = os.path.join(DESIGN, "sorrel-symbolic.svg")
WORDMARK = os.path.join(DESIGN, "sorrel-wordmark.svg")
# Sorrel default prefs are appended to the branding's pref/firefox-branding.js. That file is in
# the packager's manifest (browser/installer/package-manifest.in lists default-pref files one by
# one, so an extra file would silently not be packaged) and is read after firefox.js (reverse
# alphabetical order, modules/libpref/Preferences.cpp), so it overrides Firefox's defaults while
# user prefs still override it. debugger.js, read last, only holds devtools prefs.
PREFS = os.path.join(ROOT, "config", "prefs", "sorrel.js")
# Upstream Firefox 161 "unofficial" branding: only for files we keep byte-identical (MPL-2.0).
def _work_dir():
    """SORREL_WORK as chosen by build/scripts/work-dir.sh."""
    env = os.environ.get("SORREL_WORK") or os.environ.get("FURIFOX_WORK")
    if env:
        return env
    new, old = os.path.expanduser("~/sorrel-work"), os.path.expanduser("~/furifox-work")
    return old if not os.path.isdir(new) and os.path.isdir(old) else new


_src = os.environ.get("SORREL_SRC") or os.environ.get("FURIFOX_SRC") or os.path.join(_work_dir(), "firefox")
UNOFFICIAL = os.path.join(_src, "browser", "branding", "unofficial")

# Palette (docs/BRANDING.md): leaf ink on light backgrounds, GNOME dark for the about dialog.
INK = "#a3502c"
DARK = "#241f31"
MPL = ("# This Source Code Form is subject to the terms of the Mozilla Public\n"
       "# License, v. 2.0. If a copy of the MPL was not distributed with this\n"
       "# file, You can obtain one at http://mozilla.org/MPL/2.0/.\n\n")
MPL_C = ("/* This Source Code Form is subject to the terms of the Mozilla Public\n"
         " * License, v. 2.0. If a copy of the MPL was not distributed with this\n"
         " * file, You can obtain one at http://mozilla.org/MPL/2.0/. */\n\n")
ART_HEADER_SVG = ("<!-- Sorrel artwork. Copyright (c) 2026 Vladislav Shadiuk, CC BY-SA 4.0 (branding/LICENSE).\n"
                  "     Not the Firefox logo; not affiliated with Mozilla or FuriLabs. -->\n")


def render_svg(svg_path, size):
    png = subprocess.run(["rsvg-convert", "-w", str(size), "-h", str(size), svg_path],
                         capture_output=True, check=True).stdout
    return Image.open(io.BytesIO(png)).convert("RGBA")


def save_png(img, path):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    img.save(path, format="PNG", optimize=True)  # Pillow writes no timestamps


def wordmark_svg(fill):
    """The outlined master wordmark (lowercase "sorrel") with another fill, e.g. context-fill."""
    text = open(WORDMARK).read()
    view = re.search(r'viewBox="([^"]+)"', text).group(1)
    paths = re.findall(r'<path[^>]* d="([^"]+)"', text)
    if len(paths) != 1:
        sys.exit(f"{WORDMARK}: expected one outlined path, found {len(paths)}")
    return (f'{ART_HEADER_SVG}<svg xmlns="http://www.w3.org/2000/svg" viewBox="{view}"'
            f' fill="{fill}">\n  <path d="{paths[0]}"/>\n</svg>\n')


def sniffable_svg(text):
    """The notice comment moved inside the root element. gdk-pixbuf recognises an SVG by finding
    "<svg" in the first bytes of the file; behind the ~270-byte notice it does not, and Phosh's
    overview then shows the missing-image icon for the window (GTK 3 loads the scalable icon there,
    while the app grid picks a PNG size)."""
    m = re.match(r"(<\?xml[^>]*\?>\n)(<!--.*?-->)\n(<svg[^>]*>\n)", text, re.S)
    assert m, "sniffable_svg: unexpected SVG header"
    return m.group(1) + m.group(3) + "  " + m.group(2).replace("\n     ", "\n       ") + "\n" + text[m.end():]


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
        f.write(wordmark_svg(f"context-fill light-dark({INK}, #f6f5f4)"))

    # --- generic PDF document icon: upstream file carries no Mozilla marks (MPL-2.0); keep it
    shutil.copy(os.path.join(UNOFFICIAL, "content", "document_pdf.svg"),
                os.path.join(OUT, "content", "document_pdf.svg"))

    files = {
        "configure.sh": MPL + "MOZ_APP_DISPLAYNAME=Sorrel\nMOZ_MACBUNDLE_ID=sorrel\n",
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
            f"  #aboutDialogContainer {{\n    background-color: {DARK};\n    color: #fff;\n"
            "    color-scheme: dark;\n  }\n\n"
            "  #bottomBox {\n    background-color: hsla(258, 22%, 8%, 0.5);\n  }\n}\n\n"
            "#rightBox {\n  background-size: auto 44px;\n  margin-inline: 30px;\n  padding-top: 64px;\n}\n\n"
            "#bottomBox {\n  padding: 15px 10px;\n}\n\n"
            "/* The upstream paragraphs name the vendor as a global community and ask for donations to the\n"
            "   Mozilla Foundation. Neither fits Sorrel: the dialog keeps the version, the links and the\n"
            "   trademark notice. */\n"
            "#communityDesc,\n#communityExperimentalDesc,\n#contributeDesc,\n#contributeDescReferrals {\n"
            "  display: none !important;\n}\n",
        "locales/moz.build": MPL + 'JAR_MANIFESTS += ["jar.mn"]\n',
        "locales/jar.mn": MPL +
            "[localization] @AB_CD@.jar:\n  branding                                          (en-US/**/*.ftl)\n\n"
            "@AB_CD@.jar:\n% locale branding @AB_CD@ %locale/branding/\n"
            "  locale/branding/brand.properties (en-US/brand.properties)\n",
        "locales/en-US/brand.ftl": MPL +
            "## Sorrel brand. Sorrel is an independent browser built from the Firefox source\n"
            "## code; it must not use the Firefox or Mozilla names as its own product or vendor name.\n\n"
            "-brand-shorter-name = Sorrel\n-brand-short-name = Sorrel\n"
            "-brand-shortcut-name = Sorrel\n-brand-full-name = Sorrel\n"
            "# This brand name can be used in messages where the product name needs to\n"
            "# remain unchanged across different versions (Nightly, Beta, etc.).\n"
            "-brand-product-name = Sorrel\n-vendor-short-name = Sorrel\n"
            "trademarkInfo = Sorrel is an independent web browser for the FuriPhone FLX1s, built from "
            "the Mozilla Firefox source code. Sorrel is not affiliated with Mozilla or FuriLabs. "
            "Firefox is a trademark of the Mozilla Foundation.\n",
        "locales/en-US/brand.properties": MPL +
            "brandShorterName=Sorrel\nbrandShortName=Sorrel\nbrandFullName=Sorrel\n",
        "pref/firefox-branding.js": MPL_C +
            "// Sorrel branding prefs. Updates come from the FuriOS package manager\n"
            "// (the updater is disabled at build time), so there are no update URLs.\n"
            'pref("startup.homepage_override_url", "");\n'
            'pref("startup.homepage_welcome_url", "");\n'
            'pref("startup.homepage_welcome_url.additional", "");\n'
            'pref("app.update.url.manual", "");\n'
            'pref("app.update.url.details", "");\n'
            "// Number of usages of the web console.\n"
            "// If this is less than 5, then pasting code into the web console is disabled\n"
            'pref("devtools.selfxss.count", 5);\n'
            "\n// ===== Sorrel default prefs: generated from config/prefs/sorrel.js =====\n\n"
            + open(PREFS).read(),
    }
    for rel, text in files.items():
        with open(os.path.join(OUT, rel), "w") as f:
            f.write(text)

    # --- packaging icon set (hicolor theme, icon name "sorrel")
    if os.path.isdir(ICONS):
        shutil.rmtree(ICONS)
    for s in (16, 22, 24, 32, 48, 64, 128, 256, 512):
        save_png(render_svg(MASTER, s), os.path.join(ICONS, "hicolor", f"{s}x{s}", "apps", "sorrel.png"))
    for sub, src, name in (("scalable", MASTER, "sorrel.svg"), ("symbolic", SYMBOLIC, "sorrel-symbolic.svg")):
        os.makedirs(os.path.join(ICONS, "hicolor", sub, "apps"))
        with open(src) as f, open(os.path.join(ICONS, "hicolor", sub, "apps", name), "w") as g:
            g.write(sniffable_svg(f.read()))
    print("wrote", OUT, "and", ICONS)


if __name__ == "__main__":
    main()
