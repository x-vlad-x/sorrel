// Sorrel mobile UI loader (autoconfig). Installed as /usr/lib/sorrel/mobile-ui-autoconfig.js
// by the sorrel .deb and enabled by defaults/pref/mobile-ui-autoconfig-prefs.js next to it.
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.
//
// Loads ONE of two mobile UIs (D26):
//  * Sorrel's own mobile shell, <application dir>/mobile-ui (repo: mobile-ui/): bottom toolbar,
//    tabs tray, menu sheet, gestures, mobile settings. Default.
//  * FuriLabs' / postmarketOS' mobile-config-firefox (mcf, MPL-2.0) from its package
//    (/usr/lib/mobile-config-firefox), unmodified - the UI of the system firefox. Used when the pref
//    mobile-ui.legacy-mcf is true or Sorrel's shell is missing. Differences to mcf's own
//    autoconfig: security-relevant defaults that mcf relaxes are re-asserted (timer precision =
//    Spectre/timing side-channel mitigation; security is never traded for speed).
// Scripts loaded from chrome:// packages outside omni.ja are kept in the startup cache without any
// check of the files, so the cache is dropped when the UI files changed (newest mtime differs from
// the pref mobile-ui.stamp); mcf does that on every start, which costs start-up time.
// Without any UI package Sorrel has the plain desktop UI.

const { classes: Cc, interfaces: Ci, utils: Cu } = Components;
const MCF_DIR = "/usr/lib/mobile-config-firefox";
const STAMP_PREF = "mobile-ui.stamp";
const LEGACY_PREF = "mobile-ui.legacy-mcf";

// Defaults Sorrel keeps regardless of mcf (default branch, so user prefs still win).
const PINNED_DEFAULTS = {
  "privacy.reduceTimerPrecision": true,
  "privacy.reduceTimerPrecision.unconditional": true,
  "privacy.resistFingerprinting.reduceTimerPrecision.jitter": true,
  // D27: Sorrel ships its locales inside omni.ja (multi-locale build). Mozilla's langpacks from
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
  for (const [name, value] of Object.entries(PINNED_DEFAULTS)) {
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
    return { dir: own, manifest: ownManifest, boot: "chrome://mobile-ui/content/boot.sys.mjs" };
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

// Profiles from the builds made as Furifox keep the shell's switches under the old branch
// "furifox.mobile-ui.". They are carried over here, in the loader and not in the shell, because
// uiPackage() reads legacy-mcf before the shell is imported: users who chose mcf never load the
// shell, so a migration there would silently switch them back. The old names must stay spelled
// out for that reason. Idempotent: a value is copied only when the new name has no user value of
// its own, and the old one is cleared, so a second run finds nothing to do. The old stamp is only
// cleared; an empty new stamp costs one startup-cache invalidation, as after any UI update.
// furifox.mcf.stamp is the stamp of an earlier loader that nothing reads any more; it is dropped
// in the same pass. Can be removed two releases after the rename (users may skip a version).
const OLD_BRANCH = "furifox.mobile-ui.";
const OBSOLETE_PREFS = ["furifox.mcf.stamp"];
const NEW_BRANCH = "mobile-ui.";
const MIGRATED_PREF = "mobile-ui.migration.prefs-v1";

function migrateOldPrefs() {
  const prefs = Services.prefs;
  if (prefs.getBoolPref(MIGRATED_PREF, false)) {
    return;
  }
  for (const oldName of prefs.getChildList(OLD_BRANCH)) {
    try {
      const suffix = oldName.slice(OLD_BRANCH.length);
      const newName = NEW_BRANCH + suffix;
      if (suffix !== "stamp" && prefs.prefHasUserValue(oldName) && !prefs.prefHasUserValue(newName)) {
        switch (prefs.getPrefType(oldName)) {
          case prefs.PREF_BOOL:
            prefs.setBoolPref(newName, prefs.getBoolPref(oldName));
            break;
          case prefs.PREF_INT:
            prefs.setIntPref(newName, prefs.getIntPref(oldName));
            break;
          case prefs.PREF_STRING:
            prefs.setStringPref(newName, prefs.getStringPref(oldName));
            break;
        }
      }
      prefs.clearUserPref(oldName);
    } catch (e) {
      // one unreadable pref must not cost the user the others, nor the UI
      Cu.reportError(`Mobile UI: pref migration of ${oldName}: ${e}`);
    }
  }
  for (const name of OBSOLETE_PREFS) {
    prefs.clearUserPref(name);
  }
  prefs.setBoolPref(MIGRATED_PREF, true);
}

// Sorrel as the PWAsForFirefox (firefoxpwa) runtime (D24, packaging/sorrel-pwa-runtime): a web
// app profile carries firefoxpwa's chrome in <profile>/chrome/pwa/; upstream enables it with an
// autoconfig file (/usr/share/firefoxpwa/userchrome/runtime/_autoconfig.cfg) inside a COPIED
// Firefox runtime. Sorrel's runtime is only symlinks to /usr/lib/sorrel (package updates apply to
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

// The web app check comes first: Sorrel's shell shows a reduced UI in web app windows.
let webAppManifest = null;
try {
  webAppManifest = firefoxpwaManifest();
} catch (e) {
  Cu.reportError(`Sorrel web app runtime: ${e}`);
}

// before uiPackage(), which reads legacy-mcf under its new name
try {
  migrateOldPrefs();
} catch (e) {
  Cu.reportError(`Mobile UI: pref migration: ${e}`);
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
    // Sorrel's shell exports MobileUI; mcf's boot module runs on import.
    boot.MobileUI?.init({ webApp: !!webAppManifest });
  }
} catch (e) {
  Cu.reportError(`Mobile UI: ${e}`);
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
  Cu.reportError(`Sorrel web app runtime: ${e}`);
}
