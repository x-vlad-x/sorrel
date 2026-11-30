#!/usr/bin/env python3
"""marionette_snapshot.py — run ON THE WORKSTATION against a Marionette port that is
forwarded from the phone (ssh -N -L 2828:127.0.0.1:2828 furios).

Requires: pip install marionette_driver   (tested with marionette_driver 3.8.0)

Subcommands (all take --port, --out DIR, --prefix NAME):
  support    -> <prefix>-about-support.json      Troubleshoot.snapshot() (about:support data)
  prefs      -> <prefix>-effective-prefs.txt     effective values of gfx/layers/webgl/media/... prefs
  procinfo   -> <prefix>-procinfo-<tag>.json     ChromeUtils.requestProcInfo()
  memory     -> <prefix>-memory-<tag>.json       nsIMemoryReporterManager resident/unique/heap/explicit
  setprefs   name=value ...                      runtime pref change (int/bool/string autodetected)
  pageload   URL ...  -> <prefix>-pageload.json  navigation timing per URL
  video      URL      -> <prefix>-video.json     plays <video> ~N s, playback quality + procinfo delta
  chromejs   FILE      -> stdout               run a chrome-context JS file (privileged; test profiles only),
                                                 print its return value as JSON
  contentjs  FILE      -> stdout               run a JS file in the current page (content context), print
                                                 its return value as JSON
  screenshot          -> <prefix>-screen.png     screenshot of the browser window (chrome context)
  quit                                           Services.startup.quit(eForceQuit)
"""
import argparse, json, os, sys, time
from marionette_driver.marionette import Marionette

NAMESPACES = ["gfx.", "layers.", "webgl.", "media.", "layout.", "widget.", "dom.ipc.",
              "apz.", "general.useragent", "browser.tabs.remote", "fission.",
              "security.sandbox", "nglayout.", "idle_period", "timer.", "dom.min_timeout",
              "image.", "canvas.", "network.http.speculative", "browser.cache.memory",
              "javascript.options", "dom.maxHardwareConcurrency", "ui.", "browser.uidensity",
              "privacy.resistFingerprinting", "general.config",
              "datareporting.policy.dataSubmissionEnabled", "app.shield.optoutstudies", "app.normandy.enabled"]

# Marionette's execute_script body is a plain function (no top-level await) but a returned
# Promise is awaited, so every async script is wrapped in an async IIFE.
JS_SUPPORT = r"""
return (async () => {
const { Troubleshoot } = ChromeUtils.importESModule("resource://gre/modules/Troubleshoot.sys.mjs");
const snap = await Troubleshoot.snapshot();
return JSON.stringify(snap, (k, v) => typeof v === "bigint" ? v.toString() : v);
})();
"""

JS_PREFS = r"""
const nss = arguments[0];
const out = [];
const seen = new Set();
for (const ns of nss) {
  for (const p of Services.prefs.getChildList(ns)) {
    if (seen.has(p)) continue; seen.add(p);
    let v, t = Services.prefs.getPrefType(p);
    try {
      if (t === Services.prefs.PREF_STRING) v = JSON.stringify(Services.prefs.getStringPref(p));
      else if (t === Services.prefs.PREF_INT) v = String(Services.prefs.getIntPref(p));
      else if (t === Services.prefs.PREF_BOOL) v = String(Services.prefs.getBoolPref(p));
      else v = "<invalid>";
    } catch (e) { v = "<err " + e + ">"; }
    const flags = [];
    if (Services.prefs.prefHasUserValue(p)) flags.push("USER");
    if (Services.prefs.prefIsLocked(p)) flags.push("LOCKED");
    if (Services.prefs.prefIsSticky && Services.prefs.prefIsSticky(p)) flags.push("STICKY");
    out.push(p + " = " + v + (flags.length ? "   ;" + flags.join(",") : ""));
  }
}
out.sort();
return out.join("\n");
"""

JS_PROCINFO = r"""
return (async () => {
const info = await ChromeUtils.requestProcInfo();
return JSON.stringify(info, (k, v) => typeof v === "bigint" ? v.toString() : v);
})();
"""

JS_MEMORY = r"""
const mgr = Cc["@mozilla.org/memory-reporter-manager;1"].getService(Ci.nsIMemoryReporterManager);
const o = {};
for (const f of ["resident", "residentUnique", "residentFast", "heapAllocated", "explicit",
                 "heapMapped", "heapOverheadFraction", "vsize", "residentPeak"]) {
  try { o[f] = mgr[f]; } catch (e) { o[f] = "<err " + e + ">"; }
}
o.timestamp = Date.now();
return JSON.stringify(o);
"""

JS_SETPREF = r"""
const [name, kind, value] = arguments;
if (kind === "int") Services.prefs.setIntPref(name, value);
else if (kind === "bool") Services.prefs.setBoolPref(name, value);
else Services.prefs.setStringPref(name, value);
const t = Services.prefs.getPrefType(name);
return name + " -> " + (t === Services.prefs.PREF_INT ? Services.prefs.getIntPref(name)
  : t === Services.prefs.PREF_BOOL ? Services.prefs.getBoolPref(name) : Services.prefs.getStringPref(name))
  + (Services.prefs.prefHasUserValue(name) ? " (user value)" : " (default)");
"""

JS_NAVTIMING = r"""
const e = performance.getEntriesByType("navigation")[0];
const paint = performance.getEntriesByType("paint").map(p => ({name: p.name, startTime: p.startTime}));
return JSON.stringify({readyState: document.readyState, url: location.href, title: document.title,
  navigation: e ? e.toJSON() : null, paint, devicePixelRatio: window.devicePixelRatio,
  innerWidth: innerWidth, innerHeight: innerHeight, ua: navigator.userAgent});
"""

JS_VIDEO_PLAY = r"""
return (async () => {
const v = document.querySelector("video");
if (!v) return JSON.stringify({error: "no <video> element", href: location.href});
v.muted = true;
try { await v.play(); } catch (e) { return JSON.stringify({error: "play() rejected: " + e, href: location.href}); }
return JSON.stringify({src: v.currentSrc, videoWidth: v.videoWidth, videoHeight: v.videoHeight,
  duration: v.duration, readyState: v.readyState, paused: v.paused});
})();
"""

JS_VIDEO_QUALITY = r"""
const v = document.querySelector("video");
const q = v.getVideoPlaybackQuality();
return JSON.stringify({currentTime: v.currentTime, paused: v.paused, ended: v.ended,
  videoWidth: v.videoWidth, videoHeight: v.videoHeight, currentSrc: v.currentSrc,
  totalVideoFrames: q.totalVideoFrames, droppedVideoFrames: q.droppedVideoFrames,
  corruptedVideoFrames: q.corruptedVideoFrames, creationTime: q.creationTime});
"""

JS_QUIT = r"""Services.startup.quit(Services.startup.eForceQuit); return "quit requested";"""

# Startup phase timestamps (ms since epoch) recorded by the app itself; deltas relative to
# "process" are the real startup metric (Marionette port opening is only a weak proxy).
JS_STARTUPINFO = r"""
const si = Services.startup.getStartupInfo();
const o = {};
for (const k of Object.keys(si)) o[k] = si[k] instanceof Date ? si[k].getTime() : si[k];
if (o.process) for (const k of Object.keys(o)) if (k !== "process" && typeof o[k] === "number") o[k + "_ms_after_process"] = o[k] - o.process;
o.startupCache = Services.startupCache ? undefined : undefined;
try {
  const sc = Cc["@mozilla.org/startupcache/StartupCache;1"]; o.startupCacheInfo = sc ? "present" : "absent";
} catch (e) {}
try { o.compat_invalidateCaches = Services.prefs.getBoolPref("toolkit.startup.invalidate", false); } catch (e) {}
return JSON.stringify(o);
"""


def connect(port):
    c = Marionette(host="127.0.0.1", port=port, socket_timeout=120)
    c.start_session()
    return c


def chrome(c, js, args=(), timeout=120000):
    c.set_context(c.CONTEXT_CHROME)
    return c.execute_script(js, script_args=list(args), sandbox="system", new_sandbox=False,
                            script_timeout=timeout)


def content(c, js, args=(), timeout=60000):
    c.set_context(c.CONTEXT_CONTENT)
    return c.execute_script(js, script_args=list(args), sandbox="default", script_timeout=timeout)


def save(path, data):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "w") as f:
        if isinstance(data, str):
            f.write(data if data.endswith("\n") else data + "\n")
        else:
            json.dump(data, f, indent=1, ensure_ascii=False)
    print("wrote", path, file=sys.stderr)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--port", type=int, default=2828)
    ap.add_argument("--out", default=".")
    ap.add_argument("--prefix", default="baseline")
    ap.add_argument("--tag", default="idle")
    ap.add_argument("--seconds", type=float, default=10.0, help="video play duration")
    ap.add_argument("cmd", choices=["support", "prefs", "procinfo", "memory", "setprefs",
                                    "pageload", "video", "quit", "ping", "startupinfo",
                                    "chromejs", "contentjs", "screenshot"])
    ap.add_argument("args", nargs="*")
    a = ap.parse_args()
    P = lambda name: os.path.join(a.out, f"{a.prefix}-{name}")

    c = connect(a.port)
    try:
        if a.cmd == "ping":
            print(json.dumps(c.session_capabilities, indent=1))
        elif a.cmd == "startupinfo":
            si = json.loads(chrome(c, JS_STARTUPINFO))
            save(P(f"startupinfo-{a.tag}.json"), si)
            print(json.dumps({k: v for k, v in si.items() if k.endswith("_ms_after_process")}, indent=1))
        elif a.cmd == "support":
            snap = json.loads(chrome(c, JS_SUPPORT))
            save(P("about-support.json"), snap)
            g = snap.get("graphics", {})
            print(json.dumps({k: g.get(k) for k in ["windowProtocol", "desktopEnvironment",
                  "webgl1Renderer", "webgl2Renderer", "adapterDescription", "adapterDriverVendor",
                  "adapterDriverVersion", "windowLayerManagerType", "windowLayerManagerRemote",
                  "targetFrameRate", "usesTiling", "offMainThreadPaintEnabled",
                  "failures", "indices", "info"]}, indent=1, default=str)[:6000])
            print("features:", json.dumps(g.get("featureLog", g.get("features")), default=str)[:4000])
        elif a.cmd == "prefs":
            save(P("effective-prefs.txt"), chrome(c, JS_PREFS, [NAMESPACES]))
        elif a.cmd == "procinfo":
            info = json.loads(chrome(c, JS_PROCINFO))
            save(P(f"procinfo-{a.tag}.json"), info)
            rows = [(info["pid"], "parent", info.get("memory"), len(info.get("threads", [])), info.get("cpuTime"))]
            for ch in info.get("children", []):
                rows.append((ch["pid"], ch.get("type"), ch.get("memory"), len(ch.get("threads", [])), ch.get("cpuTime")))
            for r in rows:
                print("pid=%s type=%s memory=%s threads=%s cpuTime_ns=%s" % r)
        elif a.cmd == "memory":
            m = json.loads(chrome(c, JS_MEMORY))
            save(P(f"memory-{a.tag}.json"), m)
            print(json.dumps(m))
        elif a.cmd == "setprefs":
            for kv in a.args:
                name, val = kv.split("=", 1)
                if val in ("true", "false"):
                    kind, v = "bool", (val == "true")
                else:
                    try:
                        kind, v = "int", int(val)
                    except ValueError:
                        kind, v = "string", val
                print(chrome(c, JS_SETPREF, [name, kind, v]))
        elif a.cmd == "pageload":
            results = []
            for url in a.args:
                c.set_context(c.CONTEXT_CONTENT)
                t0 = time.time()
                err = None
                try:
                    c.navigate(url)
                except Exception as e:
                    err = str(e)
                wall = time.time() - t0
                # wait for readyState complete (navigate() normally already waits)
                for _ in range(300):
                    try:
                        if c.execute_script("return document.readyState") == "complete":
                            break
                    except Exception:
                        pass
                    time.sleep(0.1)
                time.sleep(1.0)  # let paint entries settle
                try:
                    r = json.loads(content(c, JS_NAVTIMING))
                except Exception as e:
                    r = {"error": str(e)}
                r["requested_url"] = url
                r["marionette_navigate_wall_s"] = round(wall, 3)
                r["navigate_error"] = err
                results.append(r)
                nav = r.get("navigation") or {}
                print(f"{url}: wall={wall:.2f}s domContentLoaded={nav.get('domContentLoadedEventEnd')} "
                      f"loadEventEnd={nav.get('loadEventEnd')} responseEnd={nav.get('responseEnd')} "
                      f"transferSize={nav.get('transferSize')} paint={r.get('paint')}")
            save(P("pageload.json"), results)
        elif a.cmd == "video":
            url = a.args[0]
            c.set_context(c.CONTEXT_CONTENT)
            c.navigate(url)
            time.sleep(1.0)
            def try_procinfo():
                # ChromeUtils.requestProcInfo() throws NS_ERROR_FAILURE [nsIURI.userPass] on
                # Firefox 151.0.4/FuriOS; fall back to procinfo_phone.sh on the phone.
                try:
                    return json.loads(chrome(c, JS_PROCINFO))
                except Exception as e:
                    return {"pid": 0, "children": [], "error": str(e)[:300]}
            before = try_procinfo()
            t0 = time.time()
            start = json.loads(content(c, JS_VIDEO_PLAY))
            print("play:", start)
            time.sleep(a.seconds)
            q = json.loads(content(c, JS_VIDEO_QUALITY))
            after = try_procinfo()
            elapsed = time.time() - t0
            def cpu_map(info):
                m = {info["pid"]: ("parent", info.get("cpuTime"))}
                for ch in info.get("children", []):
                    m[ch["pid"]] = (ch.get("type"), ch.get("cpuTime"))
                return m
            b, af = cpu_map(before), cpu_map(after)
            delta = {}
            for pid, (typ, t1) in af.items():
                t0v = b.get(pid, (typ, 0))[1] or 0
                delta[str(pid)] = {"type": typ, "cpu_ns_delta": (t1 or 0) - t0v,
                                   "cores": round(((t1 or 0) - t0v) / 1e9 / elapsed, 3)}
            res = {"url": url, "play": start, "quality": q, "elapsed_s": round(elapsed, 2),
                   "cpu_delta_by_process": delta,
                   "total_cores": round(sum(d["cpu_ns_delta"] for d in delta.values()) / 1e9 / elapsed, 3),
                   "procinfo_after": after}
            save(P("video.json"), res)
            print(json.dumps({k: res[k] for k in ["quality", "elapsed_s", "cpu_delta_by_process", "total_cores"]}, indent=1))
        elif a.cmd == "chromejs":
            with open(a.args[0]) as f:
                print(json.dumps(chrome(c, f.read()), indent=1, default=str))
        elif a.cmd == "contentjs":
            with open(a.args[0]) as f:
                print(json.dumps(content(c, f.read()), indent=1, default=str))
        elif a.cmd == "screenshot":
            import base64
            c.set_context(c.CONTEXT_CHROME)
            png = base64.b64decode(c.screenshot())
            os.makedirs(a.out, exist_ok=True)
            with open(P("screen.png"), "wb") as f:
                f.write(png)
            print("wrote", P("screen.png"), file=sys.stderr)
        elif a.cmd == "quit":
            try:
                print(chrome(c, JS_QUIT, timeout=5000))
            except Exception as e:
                print("quit (connection dropped as expected):", str(e)[:200])
            return
    finally:
        if a.cmd != "quit":
            try:
                c.delete_session()
            except Exception:
                pass


if __name__ == "__main__":
    main()
