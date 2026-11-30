/* This Source Code Form is subject to the terms of the Mozilla Public
 * License, v. 2.0. If a copy of the MPL was not distributed with this
 * file, You can obtain one at http://mozilla.org/MPL/2.0/. */

// Content side of the shell's touch handling: pull-to-refresh, and long presses on links
// (onContextMenu below).
//
// Pull-to-refresh: Watches touches with passive system-group listeners (they never
// delay scrolling and are invisible to the page) and tells the parent how far the finger pulled
// down while the page could not scroll up any further. The parent draws the indicator and reloads.
//
// A pull only counts when: one finger; it moves down first; the window (and every in-process
// ancestor) is scrolled to the top and not pinch-zoomed; no scrollable ancestor of the touched
// element is scrolled or keeps its overscroll to itself (overscroll-behavior); the page does not
// opt out with overscroll-behavior on the root or body; the page did not preventDefault the move
// (maps, canvases, carousels).

const SLOP = 10;
const PREF = "furifox.mobile-ui.gestures.pull-to-refresh";

function scrollTopOf(win) {
  const x = {};
  const y = {};
  try {
    win.windowUtils.getScrollXY(false, x, y);
    return y.value;
  } catch (e) {
    return win.scrollY;
  }
}

export class FurifoxGesturesChild extends JSWindowActorChild {
  handleEvent(event) {
    if (!event.isTrusted) {
      return; // a page can dispatch TouchEvents itself; only the user's fingers count
    }
    switch (event.type) {
      case "touchstart":
        this.onStart(event);
        break;
      case "touchmove":
        this.onMove(event);
        break;
      case "touchend":
        this.finish("end");
        break;
      case "touchcancel":
        this.finish("cancel");
        break;
      case "contextmenu":
        this.onContextMenu(event);
        break;
    }
  }

  /**
   * Long press on a link or an image: Firefox shows its context menu, and right after that the
   * long tap also selects the word under the finger (desktop Gecko only skips that when the
   * contextmenu event was cancelled, which GeckoView does on Android). The selection that this
   * long tap makes is dropped, so the menu is the only reaction, as in a phone browser. Long
   * presses on text keep selecting it.
   */
  onContextMenu(event) {
    if (event.defaultPrevented || event.pointerType !== "touch") {
      return;
    }
    const target = event.composedTarget;
    const element = target?.nodeType === 1 ? target : target?.parentElement;
    if (!element?.closest?.("a[href], area[href], img, video, audio")) {
      return;
    }
    const win = this.contentWindow;
    const doc = this.document;
    if (!win || !doc) {
      return;
    }
    const before = win.getSelection();
    if (before && !before.isCollapsed) {
      return; // a selection the user made before: leave it
    }
    const done = () => {
      doc.removeEventListener("selectionchange", onChange);
      win.clearTimeout(timer);
    };
    const onChange = () => {
      const selection = win.getSelection();
      if (selection && !selection.isCollapsed) {
        selection.removeAllRanges();
        done();
      }
    };
    doc.addEventListener("selectionchange", onChange);
    const timer = win.setTimeout(done, 700);
  }

  onStart(event) {
    if (this.state?.pulling) {
      this.finish("cancel");
    }
    this.state = null;
    if (event.touches.length !== 1 || !Services.prefs.getBoolPref(PREF, true)) {
      return;
    }
    const touch = event.touches[0];
    this.state = { x: touch.clientX, y: touch.clientY, target: event.composedTarget, pulling: false, distance: 0 };
  }

  onMove(event) {
    const state = this.state;
    if (!state) {
      return;
    }
    if (event.touches.length !== 1 || event.defaultPrevented) {
      this.finish("cancel");
      return;
    }
    const touch = event.touches[0];
    const dx = touch.clientX - state.x;
    const dy = touch.clientY - state.y;
    if (!state.pulling) {
      if (dy < -SLOP || Math.abs(dx) > Math.max(SLOP, Math.abs(dy))) {
        this.state = null; // scrolling down or sideways: not a pull
        return;
      }
      if (dy < SLOP) {
        return;
      }
      if (!this.canPull(state.target)) {
        this.state = null;
        return;
      }
      state.pulling = true;
    } else if (scrollTopOf(this.contentWindow) > 0) {
      this.finish("cancel");
      return;
    }
    state.distance = Math.max(0, dy - SLOP);
    this.sendAsyncMessage("Pull", { phase: "move", distance: state.distance });
  }

  finish(phase) {
    const state = this.state;
    this.state = null;
    if (state?.pulling) {
      this.sendAsyncMessage("Pull", { phase, distance: state.distance });
    }
  }

  canPull(target) {
    const win = this.contentWindow;
    if (!win || !this.document) {
      return false;
    }
    // every window up to the top must be at its top; a cross-process parent cannot be asked
    for (let w = win; ; w = w.parent) {
      try {
        if (scrollTopOf(w) > 0) {
          return false;
        }
      } catch (e) {
        return false;
      }
      if (w === w.parent) {
        if (w !== win.top) {
          return false;
        }
        if ((w.visualViewport?.scale || 1) > 1.01) {
          return false;
        }
        break;
      }
    }
    if (this.browsingContext.top !== this.browsingContext && !this.browsingContext.parent?.window) {
      return false; // out-of-process frame
    }
    const doc = this.document;
    for (const node of [doc.documentElement, doc.body]) {
      if (node && win.getComputedStyle(node).overscrollBehaviorY !== "auto") {
        return false;
      }
    }
    for (let node = target; node && node !== doc.documentElement; node = node.flattenedTreeParentNode) {
      if (node.nodeType !== 1) {
        continue;
      }
      if (node.scrollTop > 0) {
        return false;
      }
      if (node.scrollHeight > node.clientHeight + 1) {
        const style = win.getComputedStyle(node);
        const scrollable = style.overflowY === "auto" || style.overflowY === "scroll";
        if (scrollable && style.overscrollBehaviorY !== "auto") {
          return false;
        }
      }
    }
    return true;
  }
}
