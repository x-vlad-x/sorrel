/* This Source Code Form is subject to the terms of the Mozilla Public
 * License, v. 2.0. If a copy of the MPL was not distributed with this
 * file, You can obtain one at http://mozilla.org/MPL/2.0/. */

// Menu sheet: the main menu of the mobile shell, a bottom sheet inside the browser window
// (Firefox's own app menu is a separate popup window with desktop-sized rows). Views:
//   main        navigation row, new tab, library, page tools, settings
//   tabs        quick tab actions (long press on the tab counter, "..." in the tabs tray)
//   more        less used commands and the door to Firefox's full menu
//   extensions  toolbar buttons of the installed extensions
// Every entry calls the same command the desktop UI uses.

import { el, icon, iconButton } from "chrome://furifox-mobile/content/modules/Dom.sys.mjs";
import { S } from "chrome://furifox-mobile/content/modules/Strings.sys.mjs";
import { UA_FIREFOX_DESKTOP } from "chrome://furifox-mobile/content/modules/UserAgent.sys.mjs";

const lazy = {};
ChromeUtils.defineESModuleGetters(lazy, {
  PlacesUtils: "resource://gre/modules/PlacesUtils.sys.mjs",
  PlacesUIUtils: "moz-src:///browser/components/places/PlacesUIUtils.sys.mjs",
  SessionStore: "resource:///modules/sessionstore/SessionStore.sys.mjs",
});

export class MenuSheet {
  constructor(shell) {
    this.shell = shell;
    this.win = shell.win;
    this.doc = shell.doc;
    this.name = "menu";
    this.view = "main";
    const { doc } = this;
    this.body = el(doc, "div", { class: "ffx-sheet-body" });
    this.handle = el(doc, "div", { class: "ffx-sheet-handle" });
    this.root = el(doc, "div", { id: "ffx-menu-sheet", class: "ffx-sheet", hidden: true, role: "menu" }, [
      this.handle,
      this.body,
    ]);
    shell.gestures?.makeSheetDraggable(this.root, this.handle, () => shell.closeOverlay());
  }

  get gBrowser() {
    return this.win.gBrowser;
  }

  get browser() {
    return this.gBrowser.selectedBrowser;
  }

  open(view = "main") {
    this.view = view;
    this.render();
    this.shell.openOverlay(this);
    this.body.scrollTop = 0;
  }

  /** Called by the shell when back/forward/loading state changes while the sheet is open. */
  updateState() {
    if (this.shell.overlay === this && this.view === "main") {
      this.render();
    }
  }

  render() {
    const builders = { main: this.mainView, tabs: this.tabsView, more: this.moreView, extensions: this.extensionsView };
    this.body.replaceChildren(...(builders[this.view] || this.mainView).call(this).filter(Boolean));
  }

  // ---- building blocks --------------------------------------------------------------------------

  item(iconName, label, run, { trailing = null, keepOpen = false, disabled = false, checked = null } = {}) {
    const { doc } = this;
    const children = [icon(doc, iconName), el(doc, "span", { class: "ffx-item-label", text: label })];
    if (checked !== null) {
      children.push(el(doc, "span", { class: "ffx-switch", "aria-hidden": "true", checked: checked ? true : false }));
    }
    if (trailing) {
      children.push(trailing);
    }
    return el(doc, "button", {
      class: "ffx-item",
      role: checked === null ? "menuitem" : "menuitemcheckbox",
      "aria-checked": checked === null ? null : String(checked),
      disabled,
      onclick: () => {
        if (!keepOpen) {
          this.shell.closeOverlay();
        }
        try {
          run();
        } catch (e) {
          console.error("Furifox menu:", e);
        }
      },
    }, children);
  }

  submenu(iconName, label, view) {
    return this.item(iconName, label, () => this.open(view), { keepOpen: true, trailing: icon(this.doc, "chevron") });
  }

  separator() {
    return el(this.doc, "div", { class: "ffx-sep", role: "separator" });
  }

  header(title) {
    const { doc } = this;
    return el(doc, "div", { class: "ffx-sheet-header" }, [
      iconButton(doc, "back", S("back"), () => this.open("main")),
      el(doc, "span", { class: "ffx-sheet-title", text: title }),
    ]);
  }

  command(id) {
    this.doc.getElementById(id)?.doCommand();
  }

  commandAvailable(id) {
    const command = this.doc.getElementById(id);
    return !!command && !command.hidden && command.getAttribute("disabled") !== "true";
  }

  // ---- main ---------------------------------------------------------------------------------------

  mainView() {
    const { doc, shell, win } = this;
    const uri = this.browser.currentURI;
    const isWeb = uri.schemeIs("http") || uri.schemeIs("https");

    const star = iconButton(doc, "bookmark", S("bookmarkAdd"), () => this.toggleBookmark(), { disabled: !isWeb && !uri.schemeIs("about") });
    this.star = star;
    this.updateStar();
    const navRow = el(doc, "div", { class: "ffx-nav-row" }, [
      iconButton(doc, "back", S("back"), () => this.run(() => shell.goBack()), { disabled: !shell.canGoBack }),
      iconButton(doc, "forward", S("forward"), () => this.run(() => shell.goForward()), { disabled: !shell.canGoForward }),
      shell.loading
        ? iconButton(doc, "close", S("stop"), () => this.run(() => win.BrowserCommands.stop()))
        : iconButton(doc, "reload", S("reload"), () => this.run(() => win.BrowserCommands.reload())),
      star,
      iconButton(doc, "link", S("copyLink"), () => this.run(() => this.copyLink())),
    ]);

    const reader = this.browser.isArticle || uri.spec.startsWith("about:reader");
    return [
      navRow,
      this.item("new-tab", S("newTab"), () => shell.newTab()),
      this.item("private", S("newPrivateTab"), () => shell.newPrivateTab()),
      this.separator(),
      this.item("bookmarks", S("bookmarks"), () => shell.openLibrary("bookmarks"), { keepOpen: true }),
      this.item("history", S("history"), () => shell.openLibrary("history"), { keepOpen: true }),
      this.item("downloads", S("downloads"), () => shell.openLibrary("downloads"), { keepOpen: true }),
      this.item("passwords", S("passwords"), () => win.LoginHelper.openPasswordManager(win, { entryPoint: "Mainmenu" })),
      this.submenu("extensions", S("extensions"), "extensions"),
      this.separator(),
      this.item("find", S("findInPage"), () => win.gLazyFindCommand("onFindCommand")),
      isWeb && this.item("desktop", S("desktopSite"), () => this.toggleDesktopSite(), { checked: this.isDesktopSite() }),
      reader && this.item("reader", S("readerView"), () => this.command("View:ReaderView"), { checked: uri.spec.startsWith("about:reader") }),
      this.commandAvailable("cmd_translate") && this.item("translate", S("translatePage"), () => this.command("cmd_translate")),
      this.separator(),
      this.item("settings", S("settings"), () => win.openPreferences()),
      this.submenu("more", S("moreTools"), "more"),
    ];
  }

  /** Zoom of the page: − 100% + (in "More": the main view has to fit a phone screen unscrolled). */
  zoomRow() {
    const { doc, win } = this;
    const zoom = Math.round(win.ZoomManager.getZoomForBrowser(this.browser) * 100);
    const zoomLabel = el(doc, "span", { class: "ffx-zoom-value", text: `${zoom}%` });
    const zoomStep = delta => {
      if (delta < 0) {
        win.FullZoom.reduce();
      } else {
        win.FullZoom.enlarge();
      }
      zoomLabel.textContent = `${Math.round(win.ZoomManager.getZoomForBrowser(this.browser) * 100)}%`;
    };
    return el(doc, "div", { class: "ffx-item ffx-item-static" }, [
      icon(doc, "find"),
      el(doc, "span", { class: "ffx-item-label", text: S("zoom") }),
      iconButton(doc, "minus", "−", () => zoomStep(-1)),
      el(doc, "button", { class: "ffx-zoom-reset", onclick: () => { win.FullZoom.reset(); zoomLabel.textContent = "100%"; } }, [zoomLabel]),
      iconButton(doc, "plus", "+", () => zoomStep(1)),
    ]);
  }

  run(fn) {
    this.shell.closeOverlay();
    fn();
  }

  // ---- tabs -----------------------------------------------------------------------------------------

  tabsView() {
    const { shell, win } = this;
    const tabs = shell.visibleTabs();
    const selected = this.gBrowser.selectedTab;
    let closed = 0;
    try {
      closed = lazy.SessionStore.getClosedTabCountForWindow(win);
    } catch (e) {
      // no session data for this window
    }
    return [
      el(this.doc, "div", { class: "ffx-sheet-header" }, [el(this.doc, "span", { class: "ffx-sheet-title", text: S("tabs") })]),
      this.item("new-tab", S("newTab"), () => shell.newTab()),
      this.item("private", S("newPrivateTab"), () => shell.newPrivateTab()),
      this.separator(),
      this.item("close", S("closeTab"), () => this.gBrowser.removeTab(selected, { animate: false })),
      this.item("close", S("closeOtherTabs"), () => this.gBrowser.removeAllTabsBut(selected), { disabled: tabs.length < 2 }),
      this.item("delete", S("closeAllTabs"), () => this.closeAllTabs(), { disabled: !tabs.length }),
      this.item("undo", S("reopenClosedTab"), () => lazy.SessionStore.undoCloseTab(win, 0), { disabled: !closed }),
    ];
  }

  closeAllTabs() {
    const { shell } = this;
    const tabs = shell.visibleTabs();
    const count = tabs.length;
    // Firefox opens a fresh tab when the last one goes (browser.tabs.closeWindowWithLastTab=false).
    this.gBrowser.removeTabs(tabs, { animate: false });
    if (!shell.isPrivate() && count) {
      shell.showToast(S("tabsClosed"), {
        label: S("undo"),
        run: () => {
          for (let i = 0; i < count; i++) {
            try {
              lazy.SessionStore.undoCloseTab(this.win, 0);
            } catch (e) {
              break;
            }
          }
        },
      });
    }
  }

  // ---- more -----------------------------------------------------------------------------------------

  moreView() {
    const { win } = this;
    return [
      this.header(S("moreTools")),
      this.zoomRow(),
      this.separator(),
      this.item("print", S("print"), () => this.command("cmd_print")),
      this.item("save", S("savePage"), () => this.command("Browser:SavePage")),
      this.item("info", S("siteInfo"), () => this.showSiteInfo()),
      this.item("developer", S("viewSource"), () => this.command("View:PageSource")),
      this.item("delete", S("clearData"), () => this.command("Tools:Sanitize")),
      this.separator(),
      this.item("menu", S("fullMenu"), () => this.shell.openFirefoxMenu()),
      this.item("quit", S("quit"), () => win.goQuitApplication({})),
    ];
  }

  /**
   * The site panel of the address field (connection, tracking protection, permissions, cookies):
   * the phone way to see what the site may do. Firefox's Page Info is a separate desktop window
   * that a phone cannot close without a keyboard; it stays reachable from that panel.
   */
  showSiteInfo() {
    const { win, doc } = this;
    const visible = id => {
      const node = doc.getElementById(id);
      return !!node && node.getBoundingClientRect().width > 0;
    };
    try {
      if (win.gTrustPanelHandler && visible("trust-icon-container")) {
        win.gTrustPanelHandler.showPopup();
        return;
      }
      if (win.gIdentityHandler && visible("identity-icon-box")) {
        win.gIdentityHandler._openPopup(new win.MouseEvent("click"));
        return;
      }
    } catch (e) {
      console.error("Furifox menu: site panel", e);
    }
    this.command("View:PageInfo");
  }

  // ---- extensions -----------------------------------------------------------------------------------

  extensionsView() {
    const { win, doc } = this;
    const rows = this.shell.extensionActions().map(action =>
      el(doc, "button", { class: "ffx-item", role: "menuitem", onclick: () => action.run() }, [
        el(doc, "img", { class: "ffx-item-image", alt: "", src: action.icon }),
        el(doc, "span", { class: "ffx-item-label", text: action.name }),
      ])
    );
    return [
      this.header(S("extensions")),
      ...rows,
      rows.length ? this.separator() : null,
      this.item("settings", S("manageExtensions"), () => win.BrowserAddonUI.openAddonsMgr("addons://list/extension")),
    ];
  }

  // ---- page actions -----------------------------------------------------------------------------------

  async updateStar() {
    const star = this.star;
    let bookmarked = false;
    try {
      bookmarked = !!(await lazy.PlacesUtils.bookmarks.fetch({ url: this.browser.currentURI.spec }));
    } catch (e) {
      // not a bookmarkable URL
    }
    if (star === this.star) {
      star.firstElementChild.className = `ffx-icon ffx-i-${bookmarked ? "bookmarked" : "bookmark"}`;
      star.toggleAttribute("checked", bookmarked);
      star.title = bookmarked ? S("bookmarkEdit") : S("bookmarkAdd");
      star._bookmarked = bookmarked;
    }
  }

  async toggleBookmark() {
    const { shell } = this;
    const url = this.browser.currentURI.spec;
    const title = this.gBrowser.selectedTab.label;
    try {
      if (this.star._bookmarked) {
        const existing = [];
        await lazy.PlacesUtils.bookmarks.fetch({ url }, bookmark => existing.push(bookmark));
        for (const bookmark of existing) {
          await lazy.PlacesUtils.bookmarks.remove(bookmark.guid);
        }
        shell.showToast(S("bookmarkRemoved"));
      } else {
        const parentGuid = await lazy.PlacesUIUtils.defaultParentGuid;
        await lazy.PlacesUtils.bookmarks.insert({ parentGuid, url, title });
        shell.showToast(S("bookmarkAdded"));
      }
    } catch (e) {
      console.error("Furifox menu: bookmark", e);
    }
    this.updateStar();
  }

  copyLink() {
    const url = this.browser.currentURI.displaySpec;
    Cc["@mozilla.org/widget/clipboardhelper;1"].getService(Ci.nsIClipboardHelper).copyString(url);
    this.shell.showToast(S("linkCopied"));
  }

  isDesktopSite() {
    return !!this.browser.browsingContext?.customUserAgent;
  }

  toggleDesktopSite() {
    const context = this.browser.browsingContext;
    const desktop = !this.isDesktopSite();
    context.customUserAgent = desktop ? UA_FIREFOX_DESKTOP : "";
    try {
      context.forceDesktopViewport = desktop;
    } catch (e) {
      // not settable for this context
    }
    this.win.BrowserCommands.reloadSkipCache();
  }
}
