/* This Source Code Form is subject to the terms of the Mozilla Public
 * License, v. 2.0. If a copy of the MPL was not distributed with this
 * file, You can obtain one at http://mozilla.org/MPL/2.0/. */

// Pull-to-refresh, parent side: hands the distance reported by the content process to the shell
// of the window that shows the tab. The content process is not trusted: messages are validated, a
// release only counts after a pull was seen, and one tab cannot be reloaded more than every 1.5 s.

const lazy = {};
ChromeUtils.defineESModuleGetters(lazy, {
  FurifoxMobile: "chrome://furifox-mobile/content/boot.sys.mjs",
});

const RELEASE_INTERVAL_MS = 1500;
const lastRelease = new WeakMap(); // <browser> -> time of the last accepted release

export class FurifoxGesturesParent extends JSWindowActorParent {
  receiveMessage(message) {
    if (message.name !== "Pull") {
      return;
    }
    const browser = this.browsingContext?.top?.embedderElement;
    const shell = browser && lazy.FurifoxMobile.shells.get(browser.ownerDocument);
    const { phase, distance } = message.data || {};
    if (!shell?.gestures || !["move", "end", "cancel"].includes(phase) || !Number.isFinite(distance)) {
      return;
    }
    if (phase === "move") {
      this.pulling = true;
    } else if (phase === "end") {
      // the actor lives as long as the document: the reload limit has to sit on the tab
      const now = ChromeUtils.now();
      const allowed = this.pulling && now - (lastRelease.get(browser) || 0) > RELEASE_INTERVAL_MS;
      this.pulling = false;
      if (!allowed) {
        shell.gestures.onPull(browser, "cancel", 0);
        return;
      }
      lastRelease.set(browser, now);
    } else {
      this.pulling = false;
    }
    shell.gestures.onPull(browser, phase, distance);
  }
}
