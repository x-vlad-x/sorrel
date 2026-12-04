/* This Source Code Form is subject to the terms of the Mozilla Public
 * License, v. 2.0. If a copy of the MPL was not distributed with this
 * file, You can obtain one at http://mozilla.org/MPL/2.0/. */

// The mobile shell of one browser window: toolbar (back, address bar, tabs, menu), the layer that
// holds the tabs tray / sheets / gesture indicators, and the state that keeps them in sync with
// the browser. Everything is gated on the root attribute mui-mobile (window at most 700 CSS px
// wide); a wide window shows the unchanged desktop UI.
//
// Nothing is moved or removed in Firefox's own toolbar model (CustomizableUI state in the profile
// stays as it is): the shell hides widgets with CSS and adds its own buttons next to them.

import { el, icon, iconButton, nextFrame } from "chrome://mobile-ui/content/modules/Dom.sys.mjs";
import { S } from "chrome://mobile-ui/content/modules/Strings.sys.mjs";
import { MobilePrefs } from "chrome://mobile-ui/content/modules/Prefs.sys.mjs";

const lazy = {};
ChromeUtils.defineESModuleGetters(lazy, {
  TabsTray: "chrome://mobile-ui/content/modules/TabsTray.sys.mjs",
  MenuSheet: "chrome://mobile-ui/content/modules/MenuSheet.sys.mjs",
  Library: "chrome://mobile-ui/content/modules/Library.sys.mjs",
  Gestures: "chrome://mobile-ui/content/modules/Gestures.sys.mjs",
  PrivateBrowsingUtils: "resource://gre/modules/PrivateBrowsingUtils.sys.mjs",
  ExtensionParent: "resource://gre/modules/ExtensionParent.sys.mjs",
  MobileUI: "chrome://mobile-ui/content/boot.sys.mjs",
});

// a phone in portrait, or in landscape (wide but very low)
const MOBILE_QUERY = "(max-width: 700px), (max-height: 540px)";

export class Shell {
  constructor(win, { webApp = false } = {}) {
    this.win = win;
    this.doc = win.document;
    this.webApp = webApp;
    this.overlay = null; // the open tray / sheet: { root, close() }
    this.ready = false;
  }

  get root() {
    return this.doc.documentElement;
  }

  get mobile() {
    return this.root.hasAttribute("mui-mobile");
  }

  get gBrowser() {
    return this.win.gBrowser;
  }

  // ---- construction -------------------------------------------------------------------------

  /** DOMContentLoaded of browser.xhtml: the DOM of the shell, before the first paint. */
  build() {
    const { doc, win } = this;
    this.mq = win.matchMedia(MOBILE_QUERY);
    this.mq.addEventListener("change", () => this.updateMode());
    if (this.webApp) {
      // Web app windows (PWAsForFirefox) keep their own chrome: popups and gestures only.
      this.root.setAttribute("mui-webapp", "");
    }
    this.updateMode();
    this.flipToolbarPopups();

    // The layer above the page: scrim, sheets, gesture indicators, toasts.
    this.scrim = el(doc, "div", { id: "mui-scrim", onclick: () => this.closeOverlay() });
    this.toast = el(doc, "div", { id: "mui-toast", role: "status" });
    this.layer = el(doc, "div", { id: "mui-layer" }, [this.scrim, this.toast]);
    doc.body.append(this.layer);
    win.addEventListener("keydown", e => this.onKeyDown(e), true);

    const navBar = doc.getElementById("nav-bar");
    const target = doc.getElementById("nav-bar-customization-target");
    if (this.webApp || !navBar || !target) {
      return;
    }
    this.navBar = navBar;

    this.backButton = iconButton(doc, "back", S("back"), () => this.goBack(), { id: "mui-back", class: "mui-btn mui-tb" });
    this.cancelButton = iconButton(doc, "back", S("cancel"), () => this.cancelEditing(), {
      id: "mui-cancel",
      class: "mui-btn mui-tb",
    });
    this.tabsCount = el(doc, "span", { class: "mui-tabs-count", text: "1" });
    this.tabsButton = el(
      doc,
      "button",
      { id: "mui-tabs", class: "mui-btn mui-tb", title: S("tabs"), "aria-label": S("tabs"), onclick: () => this.toggleTray() },
      [this.tabsCount]
    );
    this.menuButton = iconButton(doc, "more", S("menu"), () => this.toggleMenu(), { id: "mui-menu", class: "mui-btn mui-tb" });
    this.progress = el(doc, "div", { id: "mui-progress" }, [el(doc, "div", { id: "mui-progress-bar" })]);

    navBar.insertBefore(this.backButton, target);
    navBar.insertBefore(this.cancelButton, target);
    target.after(this.tabsButton, this.menuButton);
    navBar.append(this.progress);

    // Long press: history of the tab / quick tab actions.
    this.backButton.addEventListener("contextmenu", e => {
      e.preventDefault();
      doc.getElementById("backForwardMenu")?.openPopup(this.backButton, "before_start");
    });
    this.tabsButton.addEventListener("contextmenu", e => {
      e.preventDefault();
      this.openMenu("tabs");
    });
  }

  /**
   * Firefox opens the panels of toolbar widgets (permission prompts of sites and extensions,
   * extension popups, downloads, the application menu) below their anchor. With the toolbar at the
   * bottom of the screen that is off-screen, and the compositor does not flip popups: an extension
   * could never be enabled because its permission prompt was invisible. Popups anchored in the
   * toolbox open above it instead (same alignment, mirrored vertically).
   */
  flipToolbarPopups() {
    const { win } = this;
    const proto = win.XULPopupElement?.prototype;
    if (!proto || proto.muiFlipped) {
      return;
    }
    const shell = this;
    const original = proto.openPopup;
    const flip = position =>
      position.startsWith("after_")
        ? position.replace("after_", "before_")
        : /^(top|bottom)/.test(position)
          ? position.replace(/\b(top|bottom)/g, side => (side === "top" ? "bottom" : "top"))
          : position;
    proto.openPopup = function (anchor, options, ...rest) {
      try {
        const toolbox = shell.doc.getElementById("navigator-toolbox");
        if (
          shell.mobile &&
          !MobilePrefs.get("toolbar.top") &&
          anchor &&
          !shell.win.document.fullscreenElement &&
          toolbox?.contains(anchor)
        ) {
          const isObject = options && typeof options === "object";
          const given = (isObject ? options.position : options) || "";
          const attrOverride = isObject ? options.attributesOverride : rest[3];
          const position =
            (attrOverride && this.getAttribute("position")) ||
            given ||
            this.getAttribute("position") ||
            (this.localName === "panel" ? "bottomleft topleft" : "after_start");
          const flipped = flip(position);
          if (isObject) {
            options = { ...options, position: flipped, attributesOverride: false };
          } else {
            options = flipped;
            if (rest.length > 3) {
              rest[3] = false;
            }
          }
        }
      } catch (e) {
        console.error("Mobile UI: popup position", e);
      }
      return original.call(this, anchor, options, ...rest);
    };
    proto.muiFlipped = true;
  }

  /** browser-delayed-startup-finished: gBrowser, gURLBar and the commands exist. */
  onBrowserReady() {
    if (this.ready || !this.layer) {
      return;
    }
    this.ready = true;
    const { doc, win } = this;

    // Commands carry the state Firefox already tracks.
    const watch = (id, fn) => {
      const command = doc.getElementById(id);
      if (command) {
        new win.MutationObserver(fn).observe(command, { attributes: true, attributeFilter: ["disabled"] });
      }
      fn();
    };
    watch("Browser:Back", () => this.updateNavState());
    watch("Browser:Forward", () => this.updateNavState());
    watch("Browser:Stop", () => this.updateNavState());

    Services.prefs.addObserver("mobile-ui.", this);
    win.addEventListener("unload", () => Services.prefs.removeObserver("mobile-ui.", this), { once: true });

    if (this.navBar) {
      // Reload / stop (clear while editing) inside the address field.
      this.reloadButton = iconButton(doc, "reload", S("reload"), () => this.onReloadButton(), {
        id: "mui-reload",
        class: "mui-btn",
      });
      doc.querySelector("#urlbar .urlbar-input-container")?.append(this.reloadButton);
      this.updateReloadButton();

      const tabs = this.gBrowser.tabContainer;
      for (const type of ["TabOpen", "TabClose", "TabHide", "TabShow", "TabSelect"]) {
        tabs.addEventListener(type, e => this.onTabEvent(e));
      }
      this.updateTabCount();
      this.gBrowser.addProgressListener(this.progressListener());

      const input = win.gURLBar?.inputField;
      if (input) {
        input.addEventListener("focus", () => this.setEditing(true));
        input.addEventListener("blur", () => this.setEditing(false));
        this.keepFocusOnSearchSwitcher();
      }
    }
    this.updateMode();

    this.gestures = new lazy.Gestures(this);
    this.gestures.init();
  }

  observe() {
    this.updateMode();
    this.gestures?.updatePrefs();
  }

  updateMode() {
    const touch = this.mq.matches;
    this.root.toggleAttribute("mui-touch", touch);
    this.root.toggleAttribute("mui-mobile", touch && !this.webApp);
    this.root.toggleAttribute("mui-toolbar-top", MobilePrefs.get("toolbar.top"));
    if (!touch) {
      this.closeOverlay();
    }
  }

  /** Phone-sized window (the shell itself is only shown when it is also not a web app). */
  get touch() {
    return this.root.hasAttribute("mui-touch");
  }

  // ---- state --------------------------------------------------------------------------------

  updateNavState() {
    const disabled = id => this.doc.getElementById(id)?.getAttribute("disabled") === "true";
    if (this.backButton) {
      this.backButton.disabled = disabled("Browser:Back");
    }
    this.canGoBack = !disabled("Browser:Back");
    this.canGoForward = !disabled("Browser:Forward");
    this.loading = !disabled("Browser:Stop");
    this.updateReloadButton();
    this.menu?.updateState();
  }

  updateReloadButton() {
    if (!this.reloadButton) {
      return;
    }
    const mode = this.editing ? "clear" : this.loading ? "stop" : "reload";
    const name = { clear: "close", stop: "close", reload: "reload" }[mode];
    this.reloadButton.firstElementChild.className = `mui-icon mui-i-${name}`;
    this.reloadButton.title = S(mode);
    this.reloadButton.setAttribute("aria-label", S(mode));
    this.reloadButton.dataset.mode = mode;
  }

  onReloadButton() {
    const { win } = this;
    if (this.editing) {
      win.gURLBar.value = "";
      win.gURLBar.inputField.focus();
      win.gURLBar.inputField.dispatchEvent(new win.Event("input", { bubbles: true }));
    } else if (this.loading) {
      win.BrowserCommands.stop();
    } else {
      win.BrowserCommands.reload();
    }
  }

  onTabEvent(event) {
    this.updateTabCount();
    this.tray?.onTabEvent(event);
    if (event.type === "TabSelect") {
      this.setProgress(0, false);
    }
  }

  visibleTabs() {
    return this.gBrowser.tabs.filter(tab => !tab.hidden && !tab.closing);
  }

  /**
   * Counts the tabs the tray shows. A closing tab stays in gBrowser.tabs until its close animation
   * ends, and Firefox opens the replacement of the last tab and selects it before that: counting
   * only the tab of the TabClose event left "2" on the button with one tab open.
   */
  updateTabCount() {
    const count = this.visibleTabs().length;
    this.tabsCount.textContent = count > 99 ? "∞" : String(count);
  }

  progressListener() {
    const shell = this;
    const { STATE_START, STATE_STOP, STATE_IS_NETWORK } = Ci.nsIWebProgressListener;
    return {
      QueryInterface: ChromeUtils.generateQI(["nsIWebProgressListener", "nsISupportsWeakReference"]),
      onStateChange(webProgress, request, flags) {
        if (!webProgress.isTopLevel || !(flags & STATE_IS_NETWORK)) {
          return;
        }
        if (flags & STATE_START) {
          shell.setProgress(0.1, true);
        } else if (flags & STATE_STOP) {
          shell.setProgress(1, false);
        }
      },
      onProgressChange(webProgress, request, curSelf, maxSelf, curTotal, maxTotal) {
        if (maxTotal > 0 && shell.loadingBar) {
          shell.setProgress(Math.max(0.1, Math.min(0.95, curTotal / maxTotal)), true);
        }
      },
      onLocationChange() {},
      onStatusChange() {},
      onSecurityChange() {},
      onContentBlockingEvent() {},
    };
  }

  setProgress(fraction, active) {
    this.loadingBar = active;
    const bar = this.progress.firstElementChild;
    bar.style.transform = `scaleX(${fraction})`;
    this.progress.toggleAttribute("active", active);
  }

  setEditing(editing) {
    this.editing = editing;
    this.root.toggleAttribute("mui-editing", editing);
    if (editing) {
      this.closeOverlay();
    }
    this.updateReloadButton();
  }

  /**
   * The search engine button at the start of the address field (Firefox's unified search button)
   * is shown only while editing, and editing ends when the field loses the focus. Both a tap on the
   * button and the opening of its engine list (a XUL panel blurs the focused element when it
   * opens) took the focus away: the button was hidden under the finger, the on-screen keyboard
   * went down and resized the window, and the list closed again at once - only the default engine
   * could ever be used. On the phone the focus now stays in the field while the button, the cross
   * inside it (leave the engine) or a row of the list is pressed and while the list is open: the
   * list opens above the field, the keyboard stays, and a picked engine applies to what is typed
   * next.
   */
  keepFocusOnSearchSwitcher() {
    const urlbar = this.win.gURLBar;
    const SWITCHER = ".searchmode-switcher, .searchmode-switcher-panel";
    // Capturing: the cross stops the propagation of its mousedown. Elements are looked up per
    // event, the urlbar may build or rebuild the button after this runs.
    urlbar.addEventListener(
      "mousedown",
      event => {
        if (this.mobile && this.editing && event.button === 0 && event.target.closest?.(SWITCHER)) {
          event.preventDefault();
        }
      },
      true
    );
    // noautofocus is read by the popup manager right after popupshowing. A list opened from the
    // keyboard (or in a desktop-sized window) keeps Firefox's behaviour: the focus moves into it,
    // so the arrow keys walk the list.
    urlbar.addEventListener("popupshowing", event => {
      const panel = event.target;
      if (!panel.matches?.(".searchmode-switcher-panel")) {
        return;
      }
      const byKeyboard = panel.querySelector("panel-list")?.wasOpenedByKeyboard;
      if (this.mobile && this.editing && !byKeyboard) {
        panel.setAttribute("noautofocus", "true");
      } else {
        panel.removeAttribute("noautofocus");
      }
    });
  }

  cancelEditing() {
    const { win } = this;
    win.gURLBar.handleRevert();
    win.gURLBar.view?.close();
    this.gBrowser.selectedBrowser.focus();
  }

  // ---- actions ------------------------------------------------------------------------------

  goBack() {
    this.win.BrowserCommands.back();
  }

  goForward() {
    this.win.BrowserCommands.forward();
  }

  isPrivate() {
    return lazy.PrivateBrowsingUtils.isWindowPrivate(this.win);
  }

  newTab() {
    this.closeOverlay();
    this.win.BrowserCommands.openTab();
  }

  /** Private tabs live in a private window (Firefox ties private browsing to the window). */
  otherWindow(wantPrivate) {
    for (const other of Services.wm.getEnumerator("navigator:browser")) {
      if (!other.closed && other !== this.win && lazy.PrivateBrowsingUtils.isWindowPrivate(other) === wantPrivate) {
        return other;
      }
    }
    return null;
  }

  newPrivateTab() {
    this.closeOverlay();
    if (this.isPrivate()) {
      this.win.BrowserCommands.openTab();
      return;
    }
    const other = this.otherWindow(true);
    if (other) {
      other.focus();
      other.BrowserCommands.openTab();
    } else {
      this.win.OpenBrowserWindow({ private: true });
    }
  }

  /** Tabs tray: jump between the normal and the private window, landing in its tabs tray. */
  switchPrivateWindow() {
    const wantPrivate = !this.isPrivate();
    const other = this.otherWindow(wantPrivate);
    if (other) {
      other.focus();
      lazy.MobileUI.shellFor(other)?.showTray();
    } else {
      this.win.OpenBrowserWindow({ private: wantPrivate });
    }
  }

  /** Firefox's own application menu (everything the sheet does not list). */
  openFirefoxMenu() {
    this.closeOverlay(true);
    this.win.PanelUI.show();
  }

  /** Toolbar buttons of extensions: [{ id, name, icon, run() }] */
  extensionActions() {
    const actions = [];
    let browserActionFor;
    try {
      browserActionFor = lazy.ExtensionParent.apiManager.global.browserActionFor;
    } catch (e) {
      return actions;
    }
    for (const policy of WebExtensionPolicy.getActiveExtensions()) {
      const extension = policy.extension;
      const action = extension && browserActionFor?.(extension);
      if (!action || (policy.isPrivileged && extension.isHidden)) {
        continue;
      }
      if (this.isPrivate() && !policy.privateBrowsingAllowed) {
        continue; // like Firefox's extensions panel: not run in private windows unless allowed
      }
      let image = "chrome://mozapps/skin/extensions/extensionGeneric.svg";
      try {
        image = extension.getPreferredIcon(32) || image;
      } catch (e) {
        // keep the generic icon
      }
      actions.push({
        id: policy.id,
        name: policy.name,
        icon: image,
        run: () => {
          this.closeOverlay(true);
          action.triggerAction(this.win);
        },
      });
    }
    return actions.sort((a, b) => a.name.localeCompare(b.name));
  }

  showToast(text, action = null) {
    const { doc, toast, win } = this;
    toast.replaceChildren(el(doc, "span", { class: "mui-toast-text", text }));
    if (action) {
      toast.append(
        el(doc, "button", {
          class: "mui-toast-action",
          text: action.label,
          onclick: () => {
            this.hideToast();
            action.run();
          },
        })
      );
    }
    toast.setAttribute("open", "");
    win.clearTimeout(this.toastTimer);
    this.toastTimer = win.setTimeout(() => this.hideToast(), action ? 5000 : 2500);
  }

  hideToast() {
    this.toast.removeAttribute("open");
  }

  // ---- overlays (tabs tray, menu sheet, library) ---------------------------------------------

  /** Shows a sheet/tray. overlay: { root: Element, onClosed?(), scrim?: bool } */
  async openOverlay(overlay) {
    if (this.overlay === overlay) {
      return;
    }
    this.closeOverlay(true);
    this.win.gURLBar?.view?.close();
    this.hidePanels();
    this.overlay = overlay;
    if (!overlay.root.isConnected) {
      this.layer.append(overlay.root);
    }
    overlay.root.hidden = false;
    this.scrim.toggleAttribute("open", overlay.scrim !== false);
    this.root.setAttribute("mui-overlay", overlay.name || "");
    await nextFrame(this.win);
    if (this.overlay === overlay) {
      overlay.root.setAttribute("open", "");
    }
  }

  /** Firefox's own open panels (site panel, extension popups, ...) would cover a sheet. */
  hidePanels() {
    for (const panel of this.doc.querySelectorAll("panel")) {
      if (panel.state === "open" || panel.state === "showing") {
        try {
          panel.hidePopup();
        } catch (e) {
          // already going away
        }
      }
    }
  }

  closeOverlay(immediate = false) {
    const overlay = this.overlay;
    if (!overlay) {
      return;
    }
    this.overlay = null;
    this.scrim.removeAttribute("open");
    this.root.removeAttribute("mui-overlay");
    overlay.root.removeAttribute("open");
    overlay.root.style.transform = "";
    const finish = () => {
      if (this.overlay !== overlay) {
        overlay.root.hidden = true;
        overlay.onClosed?.();
      }
    };
    if (immediate) {
      finish();
    } else {
      this.win.setTimeout(finish, 260);
    }
  }

  get tray() {
    return this._tray;
  }

  get menu() {
    return this._menu;
  }

  toggleTray() {
    this._tray ??= new lazy.TabsTray(this);
    if (this.overlay === this._tray) {
      this.closeOverlay();
    } else {
      this._tray.open();
    }
  }

  showTray() {
    this._tray ??= new lazy.TabsTray(this);
    if (this.overlay !== this._tray) {
      this.closeOverlay(true);
      this._tray.open();
    }
  }

  toggleMenu() {
    if (this.overlay && this.overlay === this._menu) {
      this.closeOverlay();
    } else {
      this.openMenu("main");
    }
  }

  openMenu(view) {
    this._menu ??= new lazy.MenuSheet(this);
    this._menu.open(view);
  }

  openLibrary(view) {
    this._library ??= new lazy.Library(this);
    this._library.open(view);
  }

  onKeyDown(event) {
    if (event.key === "Escape" && this.overlay) {
      event.preventDefault();
      event.stopPropagation();
      this.closeOverlay();
    }
  }
}

export { icon };
