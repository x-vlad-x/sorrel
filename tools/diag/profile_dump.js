// profile_dump.js — chrome-context script for marionette_snapshot.py `chromejs` (test profiles
// only). Runs the Gecko profiler with native stack walking on the parent's graphics threads and
// writes the raw (unsymbolicated) Gecko-format profile to /tmp/sorrel-test/gecko-profile.json
// on the phone, for tools/diag/profile_native_summary.py. Needs a frame-pointer build
// (build/mozconfigs/sorrel-aarch64-fp.mozconfig) for useful native stacks.
// Prefs (optional): mobile-ui.diag.profile.seconds (default 6), mobile-ui.diag.profile.threads.
return (async () => {
  const P = Services.prefs;
  const secs = P.getIntPref("mobile-ui.diag.profile.seconds", 6);
  const threads = P.getStringPref("mobile-ui.diag.profile.threads",
    "GeckoMain,Renderer,WRRenderBackend,Compositor,WRSceneBuilder").split(",");
  Services.profiler.StartProfiler(1 << 24, 1, ["cpu", "stackwalk"], threads);
  await new Promise((r) => setTimeout(r, secs * 1000));
  const profile = await Services.profiler.getProfileDataAsync();
  Services.profiler.StopProfiler();
  const path = "/tmp/sorrel-test/gecko-profile.json";
  await IOUtils.writeJSON(path, profile);
  return { path, threads: (profile.threads || []).map((t) => t.name) };
})();
