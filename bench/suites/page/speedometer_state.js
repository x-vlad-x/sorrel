// speedometer_state.js — content-context script for marionette_snapshot.py `contentjs` on
// browserbench.org Speedometer 3.x started with ?startAutomatically=true. Returns whether the run
// finished and the score (runs per minute) with its +- text, read from the results page.
const doc = window.wrappedJSObject.document;
const num = doc.querySelector("#result-number");
const pm = doc.querySelector("#confidence-number");
return {
  hash: location.hash,
  done: location.hash === "#summary" && !!num && num.textContent.trim() !== "",
  score: num ? num.textContent.trim() : null,
  confidence: pm ? pm.textContent.trim() : null,
  progress: (doc.querySelector("#progress-completed") || {}).style
    ? doc.querySelector("#progress-completed").style.width : null,
};
