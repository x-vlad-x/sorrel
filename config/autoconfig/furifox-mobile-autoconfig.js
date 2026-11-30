// Furifox mobile UI loader (autoconfig). Installed as /usr/lib/furifox/furifox-mobile-autoconfig.js
// by the furifox .deb and enabled by defaults/pref/furifox-autoconfig-prefs.js next to it.
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.
//
// Loads ONE of two mobile UIs (D26):
//  * Furifox's own mobile shell, <application dir>/mobile-ui (repo: mobile-ui/): bottom toolbar,
//    tabs tray, menu sheet, gestures, mobile settings. Default.
//  * FuriLabs' / postmarketOS' mobile-config-firefox (mcf, MPL-2.0) from its package
//    (/usr/lib/mobile-config-firefox), unmodified - the UI of the system firefox. Used when the pref
//    furifox.mobile-ui.legacy-mcf is true or Furifox's shell is missing. Differences to mcf's own
//    autoconfig: security-relevant defaults that mcf relaxes are re-asserted (timer precision =
//    Spectre/timing side-channel mitigation; security is never traded for speed).
// Scripts loaded from chrome:// packages outside omni.ja are kept in the startup cache without any
// check of the files, so the cache is dropped when the UI files changed (newest mtime differs from
// the pref furifox.mobile-ui.stamp); mcf does that on every start, which costs start-up time.
// Without any UI package Furifox has the plain desktop UI.

const { classes: Cc, interfaces: Ci, utils: Cu } = Components;
const MCF_DIR = "/usr/lib/mobile-config-firefox";
const STAMP_PREF = "furifox.mobile-ui.stamp";
const LEGACY_PREF = "furifox.mobile-ui.legacy-mcf";

// Defaults Furifox keeps regardless of mcf (default branch, so user prefs still win).
const FURIFOX_DEFAULTS = {
  "privacy.reduceTimerPrecision": true,
  "privacy.reduceTimerPrecision.unconditional": true,
  "privacy.resistFingerprinting.reduceTimerPrecision.jitter": true,
  // D27: Furifox ships its locales inside omni.ja (multi-locale build). Mozilla's langpacks from
  // AMO ("Search for more languages…" in Settings, the about:welcome language-mismatch offer)
  // would re-brand the UI to "Firefox"; offer only the bundled locales. Set here because
  // firefox.js (read after $GRE/defaults/pref) sets both to true in release builds.
  "intl.multilingual.downloadEnabled": false,
  "intl.multilingual.aboutWelcome.languageMismatchEnabled": false,
};

function treeStamp(dir) {
  // Newest modification time, entry count and total size of a UI tree (shallow walk, the trees are
  // small), plus the name of a content-hash marker (.tree-<sha256>) that packaging/build-deb.sh adds:
  // a .deb gives every file the same mtime (SOURCE_DATE_EPOCH), so mtimes alone miss UI-only updates.
  let newest = 0;
  let count = 0;
  let size = 0;
  let marker = "";
  const walk = (d, depth) => {
    const entries = d.directoryEntries;
    while (entries.hasMoreElements()) {
      const f = entries.nextFile;
      count++;
      newest = Math.max(newest, f.lastModifiedTime);
      if (depth === 0 && f.leafName.startsWith(".tree-")) {
        marker = f.leafName;
      }
      if (depth < 4 && f.isDirectory()) {
        walk(f, depth + 1);
      } else if (f.isFile()) {
        size += f.fileSize;
      }
    }
  };
  walk(dir, 0);
  return `${dir.leafName}:${newest}:${count}:${size}${marker ? ":" + marker.slice(6, 22) : ""}`;
}

function reassertDefaults() {
  const branch = Services.prefs.getDefaultBranch("");
  for (const [name, value] of Object.entries(FURIFOX_DEFAULTS)) {
    branch.setBoolPref(name, value);
  }
}

function uiPackage() {
  // -> { dir, boot } of the UI to load, or null
  const own = Services.dirsvc.get("GreD", Ci.nsIFile);
  own.append("mobile-ui");
  const ownManifest = own.clone();
  ownManifest.append("chrome.manifest");
  if (!Services.prefs.getBoolPref(LEGACY_PREF, false) && ownManifest.exists()) {
    return { dir: own, manifest: ownManifest, boot: "chrome://furifox-mobile/content/boot.sys.mjs" };
  }
  const mcf = Cc["@mozilla.org/file/local;1"].createInstance(Ci.nsIFile);
  mcf.initWithPath(MCF_DIR);
  const mcfManifest = mcf.clone();
  mcfManifest.append("chrome.manifest");
  if (mcfManifest.exists()) {
    return { dir: mcf, manifest: mcfManifest, boot: "chrome://mobileconfigfirefox/content/boot.sys.mjs" };
  }
  return null;
}


// Furifox as the PWAsForFirefox (firefoxpwa) runtime (D24, packaging/furifox-pwa-runtime): a web
// app profile carries firefoxpwa's chrome in <profile>/chrome/pwa/; upstream enables it with an
// autoconfig file (/usr/share/firefoxpwa/userchrome/runtime/_autoconfig.cfg) inside a COPIED
// Firefox runtime. Furifox's runtime is only symlinks to /usr/lib/furifox (package updates apply to
// web apps at once), so the GRE's autoconfig is this file and it does what that loader does
// (register <profile>/chrome/pwa/chrome.manifest, import resource://pwa/boot.sys.mjs and the
// optional resource://user/boot.sys.mjs) — loadSubScript cannot run the file itself (file: URIs are
// untrusted). Only for firefoxpwa web app profiles: <firefoxpwa user data>/profiles/<ULID> with
// firefoxpwa installed; never for ordinary browser profiles (security review).
function firefoxpwaManifest() {
  const pkg = Cc["@mozilla.org/file/local;1"].createInstance(Ci.nsIFile);
  pkg.initWithPath("/usr/share/firefoxpwa/userchrome/runtime");
  if (!pkg.exists()) {
    return null;
  }
  const env = Services.env;
  const home = env.get("HOME");
  const dataHome = env.get("XDG_DATA_HOME") || (home && `${home}/.local/share`);
  const userData = env.get("FFPWA_USERDATA") || (dataHome && `${dataHome}/firefoxpwa`);
  const profile = Services.dirsvc.get("ProfD", Ci.nsIFile);
  if (!userData || !/^[0-9A-HJKMNP-TV-Z]{26}$/.test(profile.leafName)) {
    return null;
  }
  const profiles = Cc["@mozilla.org/file/local;1"].createInstance(Ci.nsIFile);
  profiles.initWithPath(userData);
  profiles.append("profiles");
  if (!profile.parent || !profile.parent.equals(profiles) || profile.isSymlink()) {
    return null;
  }
  const manifest = Services.dirsvc.get("UChrm", Ci.nsIFile);
  manifest.append("pwa");
  manifest.append("chrome.manifest");
  return manifest.exists() && manifest.isFile() && !manifest.isSymlink() ? manifest : null;
}

// The web app check comes first: Furifox's shell shows a reduced UI in web app windows.
let webAppManifest = null;
try {
  webAppManifest = firefoxpwaManifest();
} catch (e) {
  Cu.reportError(`Furifox web app runtime: ${e}`);
}

try {
  const ui = uiPackage();
  if (ui) {
    const stamp = treeStamp(ui.dir);
    if (Services.prefs.getStringPref(STAMP_PREF, "") !== stamp) {
      Services.prefs.setStringPref(STAMP_PREF, stamp);
      // now (this start must not run stale cached scripts) and for the next start
      Services.obs.notifyObservers(null, "startupcache-invalidate");
      Services.appinfo.invalidateCachesOnRestart();
    }
    Components.manager.QueryInterface(Ci.nsIComponentRegistrar).autoRegister(ui.manifest);
    const boot = ChromeUtils.importESModule(ui.boot);
    // Furifox's shell exports FurifoxMobile; mcf's boot module runs on import.
    boot.FurifoxMobile?.init({ webApp: !!webAppManifest });
  }
} catch (e) {
  Cu.reportError(`Furifox mobile UI: ${e}`);
}
reassertDefaults();

try {
  if (webAppManifest) {
    Components.manager.QueryInterface(Ci.nsIComponentRegistrar).autoRegister(webAppManifest);
    ChromeUtils.importESModule("resource://pwa/boot.sys.mjs");
    try {
      ChromeUtils.importESModule("resource://user/boot.sys.mjs");
    } catch (_) {
      // optional user boot file, absent normally
    }
  }
} catch (e) {
  Cu.reportError(`Furifox web app runtime: ${e}`);
}
