/* This Source Code Form is subject to the terms of the Mozilla Public
 * License, v. 2.0. If a copy of the MPL was not distributed with this
 * file, You can obtain one at http://mozilla.org/MPL/2.0/. */

// Default prefs of the mobile shell (default branch: the user's own values always win).
// Performance/graphics/media defaults are NOT here, they are compiled into the build
// (config/prefs/furifox.js). The list started from mobile-config-firefox 5.4 (MPL-2.0,
// (c) Danny Colin and contributors); its relaxation of privacy.reduceTimerPrecision* is not taken.

const DEFAULTS = {
  // --- the shell's own switches (about:config, Settings > Furifox) ---
  "furifox.mobile-ui.toolbar.top": false, // address bar at the top instead of the bottom
  "furifox.mobile-ui.gestures.edge-navigation": true, // swipe from a screen edge: back / forward
  "furifox.mobile-ui.gestures.toolbar-swipe": true, // swipe on the toolbar: switch tabs / open tray
  "furifox.mobile-ui.gestures.pull-to-refresh": true,
  "furifox.mobile-ui.tabs.grid": true, // tabs tray: grid of previews (false: compact list)

  // --- a phone has one window and no mouse ---
  "browser.tabs.closeWindowWithLastTab": false,
  "browser.startup.page": 3, // tabs come back after a restart, as in a phone browser (not in web apps)
  "browser.link.open_newwindow.restriction": 0, // window.open() with features -> a tab, not a window
  "browser.tabs.hoverPreview.enabled": false,
  "ui.key.menuAccessKey": 0, // no underlined access keys / "(X)" hints in menus
  "browser.tabs.inTitlebar": 1,
  "browser.toolbars.bookmarks.visibility": "never",
  "browser.download.alwaysOpenPanel": false, // the shell shows a toast instead
  "browser.download.panel.shown": true, // ... also for the very first download of a profile
  "browser.urlbar.clickSelectsAll": true,
  "browser.urlbar.trimHttps": true,
  "dom.disable_window_move_resize": true,
  "media.videocontrols.picture-in-picture.enabled": false, // no second window on a phone
  "media.videocontrols.picture-in-picture.keyboard-controls.enabled": false,
  "media.videocontrols.picture-in-picture.urlbar-button.enabled": false,
  "media.videocontrols.picture-in-picture.video-toggle.enabled": false,
  "screenshots.browser.component.enabled": false,
  "sidebar.verticalTabs.dragToPinPromo.dismissed": true,
  "widget.use-xdg-desktop-portal.file-picker": 1,
  "privacy.webrtc.hideGlobalIndicator": true, // a floating window; the toolbar shows sharing state
  "privacy.sanitize.useOldClearHistoryDialog": false,

  // --- pages behave as in a mobile browser ---
  "dom.meta-viewport.enabled": true, // <meta name=viewport>; pages without it lay out at 980px
  "apz.allow_zooming": true,
  "apz.allow_double_tap_zooming": true,
  "dom.w3c_touch_events.legacy_apis.enabled": true,
  "dom.maxtouchpoints.testing.value": 5, // navigator.maxTouchPoints, used by pages to detect touch

  // --- things that only get in the way on a small screen ---
  "browser.ai.control.default": "blocked",
  "browser.ai.control.translations": "available",
  "browser.ml.chat.enabled": false,
  "browser.ml.chat.menu": false,
  "browser.ipProtection.enabled": false,
  "browser.newtabpage.activity-stream.nova.enabled": false,
  "extensions.unifiedExtensions.button.always_visible": true,
  // extensions of the OS packages (root-owned system scope) are on, as in the system firefox;
  // profile and user scopes still ask (modules/Addons.sys.mjs)
  "extensions.autoDisableScopes": 3,
  "sidebar.main.tools": "",
  // "Press tab to select: Open Firefox View" rows in the address bar suggestions: keyboard hints
  // for desktop pages (Firefox View, screenshots, ...)
  "browser.urlbar.quickactions.enabled": false,

  // --- no telemetry pings (the build already has data submission off, D25) ---
  "security.app_menu.recordEventTelemetry": false,
  "toolkit.telemetry.bhrPing.enabled": false,
  "toolkit.telemetry.firstShutdownPing.enabled": false,
  "toolkit.telemetry.newProfilePing.enabled": false,
  "toolkit.telemetry.reportingpolicy.firstRun": false,
  "toolkit.telemetry.shutdownPingSender.enabled": false,
  "toolkit.telemetry.unified": false,
  "toolkit.telemetry.updatePing.enabled": false,
};

// Not in PWAsForFirefox web app profiles: firefoxpwa opens the app's URL on top of the start page
// (its home is about:blankhome); a restored session instead left the window on an empty new tab
// ("tab is null" in tabbrowser) and the app never loaded.
const NOT_IN_WEB_APPS = new Set(["browser.startup.page"]);

export const MobilePrefs = {
  setDefaults({ webApp = false } = {}) {
    const branch = Services.prefs.getDefaultBranch("");
    for (const [name, value] of Object.entries(DEFAULTS)) {
      if (webApp && NOT_IN_WEB_APPS.has(name)) {
        continue;
      }
      try {
        if (typeof value === "boolean") {
          branch.setBoolPref(name, value);
        } else if (typeof value === "number") {
          branch.setIntPref(name, value);
        } else {
          branch.setStringPref(name, value);
        }
      } catch (e) {
        console.error(`Furifox mobile: default pref ${name}`, e);
      }
    }
  },

  get(name, fallback = false) {
    return Services.prefs.getBoolPref(`furifox.mobile-ui.${name}`, fallback);
  },
};
