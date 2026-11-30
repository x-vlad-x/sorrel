/* This Source Code Form is subject to the terms of the Mozilla Public
 * License, v. 2.0. If a copy of the MPL was not distributed with this
 * file, You can obtain one at http://mozilla.org/MPL/2.0/. */

// Extensions installed by the operating system's packages (Debian webext-* packages, e.g.
// webext-ublock-origin-firefox, in /usr/share/mozilla/extensions/<app id>/ and
// /usr/lib/mozilla/extensions/<app id>/; root-owned) are meant to be on, as in the system firefox,
// which ships extensions.autoDisableScopes=3 (only profile and user scopes need the user's consent).
// Furifox's shell sets the same default (Prefs.sys.mjs). Profiles that met such an extension before
// that default have it disabled and never shown to the user: until the shell opened toolbar popups
// above the bottom toolbar, the confirmation prompt of the toggle in about:addons was off-screen, so
// it could not be turned on at all. Those are enabled once; an extension the user has accepted and
// later turned off (Firefox marks it seen) or one from any other location is left alone. Firefox
// does not record a cancelled prompt, so a system extension whose prompt was cancelled counts as
// never decided: acceptable for packages root installed for this very purpose.

const lazy = {};
ChromeUtils.defineESModuleGetters(lazy, {
  AddonManager: "resource://gre/modules/AddonManager.sys.mjs",
});

const DONE_PREF = "furifox.mobile-ui.migration.system-addons";

export const SystemAddons = {
  async migrate() {
    if (this.running || Services.prefs.getBoolPref(DONE_PREF, false)) {
      return; // once per profile; every window's startup calls this
    }
    this.running = true;
    const { AddonManager } = lazy;
    const addons = await AddonManager.getAddonsByTypes(["extension"]);
    for (const addon of addons) {
      try {
        if (
          addon.scope === AddonManager.SCOPE_SYSTEM &&
          addon.installTelemetryInfo?.method === "sideload" &&
          addon.userDisabled &&
          !addon.appDisabled &&
          !addon.seen
        ) {
          await addon.enable();
          addon.markAsSeen();
          console.info(`Furifox mobile: enabled system extension ${addon.id}`);
        }
      } catch (e) {
        console.error(`Furifox mobile: system extension ${addon.id}`, e);
      }
    }
    Services.prefs.setBoolPref(DONE_PREF, true);
  },
};
