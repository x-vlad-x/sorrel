/* This Source Code Form is subject to the terms of the Mozilla Public
 * License, v. 2.0. If a copy of the MPL was not distributed with this
 * file, You can obtain one at http://mozilla.org/MPL/2.0/. */

// Tabs tray: a full-screen grid of the window's tabs (preview, title, close), opened from the tab
// counter or by swiping up on the toolbar. Tap = switch, swipe a card sideways or its X = close
// (with undo), the big button = new tab. It lives inside the browser window's document (no popup
// window), so opening it is one transform animation on the compositor.
//
// Previews are snapshots taken through the content process (WindowGlobalParent.drawSnapshot); they
// are refreshed when the tray opens for tabs that were shown or loaded since their last snapshot.

import { el, icon, iconButton, clamp } from "chrome://furifox-mobile/content/modules/Dom.sys.mjs";
import { S } from "chrome://furifox-mobile/content/modules/Strings.sys.mjs";
import { MobilePrefs } from "chrome://furifox-mobile/content/modules/Prefs.sys.mjs";

const lazy = {};
ChromeUtils.defineESModuleGetters(lazy, {
  SessionStore: "resource:///modules/sessionstore/SessionStore.sys.mjs",
});

const THUMB_SCALE = 0.6; // snapshot resolution relative to the page's CSS pixels
const THUMB_ASPECT = 1.05; // height / width of the preview area of a card
const SWIPE_SLOP = 10;

export class TabsTray {
  constructor(shell) {
    this.shell = shell;
    this.win = shell.win;
    this.doc = shell.doc;
    this.name = "tray";
    this.scrim = false;
    this.cards = new Map(); // tab -> card element
    this.thumbs = new WeakMap(); // tab -> { bitmap, stale }
    this.queue = [];
    this.capturing = false;
    this.build();
  }

  get gBrowser() {
    return this.win.gBrowser;
  }

  build() {
    const { doc } = this;
    this.title = el(doc, "span", { class: "ffx-tray-title" });
    this.grid = el(doc, "div", { class: "ffx-tray-grid" });
    this.scroller = el(doc, "div", { class: "ffx-tray-scroll" }, [this.grid]);
    this.privateButton = el(
      doc,
      "button",
      { class: "ffx-chip", onclick: () => this.togglePrivate() },
      [icon(doc, "private"), el(doc, "span", { text: S("privateTabs") })]
    );
    const header = el(doc, "div", { class: "ffx-tray-header" }, [
      iconButton(doc, "back", S("close"), () => this.shell.closeOverlay(), { class: "ffx-btn ffx-tray-close" }),
      this.title,
      this.privateButton,
      iconButton(doc, "more", S("menu"), () => this.shell.openMenu("tabs")),
    ]);
    this.root = el(doc, "div", { id: "ffx-tray", class: "ffx-overlay", hidden: true, role: "dialog", "aria-label": S("tabs") }, [
      header,
      this.scroller,
      el(doc, "div", { class: "ffx-tray-footer" }, [
        el(doc, "button", { class: "ffx-fab", onclick: () => this.shell.newTab() }, [
          icon(doc, "plus"),
          el(doc, "span", { text: S("newTab") }),
        ]),
      ]),
    ]);
    this.shell.gestures?.makeSheetDraggable(this.root, header, () => this.shell.closeOverlay());
    if (this.shell.isPrivate()) {
      this.root.setAttribute("private", "");
      this.privateButton.setAttribute("selected", "");
    }

    // Tabs that loaded or were looked at need a new preview.
    const tray = this;
    this.gBrowser.addTabsProgressListener({
      onStateChange(browser, webProgress, request, flags) {
        if (webProgress.isTopLevel && flags & Ci.nsIWebProgressListener.STATE_STOP) {
          const tab = tray.gBrowser.getTabForBrowser(browser);
          const thumb = tab && tray.thumbs.get(tab);
          if (thumb) {
            thumb.stale = true;
          }
        }
      },
    });
  }

  // ---- open / render -------------------------------------------------------------------------

  open() {
    this.root.classList.toggle("ffx-list", !MobilePrefs.get("tabs.grid", true));
    this.render();
    this.shell.openOverlay(this);
    const selected = this.cards.get(this.gBrowser.selectedTab);
    selected?.scrollIntoView({ block: "center" });
    this.refreshThumbs();
  }

  onClosed() {
    this.queue.length = 0;
  }

  render() {
    const tabs = this.shell.visibleTabs();
    const selected = this.gBrowser.selectedTab;
    this.cards.clear();
    const fragment = this.doc.createDocumentFragment();
    for (const tab of tabs) {
      const card = this.makeCard(tab);
      card.toggleAttribute("selected", tab === selected);
      this.cards.set(tab, card);
      fragment.append(card);
    }
    this.grid.replaceChildren(fragment);
    this.updateTitle();
  }

  updateTitle() {
    const count = this.cards.size;
    this.title.textContent = this.shell.isPrivate() ? `${S("privateBrowsing")} · ${count}` : S("tabsCount", count);
    this.grid.toggleAttribute("empty", count === 0);
  }

  makeCard(tab) {
    const { doc } = this;
    const favicon = el(doc, "img", { class: "ffx-card-icon", alt: "" });
    const label = el(doc, "span", { class: "ffx-card-title" });
    const canvas = el(doc, "canvas", { class: "ffx-card-canvas" });
    const placeholder = el(doc, "img", { class: "ffx-card-placeholder", alt: "" });
    const close = iconButton(doc, "close", S("closeTab"), event => {
      event.stopPropagation();
      this.closeTab(tab);
    }, { class: "ffx-btn ffx-card-close" });
    const card = el(doc, "div", { class: "ffx-card", role: "button", tabindex: "0" }, [
      el(doc, "div", { class: "ffx-card-head" }, [favicon, label, close]),
      el(doc, "div", { class: "ffx-card-thumb" }, [placeholder, canvas]),
    ]);
    card._parts = { favicon, label, canvas, placeholder };
    this.updateCard(tab, card);
    card.addEventListener("click", () => {
      if (card._swiped) {
        return;
      }
      this.selectTab(tab);
    });
    this.makeSwipeable(card, tab);
    return card;
  }

  updateCard(tab, card = this.cards.get(tab)) {
    if (!card) {
      return;
    }
    const { favicon, label, placeholder } = card._parts;
    const image = tab.getAttribute("image") || "chrome://global/skin/icons/defaultFavicon.svg";
    label.textContent = tab.label || tab.linkedBrowser?.currentURI?.displaySpec || "";
    if (favicon.getAttribute("src") !== image) {
      favicon.setAttribute("src", image);
      placeholder.setAttribute("src", image);
    }
    card.toggleAttribute("pinned", tab.pinned);
    card.toggleAttribute("audio", tab.hasAttribute("soundplaying"));
    this.paintThumb(tab, card);
  }

  // ---- previews ---------------------------------------------------------------------------------

  paintThumb(tab, card = this.cards.get(tab)) {
    const thumb = this.thumbs.get(tab);
    if (!card || !thumb?.bitmap) {
      return;
    }
    const { canvas } = card._parts;
    const { bitmap } = thumb;
    const width = bitmap.width;
    const height = Math.min(bitmap.height, Math.round(width * THUMB_ASPECT));
    canvas.width = width;
    canvas.height = height;
    canvas.getContext("2d").drawImage(bitmap, 0, 0, width, height, 0, 0, width, height);
    card.setAttribute("has-thumb", "");
  }

  refreshThumbs() {
    const selected = this.gBrowser.selectedTab;
    const wanted = [...this.cards.keys()].filter(tab => {
      const thumb = this.thumbs.get(tab);
      return !thumb || thumb.stale || tab === selected;
    });
    // the tab the user is leaving first, then the rest in order
    wanted.sort((a, b) => (b === selected) - (a === selected));
    this.queue = wanted;
    this.pump();
  }

  async pump() {
    if (this.capturing) {
      return;
    }
    this.capturing = true;
    try {
      while (this.queue.length && this.shell.overlay === this) {
        const tab = this.queue.shift();
        await this.capture(tab);
      }
    } finally {
      this.capturing = false;
    }
  }

  async capture(tab) {
    const browser = tab.linkedBrowser;
    const global = browser?.browsingContext?.currentWindowGlobal;
    if (!tab.isConnected || tab.hasAttribute("pending") || !global || !browser.isConnected) {
      return;
    }
    try {
      const bitmap = await global.drawSnapshot(null, THUMB_SCALE, "white");
      this.thumbs.get(tab)?.bitmap?.close();
      this.thumbs.set(tab, { bitmap, stale: false });
      this.paintThumb(tab);
    } catch (e) {
      // the page went away while it was being drawn: keep the old preview
    }
  }

  // ---- actions ----------------------------------------------------------------------------------

  selectTab(tab) {
    if (tab.isConnected) {
      this.gBrowser.selectedTab = tab;
    }
    this.shell.closeOverlay();
  }

  closeTab(tab) {
    const card = this.cards.get(tab);
    const last = this.cards.size <= 1;
    const done = () => {
      if (tab.isConnected) {
        this.gBrowser.removeTab(tab, { animate: false });
      }
      if (last) {
        this.shell.closeOverlay();
      }
      if (!this.shell.isPrivate()) {
        this.shell.showToast(S("tabClosed"), { label: S("undo"), run: () => this.undoClose() });
      }
    };
    if (card && !card.hasAttribute("closing")) {
      card.setAttribute("closing", "");
      this.win.setTimeout(done, 160);
    } else if (!card) {
      done();
    }
  }

  undoClose() {
    try {
      lazy.SessionStore.undoCloseTab(this.win, 0);
    } catch (e) {
      console.error(e);
    }
  }

  togglePrivate() {
    this.shell.closeOverlay();
    this.shell.switchPrivateWindow();
  }

  onTabEvent(event) {
    const tab = event.target;
    if (event.type === "TabSelect") {
      for (const which of [tab, event.detail?.previousTab]) {
        const thumb = which && this.thumbs.get(which);
        if (thumb) {
          thumb.stale = true;
        }
      }
    }
    if (this.shell.overlay !== this) {
      if (event.type === "TabClose") {
        this.thumbs.get(tab)?.bitmap?.close();
        this.thumbs.delete(tab);
        this.cards.delete(tab); // the card is rebuilt on the next open anyway; do not keep the tab alive
      }
      return;
    }
    switch (event.type) {
      case "TabClose": {
        this.cards.get(tab)?.remove();
        this.cards.delete(tab);
        this.thumbs.get(tab)?.bitmap?.close();
        this.thumbs.delete(tab);
        this.updateTitle();
        break;
      }
      case "TabOpen":
      case "TabShow":
      case "TabHide":
        this.render();
        break;
      case "TabSelect":
        for (const [other, card] of this.cards) {
          card.toggleAttribute("selected", other === tab);
        }
        break;
    }
  }

  // ---- swipe a card away ------------------------------------------------------------------------

  makeSwipeable(card, tab) {
    let start = null;
    const reset = animate => {
      card.style.transition = animate ? "transform 200ms var(--ffx-ease), opacity 200ms" : "";
      card.style.transform = "";
      card.style.opacity = "";
    };
    card.addEventListener("pointerdown", event => {
      if (!event.isPrimary || event.target.closest(".ffx-card-close")) {
        return;
      }
      start = { x: event.clientX, y: event.clientY, t: event.timeStamp, active: false, id: event.pointerId };
      card._swiped = false;
    });
    card.addEventListener("pointermove", event => {
      if (!start || event.pointerId !== start.id) {
        return;
      }
      const dx = event.clientX - start.x;
      const dy = event.clientY - start.y;
      if (!start.active) {
        if (Math.abs(dx) < SWIPE_SLOP || Math.abs(dx) < Math.abs(dy) * 1.2) {
          return;
        }
        start.active = true;
        card._swiped = true;
        card.setPointerCapture(event.pointerId);
        card.style.transition = "";
      }
      card.style.transform = `translateX(${dx}px)`;
      card.style.opacity = String(clamp(1 - Math.abs(dx) / (card.offsetWidth * 1.2), 0.2, 1));
    });
    const end = event => {
      if (!start || event.pointerId !== start.id) {
        return;
      }
      const state = start;
      start = null;
      if (!state.active) {
        return;
      }
      const dx = event.clientX - state.x;
      const velocity = dx / Math.max(1, event.timeStamp - state.t); // px per ms
      const away = event.type === "pointerup" && (Math.abs(dx) > card.offsetWidth * 0.4 || Math.abs(velocity) > 0.5);
      if (away) {
        card.style.transition = "transform 160ms ease-out, opacity 160ms";
        card.style.transform = `translateX(${Math.sign(dx) * card.offsetWidth * 1.3}px)`;
        card.style.opacity = "0";
        this.closeTab(tab);
      } else {
        reset(true);
      }
      // the click that follows a drag must not select the tab
      this.win.setTimeout(() => (card._swiped = false), 50);
    };
    card.addEventListener("pointerup", end);
    card.addEventListener("pointercancel", end);
  }
}
