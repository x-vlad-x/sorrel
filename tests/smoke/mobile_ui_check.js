// Chrome-context probe for tests/smoke/smoke_phone.sh (SMOKE_MOBILE=1): is Furifox's mobile shell
// (mobile-ui/, D26) loaded through the autoconfig loader and active in the browser window, and are
// the security defaults intact?
const sss = Cc["@mozilla.org/content/style-sheet-service;1"].getService(Ci.nsIStyleSheetService);
const sheet = (u) => {
  try {
    return sss.sheetRegistered(Services.io.newURI(u), Ci.nsIStyleSheetService.USER_SHEET);
  } catch (e) {
    return false;
  }
};
const b = (n) => (Services.prefs.getPrefType(n) ? Services.prefs.getBoolPref(n) : null);
const str = (n) => (Services.prefs.getPrefType(n) ? Services.prefs.getStringPref(n) : null);
return {
  autoconfig: str("general.config.filename"),
  shellContentSheet: sheet("chrome://furifox-mobile/content/css/content.css"),
  shellStamp: str("furifox.mobile-ui.stamp"),
  legacyMcf: b("furifox.mobile-ui.legacy-mcf"),
  shellDefault_pullToRefresh: b("furifox.mobile-ui.gestures.pull-to-refresh"),
  shellWindow: (() => {
    const win = Services.wm.getMostRecentWindow("navigator:browser");
    const root = win?.document.documentElement;
    return root
      ? {
          touch: root.hasAttribute("ffx-touch"),
          mobile: root.hasAttribute("ffx-mobile"),
          toolbar: !!win.document.getElementById("ffx-tabs") && !!win.document.getElementById("ffx-menu"),
        }
      : null;
  })(),
  reduceTimerPrecision: b("privacy.reduceTimerPrecision"),
  reduceTimerPrecisionUnconditional: b("privacy.reduceTimerPrecision.unconditional"),
  timerJitter: b("privacy.resistFingerprinting.reduceTimerPrecision.jitter"),
  userAgentOverride: str("general.useragent.override"),
};
