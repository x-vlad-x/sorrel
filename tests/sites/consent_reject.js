// consent_reject.js — content-context script (marionette_snapshot.py `contentjs`): dismisses a cookie
// consent dialog of a real site by pressing its "Reject all" button (test automation only; a fresh
// throw-away profile has no consent cookie). Returns the button text or null.
const d = window.wrappedJSObject.document;
const re = /^\s*(reject all|reject|decline|decline optional cookies|reject optional cookies|only necessary|necessary only|отклонить все|отклонить)\s*$/i;
for (const b of d.querySelectorAll("button, [role=button], a")) {
  const t = (b.innerText || b.getAttribute("aria-label") || "").trim();
  if (re.test(t)) { b.click(); return t; }
}
return null;
