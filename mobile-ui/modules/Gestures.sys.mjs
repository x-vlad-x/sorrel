/* This Source Code Form is subject to the terms of the Mozilla Public
 * License, v. 2.0. If a copy of the MPL was not distributed with this
 * file, You can obtain one at http://mozilla.org/MPL/2.0/. */

// Touch gestures of the mobile shell (all can be switched off, furifox.mobile-ui.gestures.*):
//   toolbar      swipe sideways = previous / next tab, swipe towards the page = tabs tray
//   screen edge  swipe inwards from the left edge = back, from the right edge = forward
//   page         pull down at the very top = reload (detected in the content process by
//                actors/FurifoxGesturesChild.sys.mjs, drawn here)
//   sheets       drag the handle away = close
// Everything that follows the finger is a transform on an element of the browser window.

import { el, icon, clamp } from "chrome://furifox-mobile/content/modules/Dom.sys.mjs";
import { MobilePrefs } from "chrome://furifox-mobile/content/modules/Prefs.sys.mjs";

const SLOP = 12; // px before a movement counts as a gesture
const TAB_COMMIT = 72; // px of sideways travel that switches the tab
const EDGE_COMMIT = 56; // px of inward travel that navigates
const PULL_COMMIT = 72; // px of indicator travel that reloads
const FLICK = 0.45; // px per ms

export class Gestures {
  constructor(shell) {
    this.shell = shell;
    this.win = shell.win;
    this.doc = shell.doc;
  }

  init() {
    const { doc, shell } = this;
    this.edgeLeft = el(doc, "div", { class: "ffx-edge", "data-side": "left" });
    this.edgeRight = el(doc, "div", { class: "ffx-edge", "data-side": "right" });
    this.navIndicator = el(doc, "div", { id: "ffx-nav-indicator" }, [icon(doc, "back")]);
    this.pullIndicator = el(doc, "div", { id: "ffx-pull" }, [icon(doc, "reload")]);
    shell.layer.append(this.edgeLeft, this.edgeRight, this.navIndicator, this.pullIndicator);
    this.initEdge(this.edgeLeft, 1);
    this.initEdge(this.edgeRight, -1);
    if (shell.navBar) {
      this.initToolbar(); // web app windows have no shell toolbar
    }
    this.updatePrefs();
  }

  updatePrefs() {
    this.toolbarSwipe = MobilePrefs.get("gestures.toolbar-swipe", true);
    const edges = MobilePrefs.get("gestures.edge-navigation", true);
    if (this.edgeLeft) {
      this.edgeLeft.hidden = this.edgeRight.hidden = !edges;
    }
  }

  // ---- toolbar: switch tabs, open the tray ----------------------------------------------------------

  initToolbar() {
    const bar = this.shell.navBar;
    let g = null;
    const pill = () => this.doc.getElementById("urlbar-container");
    const finish = () => {
      g = null;
    };

    bar.addEventListener("pointerdown", event => {
      if (!event.isPrimary || event.pointerType === "mouse" || !this.toolbarSwipe || !this.shell.mobile || this.shell.editing) {
        return;
      }
      g = { x: event.clientX, y: event.clientY, t: event.timeStamp, id: event.pointerId, mode: null };
    });

    bar.addEventListener("pointermove", event => {
      if (!g || event.pointerId !== g.id) {
        return;
      }
      const dx = event.clientX - g.x;
      const dy = event.clientY - g.y;
      if (!g.mode) {
        const towardsPage = this.shell.root.hasAttribute("ffx-toolbar-top") ? dy : -dy;
        if (towardsPage > SLOP * 1.5 && Math.abs(dy) > Math.abs(dx)) {
          finish();
          this.suppressClick(bar);
          this.shell.toggleTray();
          return;
        }
        if (Math.abs(dx) < SLOP || Math.abs(dx) < Math.abs(dy)) {
          return;
        }
        g.mode = "tabs";
        g.tabs = this.shell.visibleTabs();
        g.index = g.tabs.indexOf(this.shell.gBrowser.selectedTab);
        bar.setPointerCapture(event.pointerId);
        pill().style.transition = "none";
      }
      // dragging left shows the next tab, dragging right the previous one
      const target = g.tabs[g.index + (dx < 0 ? 1 : -1)];
      g.dx = target ? dx : dx * 0.25;
      g.target = target;
      const node = pill();
      node.style.transform = `translateX(${g.dx}px)`;
      node.style.opacity = String(clamp(1 - Math.abs(g.dx) / 260, 0.25, 1));
    });

    const end = event => {
      if (!g || event.pointerId !== g.id) {
        return;
      }
      const state = g;
      finish();
      if (state.mode !== "tabs") {
        return;
      }
      this.suppressClick(bar);
      const node = pill();
      const dx = state.dx || 0;
      const velocity = dx / Math.max(1, event.timeStamp - state.t);
      const commit =
        event.type === "pointerup" && state.target && (Math.abs(dx) > TAB_COMMIT || Math.abs(velocity) > FLICK);
      if (!commit) {
        node.style.transition = "transform 220ms var(--ffx-ease), opacity 220ms";
        node.style.transform = "";
        node.style.opacity = "";
        return;
      }
      const direction = Math.sign(dx);
      const width = this.win.innerWidth;
      node.style.transition = "transform 120ms ease-in, opacity 120ms";
      node.style.transform = `translateX(${direction * width * 0.6}px)`;
      node.style.opacity = "0";
      this.win.setTimeout(() => {
        if (state.target.isConnected) {
          this.shell.gBrowser.selectedTab = state.target;
        }
        // the address of the new tab comes in from the other side
        node.style.transition = "none";
        node.style.transform = `translateX(${-direction * width * 0.5}px)`;
        this.win.requestAnimationFrame(() =>
          this.win.requestAnimationFrame(() => {
            node.style.transition = "transform 200ms var(--ffx-ease), opacity 200ms";
            node.style.transform = "";
            node.style.opacity = "";
          })
        );
      }, 120);
    };
    bar.addEventListener("pointerup", end);
    bar.addEventListener("pointercancel", end);
  }

  /** The click that the platform synthesizes after a drag must not press a button. */
  suppressClick(node) {
    const stop = event => {
      event.stopPropagation();
      event.preventDefault();
    };
    node.addEventListener("click", stop, { capture: true, once: true });
    this.win.setTimeout(() => node.removeEventListener("click", stop, { capture: true }), 350);
  }

  // ---- screen edges: back / forward -------------------------------------------------------------------

  initEdge(strip, inward) {
    let g = null;
    const indicator = () => this.navIndicator;
    const hide = () => {
      const node = indicator();
      node.style.transition = "transform 160ms ease-in, opacity 160ms";
      node.style.opacity = "0";
      node.style.transform = `translate(${inward > 0 ? -48 : 48}px, -50%)`;
      node.removeAttribute("armed");
    };

    strip.addEventListener("pointerdown", event => {
      if (!event.isPrimary || !this.shell.touch) {
        return;
      }
      const back = inward > 0;
      g = {
        x: event.clientX,
        y: event.clientY,
        id: event.pointerId,
        t: event.timeStamp,
        possible: back ? this.shell.canGoBack : this.shell.canGoForward,
        back,
        active: false,
      };
      strip.setPointerCapture(event.pointerId);
    });

    strip.addEventListener("pointermove", event => {
      if (!g || event.pointerId !== g.id) {
        return;
      }
      const travel = (event.clientX - g.x) * inward;
      if (!g.active) {
        if (travel < SLOP) {
          return;
        }
        g.active = true;
        const node = indicator();
        node.dataset.side = inward > 0 ? "left" : "right";
        node.firstElementChild.className = `ffx-icon ffx-i-${g.back ? "back" : "forward"}`;
        node.style.top = `${clamp(g.y, 60, this.win.innerHeight - 120)}px`;
        node.style.transition = "none";
        node.toggleAttribute("impossible", !g.possible);
      }
      g.travel = travel;
      const shown = clamp((travel - SLOP) * 0.7, 0, 64);
      const node = indicator();
      node.style.opacity = String(clamp(shown / 24, 0, 1));
      node.style.transform = `translate(${inward * (shown - 48)}px, -50%)`;
      node.toggleAttribute("armed", g.possible && travel > EDGE_COMMIT);
    });

    const end = event => {
      if (!g || event.pointerId !== g.id) {
        return;
      }
      const state = g;
      g = null;
      if (!state.active) {
        return;
      }
      const velocity = (state.travel || 0) / Math.max(1, event.timeStamp - state.t);
      const commit =
        event.type === "pointerup" && state.possible && ((state.travel || 0) > EDGE_COMMIT || velocity > FLICK * 1.5);
      hide();
      if (commit) {
        if (state.back) {
          this.shell.goBack();
        } else {
          this.shell.goForward();
        }
      }
    };
    strip.addEventListener("pointerup", end);
    strip.addEventListener("pointercancel", end);
  }

  // ---- pull to refresh (messages from the content process) ------------------------------------------

  onPull(browser, phase, distance = 0) {
    const node = this.pullIndicator;
    if (!node || browser !== this.shell.gBrowser.selectedBrowser || !this.shell.touch || this.shell.overlay) {
      return;
    }
    const travel = clamp(distance * 0.55, 0, 120);
    if (phase === "move") {
      node.style.transition = "none";
      node.style.opacity = String(clamp(travel / 30, 0, 1));
      node.style.transform = `translate(-50%, ${travel}px) rotate(${travel * 3}deg)`;
      node.toggleAttribute("armed", travel >= PULL_COMMIT);
      return;
    }
    const commit = phase === "end" && travel >= PULL_COMMIT;
    node.removeAttribute("armed");
    if (commit) {
      node.setAttribute("loading", "");
      node.style.transition = "transform 160ms var(--ffx-ease)";
      node.style.transform = `translate(-50%, ${PULL_COMMIT}px)`;
      this.win.BrowserCommands.reload();
      this.win.setTimeout(() => this.hidePull(), 700);
    } else {
      this.hidePull();
    }
  }

  hidePull() {
    const node = this.pullIndicator;
    node.style.transition = "transform 200ms ease-in, opacity 200ms";
    node.style.opacity = "0";
    node.style.transform = "translate(-50%, 0)";
    this.win.setTimeout(() => node.removeAttribute("loading"), 200);
  }

  // ---- sheets: drag away to close ---------------------------------------------------------------------

  /**
   * @param sheet   the element that moves
   * @param handle  the element that takes the drag
   * @param dismiss called when the sheet was dragged far or fast enough
   * @param direction 1 = the sheet leaves downwards (bottom sheet), -1 = upwards
   */
  makeSheetDraggable(sheet, handle, dismiss, direction = 1) {
    let g = null;
    handle.style.touchAction = "none";
    handle.addEventListener("pointerdown", event => {
      if (!event.isPrimary || event.target.closest("button, input")) {
        return;
      }
      g = { y: event.clientY, t: event.timeStamp, id: event.pointerId, travel: 0 };
      handle.setPointerCapture(event.pointerId);
      sheet.style.transition = "none";
    });
    handle.addEventListener("pointermove", event => {
      if (!g || event.pointerId !== g.id) {
        return;
      }
      g.travel = Math.max(0, (event.clientY - g.y) * direction);
      sheet.style.transform = `translateY(${g.travel * direction}px)`;
    });
    const end = event => {
      if (!g || event.pointerId !== g.id) {
        return;
      }
      const state = g;
      g = null;
      sheet.style.transition = "";
      const velocity = state.travel / Math.max(1, event.timeStamp - state.t);
      if (event.type === "pointerup" && (state.travel > 90 || (velocity > FLICK && state.travel > 20))) {
        dismiss();
      } else {
        sheet.style.transform = "";
      }
    };
    handle.addEventListener("pointerup", end);
    handle.addEventListener("pointercancel", end);
  }
}
