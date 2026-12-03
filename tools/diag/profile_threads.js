// profile_threads.js — chrome-context script for bench/suites/baseline/marionette_snapshot.py
// `chromejs`. Runs the Gecko profiler for a few seconds on the parent's graphics threads and returns,
// per thread, the profiler labels with the most samples (inclusive and self). Works without frame
// pointers / native unwinding: only label frames (AUTO_PROFILER_LABEL, JS) are used. Test profiles only.
// Settings via prefs (optional): mobile-ui.diag.profile.seconds (default 6), .threads (comma list).
return (async () => {
  const P = Services.prefs;
  const secs = P.getIntPref("mobile-ui.diag.profile.seconds", 6);
  const threads = P.getStringPref("mobile-ui.diag.profile.threads",
    "GeckoMain,Renderer,RenderBackend,WRRenderBackend,Compositor,SceneBuilder,WRSceneBuilder,Glean").split(",");
  Services.profiler.StartProfiler(1 << 22, 1, ["cpu", "stackwalk"], threads);
  await new Promise((r) => setTimeout(r, secs * 1000));
  const profile = await Services.profiler.getProfileDataAsync();
  Services.profiler.StopProfiler();
  const out = {};
  const walk = (p) => {
    for (const t of p.threads || []) {
      const s = t.stringTable, ST = t.stackTable, FT = t.frameTable, SA = t.samples;
      // weight samples by the thread's CPU time since the previous sample (idle waits weigh ~0)
      const sCpu = SA.schema.threadCPUDelta;
      const sStack = SA.schema.stack, stPrefix = ST.schema.prefix, stFrame = ST.schema.frame,
            ftLoc = FT.schema.location;
      const incl = new Map(), self = new Map();
      let n = 0;
      for (const row of SA.data) {
        let st = row[sStack];
        if (st === null || st === undefined) continue;
        const w = sCpu !== undefined && row[sCpu] != null ? row[sCpu] : 1;
        n += w;
        const seen = new Set();
        let leaf = true;
        while (st !== null && st !== undefined) {
          const fr = ST.data[st][stFrame];
          const name = s[FT.data[fr][ftLoc]];
          // keep label / JS frames; skip raw native addresses
          if (!/^0x[0-9a-f]+$/.test(name)) {
            if (!seen.has(name)) { incl.set(name, (incl.get(name) || 0) + w); seen.add(name); }
            if (leaf) { self.set(name, (self.get(name) || 0) + w); leaf = false; }
          }
          st = ST.data[st][stPrefix];
        }
      }
      const top = (m) => [...m.entries()].sort((a, b) => b[1] - a[1]).slice(0, 25)
        .map(([k, v]) => `${(100 * v / Math.max(n, 1)).toFixed(1)}% ${k}`);
      // markers: count / total / mean duration per name (e.g. WebRender's per-frame markers).
      // Raw Gecko format: phase 0 instant, 1 interval (start+end), 2 interval start, 3 interval end;
      // tracing markers (AutoProfilerTracing, WR profile scopes) are start/end PAIRS and must be
      // counted once (counting rows doubled them before 2026-11-29).
      const mk = new Map();
      const M = t.markers;
      if (M && M.schema && M.data) {
        const mn = M.schema.name, ms = M.schema.startTime, me = M.schema.endTime, mp = M.schema.phase;
        const open = new Map();
        const add = (name, dur) => {
          const e = mk.get(name) || { n: 0, ms: 0 };
          e.n++; e.ms += dur;
          mk.set(name, e);
        };
        for (const row of M.data) {
          const name = s[row[mn]];
          const phase = mp === undefined ? 1 : row[mp];
          if (phase === 0) add(name, 0);
          else if (phase === 1) add(name, row[me] - row[ms]);
          else if (phase === 2) { const st = open.get(name) || []; st.push(row[ms]); open.set(name, st); }
          else if (phase === 3) {
            const st = open.get(name);
            const t0 = st && st.length ? st.pop() : null;
            add(name, t0 === null ? 0 : row[me] - t0);
          }
        }
      }
      const markers = [...mk.entries()].sort((a, b) => (b[1].ms - a[1].ms) || (b[1].n - a[1].n)).slice(0, 40)
        .map(([k, e]) => `${k}: n=${e.n} total=${e.ms.toFixed(0)}ms mean=${(e.ms / e.n).toFixed(2)}ms`);
      out[`${p.meta.processType}:${t.name}`] = { cpuWeight: n, samples: SA.data.length,
                                                  inclusive: top(incl), self: top(self), markers };
    }
    for (const c of p.processes || []) walk(c);
  };
  walk(profile);
  return out;
})();
