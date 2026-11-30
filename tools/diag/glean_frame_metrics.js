// glean_frame_metrics.js — chrome-context script for marionette_snapshot.py `chromejs` (test profiles
// only). Returns the number of samples and the sum recorded so far in the per-frame WebRender / gfx
// Glean timing distributions, to check that batched recording (patch gfx-1) still reaches Glean.
return (async () => {
  const names = [["wr", "rendererTime"], ["wr", "rendererTimeNoSc"], ["wr", "textureCacheUpdateTime"],
                 ["wr", "timeToFrameBuild"], ["wr", "framebuildTime"], ["wr", "timeToRenderStart"],
                 ["wr", "gpuWaitTime"], ["gfx", "compositeTime"]];
  const out = {};
  for (const [cat, m] of names) {
    try {
      const v = Glean[cat][m].testGetValue();
      out[`${cat}.${m}`] = v ? { count: v.count, sum: v.sum } : null;
    } catch (e) {
      out[`${cat}.${m}`] = "error: " + e;
    }
  }
  return out;
})();
