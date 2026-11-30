// jetstream_state.js — content-context script for marionette_snapshot.py `contentjs` on
// browserbench.org JetStream 2.2 started with ?report=true (autostart). Same fields as
// speedometer_state.js (used by speedometer.sh with STATE=jetstream_state.js): done + score
// (geometric mean of all subtests, higher is better).
const doc = window.wrappedJSObject.document;
const sum = doc.querySelector("#result-summary");
const sc = sum ? sum.querySelector(".score") : null;
return {
  done: !!sum && sum.classList.contains("done") && !!sc,
  score: sc ? sc.textContent.trim() : null,
  confidence: null,
};
