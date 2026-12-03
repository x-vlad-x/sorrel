// scroll_stats.js — content-context script for marionette_snapshot.py `contentjs` on the page made by
// bench/suites/page/make_scroll_page.sh. Returns the rAF frame statistics collected so far and resets
// them (so a measurement window = time between two calls). Marionette content scripts see the page
// through Xray wrappers, hence wrappedJSObject.
const s = window.wrappedJSObject.__scrollStats;
if (!s) return { error: "no __scrollStats on " + location.href };
const out = { frames: s.frames, mean_ms: s.frames ? s.sum / s.frames : 0, max_ms: s.max,
              over1_5x: s.over1_5x, over3x: s.over3x, wraps: s.wraps, scrollY: scrollY };
Object.assign(s, { frames: 0, over1_5x: 0, over3x: 0, sum: 0, max: 0 });
return out;
