/* This Source Code Form is subject to the terms of the Mozilla Public
 * License, v. 2.0. If a copy of the MPL was not distributed with this
 * file, You can obtain one at http://mozilla.org/MPL/2.0/. */

// User agent of a phone. Derived from mobile-config-firefox 5.4 UserAgentManager.sys.mjs
// (MPL-2.0, (c) 2025 Danny Colin): the same default (Firefox for Android) and the same per-site
// exceptions, which work around server-side UA sniffing (nothing the engine can fix, D16).
// Changes: rules are compiled once and tried only for the hosts they can match (the original
// compiled every regular expression for every HTTP request), and a tab can ask for the desktop
// site (BrowsingContext.customUserAgent set by the menu, which wins over everything here).

import { AppConstants } from "resource://gre/modules/AppConstants.sys.mjs";

const VERSION = `${AppConstants.MOZ_APP_VERSION.split(".")[0]}.0`;
export const UA_FIREFOX_DESKTOP = `Mozilla/5.0 (X11; Linux x86_64; rv:${VERSION}) Gecko/20100101 Firefox/${VERSION}`;
const UA_FIREFOX_DESKTOP_MOBILE = `Mozilla/5.0 (X11; Linux x86_64; Mobile; rv:${VERSION}) Gecko/20100101 Firefox/${VERSION}`;
const UA_FIREFOX_ANDROID = `Mozilla/5.0 (Android 15; Mobile; rv:${VERSION}) Gecko/${VERSION} Firefox/${VERSION}`;
const UA_CHROME_ANDROID =
  "Mozilla/5.0 (Linux; Android 10; K) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/149.0.7827.115 Mobile Safari/537.36";
const UA_CHROME_CHROMEOS =
  "Mozilla/5.0 (X11; CrOS aarch64 16640.57.0) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/148.0.7778.250 Safari/537.36";

// [host test, path test or null, user agent]; first match wins.
const RULES = [
  [/^accounts\.google\.com$/, null, UA_FIREFOX_DESKTOP_MOBILE], // login does not trust the browser
  [/^drive\.google\.com$/, null, UA_CHROME_ANDROID],
  [/^(www\.)?google\.(com|[a-z]{2,3}|co\.[a-z]{2}|com\.[a-z]{2})$/, /^\/maps($|\/)/, UA_FIREFOX_DESKTOP_MOBILE], // search bar not interactive
  [/^maps\.google\.(com|[a-z]{2,3}|co\.[a-z]{2}|com\.[a-z]{2})$/, null, UA_FIREFOX_DESKTOP_MOBILE],
  [/^accounts\.firefox\.com$/, null, UA_FIREFOX_DESKTOP_MOBILE], // Sync login does not complete
  [/^addons\.mozilla\.org$/, null, UA_FIREFOX_DESKTOP_MOBILE], // else offers Android extensions
  [/^(www\.)?netflix\.com$/, null, UA_CHROME_CHROMEOS], // refuses playback
  [/^(www\.)?google\.(com|[a-z]{2,3}|co\.[a-z]{2}|com\.[a-z]{2})$/, null, UA_CHROME_ANDROID], // else the old search layout
];

export const UserAgent = {
  init() {
    Services.prefs.getDefaultBranch("").setStringPref("general.useragent.override", UA_FIREFOX_ANDROID);
    Services.obs.addObserver(this, "http-on-modify-request");
  },

  observe(subject) {
    const channel = subject.QueryInterface(Ci.nsIHttpChannel);
    let host;
    try {
      host = channel.URI.host;
    } catch (e) {
      return;
    }
    // cheap gate: every rule is about google, firefox, mozilla or netflix hosts
    if (!host.includes("google.") && !host.includes("firefox.com") && !host.includes("mozilla.org") &&
        !host.includes("netflix.com")) {
      return;
    }
    // a tab switched to "desktop site" keeps its own user agent
    if (channel.loadInfo?.browsingContext?.top?.customUserAgent) {
      return;
    }
    for (const [hostRe, pathRe, ua] of RULES) {
      if (hostRe.test(host) && (!pathRe || pathRe.test(channel.URI.filePath))) {
        channel.setRequestHeader("User-Agent", ua, false);
        return;
      }
    }
  },
};
