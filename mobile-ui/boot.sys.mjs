/* This Source Code Form is subject to the terms of the Mozilla Public
 * License, v. 2.0. If a copy of the MPL was not distributed with this
 * file, You can obtain one at http://mozilla.org/MPL/2.0/. */

// Furifox mobile shell — entry point. Imported by the autoconfig loader
// (config/autoconfig/furifox-mobile-autoconfig.js) before the first browser window exists.
//
// The shell is a chrome package next to the application (no Firefox source patch): it sets the
// defaults a phone needs, and gives every browser window that is phone-sized (root attribute
// ffx-mobile, see Shell.sys.mjs) a bottom toolbar, a tabs tray, a menu sheet, gestures and
// touch-sized popups. Wide windows (docked to a monitor) keep the desktop UI.

import { MobilePrefs } from "chrome://furifox-mobile/content/modules/Prefs.sys.mjs";
import { UserAgent } from "chrome://furifox-mobile/content/modules/UserAgent.sys.mjs";
import { fixViewport } from "chrome://furifox-mobile/content/modules/Viewport.sys.mjs";

const lazy = {};
ChromeUtils.defineESModuleGetters(lazy, {
  Shell: "chrome://furifox-mobile/content/modules/Shell.sys.mjs",
  SettingsPage: "chrome://furifox-mobile/content/modules/SettingsPage.sys.mjs",
  DownloadToasts: "chrome://furifox-mobile/content/modules/Library.sys.mjs",
  SystemAddons: "chrome://furifox-mobile/content/modules/Addons.sys.mjs",
});

const BROWSER_URL = "chrome://browser/content/browser.xhtml";
const CHROME_SHEETS = [
  "chrome://furifox-mobile/content/css/chrome.css",
  "chrome://furifox-mobile/content/css/shell.css",
];
// about: pages (parent and content processes); every rule is inside @-moz-document.
const CONTENT_SHEET = "chrome://furifox-mobile/content/css/content.css";

export const FurifoxMobile = {
  initialized: false,
  webApp: false,
  // keyed by the window's document: window objects come in two flavours (proxy / inner global)
  // depending on who hands them out, documents do not
  shells: new WeakMap(),

  shellFor(win) {
    return win?.document ? this.shells.get(win.document) : undefined;
  },

  init({ webApp = false } = {}) {
    if (this.initialized) {
      return;
    }
    this.initialized = true;
    this.webApp = webApp;
    MobilePrefs.setDefaults({ webApp });
    UserAgent.init();
    this.registerContentSheet();
    this.registerActors();
    Services.obs.addObserver(this, "chrome-document-global-created");
    Services.obs.addObserver(this, "browser-delayed-startup-finished");
    Services.obs.addObserver(this, "content-document-global-created");
    Services.obs.addObserver(this, "document-element-inserted");
  },

  registerContentSheet() {
    const sss = Cc["@mozilla.org/content/style-sheet-service;1"].getService(Ci.nsIStyleSheetService);
    const uri = Services.io.newURI(CONTENT_SHEET);
    if (!sss.sheetRegistered(uri, sss.USER_SHEET)) {
      sss.loadAndRegisterSheet(uri, sss.USER_SHEET);
    }
  },

  registerActors() {
    // Pull-to-refresh: the content side watches touches at the top of the page.
    try {
      ChromeUtils.registerWindowActor("FurifoxGestures", {
        parent: { esModuleURI: "chrome://furifox-mobile/content/actors/FurifoxGesturesParent.sys.mjs" },
        child: {
          esModuleURI: "chrome://furifox-mobile/content/actors/FurifoxGesturesChild.sys.mjs",
          events: {
            touchstart: { mozSystemGroup: true, passive: true },
            touchmove: { mozSystemGroup: true, passive: true },
            touchend: { mozSystemGroup: true, passive: true },
            touchcancel: { mozSystemGroup: true, passive: true },
            contextmenu: { mozSystemGroup: true },
          },
        },
        messageManagerGroups: ["browsers"],
        allFrames: true,
        // The parent side only moves an indicator and reloads the tab the message came from
        // (FurifoxGesturesParent validates phase and distance), so a compromised web process
        // gains nothing from it.
        safeForUntrustedWebProcess: true,
      });
      // The browser's own pages at phone width (modules/Viewport.sys.mjs). Child only, no messages.
      ChromeUtils.registerProcessActor("FurifoxViewport", {
        child: {
          esModuleURI: "chrome://furifox-mobile/content/actors/FurifoxViewportChild.sys.mjs",
          observers: ["document-element-inserted"],
        },
        safeForUntrustedWebProcess: true,
      });
    } catch (e) {
      console.error("Furifox mobile: actor registration failed", e);
    }
  },

  observe(subject, topic) {
    try {
      if (topic === "chrome-document-global-created") {
        // browser windows, and privileged pages in tabs (about:preferences has the system principal)
        this.onChromeGlobal(subject);
        lazy.SettingsPage.maybeAttach(subject);
      } else if (topic === "browser-delayed-startup-finished") {
        this.shellFor(subject)?.onBrowserReady();
        if (!this.webApp) {
          lazy.DownloadToasts.init(win => this.shellFor(win));
          lazy.SystemAddons.migrate().catch(e => console.error("Furifox mobile: system extensions", e));
        }
      } else if (topic === "content-document-global-created") {
        lazy.SettingsPage.maybeAttach(subject);
      } else if (topic === "document-element-inserted") {
        fixViewport(subject);
      }
    } catch (e) {
      console.error("Furifox mobile:", e);
    }
  },

  onChromeGlobal(win) {
    if (win.location.href !== BROWSER_URL || win.top !== win) {
      return;
    }
    // Sheets before the first paint, the DOM of the shell as soon as the document is parsed.
    for (const sheet of CHROME_SHEETS) {
      win.windowUtils.loadSheetUsingURIString(sheet, win.windowUtils.AUTHOR_SHEET);
    }
    win.addEventListener(
      "DOMContentLoaded",
      () => {
        try {
          const shell = new lazy.Shell(win, { webApp: this.webApp });
          this.shells.set(win.document, shell);
          shell.build();
        } catch (e) {
          console.error("Furifox mobile: shell failed", e);
        }
      },
      { once: true }
    );
  },
};
