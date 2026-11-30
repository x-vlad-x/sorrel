# pgo_server.py — run on the WORKSTATION with the Firefox tree's mach python:
#   (cd $FURIFOX_SRC && ./mach python "$FURIFOX_ROOT/build/pgo/pgo_server.py" PROFILE_DIR)
#
# Cross-PGO training support (D23). Mozilla's build/pgo/profileserver.py serves the training corpus
# AND runs a local binary; for a cross build the binary runs on the phone. This script does only the
# first half, with profileserver.py's own definitions (port 8888 corpus + port 8000 Speedometer 3,
# benchmark-completion hooks), and additionally maps /furifox/ to this directory (Furifox corpus:
# furifox-corpus.html). It writes a training profile (Mozilla's "profileserver" prefs + Quitter
# add-on + Furifox additions) to PROFILE_DIR, prints "READY" and serves until stdin closes.
# The phone reaches the servers through `ssh -R` (127.0.0.1:8888/8000 on the phone), see pgo.sh.
#
# Only the corpus that ships with the Firefox source is served; nothing is fetched from the internet.
import importlib.util
import json
import os
import sys

from mozbuild.base import MozbuildObject

build = MozbuildObject.from_environment()
src = build.topsrcdir
here = os.path.dirname(os.path.abspath(__file__))
profile_dir = os.path.abspath(sys.argv[1])

spec = importlib.util.spec_from_file_location(
    "profileserver", os.path.join(src, "build", "pgo", "profileserver.py")
)
ps = importlib.util.module_from_spec(spec)
spec.loader.exec_module(ps)  # only definitions; its main part is guarded by __name__

path_mappings = {k: os.path.join(src, v) for k, v in ps.PATH_MAPPINGS.items()}
path_mappings["/furifox"] = here
webkit_dir = os.path.join(src, "third_party", "webkit", "PerformanceTests")
httpd = ps.MozHttpd(
    port=ps.PORT,
    docroot=os.path.join(src, "build", "pgo"),
    path_mappings=path_mappings,
    urlhandlers=[
        ps.benchmark_done_handler(
            "/webkit/PerformanceTests/Speedometer/resources/main.js",
            os.path.join(webkit_dir, "Speedometer", "resources", "main.js"),
            ps.after_anchor("didFinishLastIteration: function () {"),
        ),
        ps.benchmark_done_handler(
            "/webkit/PerformanceTests/webaudio/webaudio-bench.js",
            os.path.join(webkit_dir, "webaudio", "webaudio-bench.js"),
            ps.after_anchor("window.postMessage(_data, '*');"),
        ),
    ],
)
sp3_dir = os.path.join(webkit_dir, "Speedometer3")
sp3_httpd = ps.MozHttpd(
    port=8000,
    docroot=sp3_dir,
    path_mappings=path_mappings,
    urlhandlers=[
        ps.benchmark_done_handler(
            "/resources/main.mjs",
            os.path.join(sp3_dir, "resources", "main.mjs"),
            ps.after_anchor("didFinishLastIteration(metrics) {"),
        )
    ],
)

profile_data_dir = os.path.join(src, "testing", "profiles")
with open(os.path.join(profile_data_dir, "profiles.json")) as fh:
    base_profiles = json.load(fh)["profileserver"]
prefs = {}
for profile in base_profiles:
    prefs.update(ps.Preferences.read_prefs(os.path.join(profile_data_dir, profile, "user.js")))
interpolation = {"server": "127.0.0.1:%d" % ps.PORT}
for k, v in prefs.items():
    if isinstance(v, str):
        v = v.format(**interpolation)
    prefs[k] = ps.Preferences.cast(v)
# Furifox corpus: video documents must start without a click (as in tests/video).
prefs["media.autoplay.default"] = 0

locations = ps.ServerLocations()
locations.add_host(host="127.0.0.1", port=ps.PORT, options="primary,privileged")
os.makedirs(profile_dir, exist_ok=True)
ps.FirefoxProfile(
    profile=profile_dir,
    preferences=prefs,
    addons=[os.path.join(src, "tools", "quitter", "quitter@mozilla.org.xpi")],
    locations=locations,
    restore=False,
)

httpd.start(block=False)
sp3_httpd.start(block=False)
print("READY", flush=True)
try:
    sys.stdin.read()
finally:
    sp3_httpd.stop()
    httpd.stop()
