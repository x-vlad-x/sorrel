/* This Source Code Form is subject to the terms of the Mozilla Public
 * License, v. 2.0. If a copy of the MPL was not distributed with this
 * file, You can obtain one at http://mozilla.org/MPL/2.0/. */

// about:preferences on a phone. Firefox's settings page is a two-column desktop page (category
// rail + pane). On a narrow window this module turns it into the usual phone pattern:
//   menu view   a full-width list of the categories (and the search field, and the switches of
//               the mobile shell itself)
//   pane view   one category, full width, with a bar that leads back to the list
// The panes, their controls and the search are Firefox's own; only the navigation around them is
// replaced, plus css/settings.css for touch-sized controls. Runs in the parent process (the page
// is a privileged page loaded there). Wide windows are left alone (media query in the sheet).

const HTML_NS = "http://www.w3.org/1999/xhtml";
const MOBILE_QUERY = "(max-width: 700px), (max-height: 540px)";
const lazy = {};
ChromeUtils.defineESModuleGetters(lazy, {
  S: "chrome://furifox-mobile/content/modules/Strings.sys.mjs",
});

// [pref suffix below furifox.mobile-ui., string key]
const SHELL_SWITCHES = [
  ["toolbar.top", "toolbarTop"],
  ["tabs.grid", "tabsGrid"],
  ["gestures.toolbar-swipe", "gestureToolbar"],
  ["gestures.edge-navigation", "gestureEdge"],
  ["gestures.pull-to-refresh", "gesturePull"],
];

function el(doc, tag, props = {}, children = []) {
  const node = doc.createElementNS(HTML_NS, tag);
  for (const [key, value] of Object.entries(props)) {
    if (key === "class") {
      node.className = value;
    } else if (key === "text") {
      node.textContent = value;
    } else if (key.startsWith("on")) {
      node.addEventListener(key.slice(2), value);
    } else if (value !== false && value != null) {
      node.setAttribute(key, value === true ? "" : value);
    }
  }
  node.append(...children.filter(Boolean));
  return node;
}

class MobileSettings {
  constructor(win) {
    this.win = win;
    this.doc = win.document;
    this.userTouched = false;
  }

  init() {
    const { doc, win } = this;
    const container = doc.querySelector(".pane-container");
    const search = doc.getElementById("search-container");
    const pane = doc.getElementById("mainPrefPane");
    this.nav = doc.getElementById("categories");
    if (!container || !pane || !this.nav) {
      return; // not the settings page this module knows
    }
    this.root = doc.documentElement;
    this.root.setAttribute("ffx-settings", "");

    this.title = el(doc, "span", { class: "ffx-set-title", text: lazy.S("categories") });
    this.bar = el(doc, "div", { id: "ffx-set-bar" }, [
      el(doc, "button", { id: "ffx-set-back", "aria-label": lazy.S("back"), onclick: () => this.showMenu() }),
      this.title,
    ]);
    this.menu = el(doc, "div", { id: "ffx-set-menu" });
    container.prepend(this.bar);
    (search || this.bar).after(this.menu);

    // No keyboard popping up when the page opens: the search field takes focus by itself.
    const input = doc.getElementById("searchInput");
    this.searchInput = input;
    win.addEventListener("pointerdown", () => (this.userTouched = true), { capture: true, once: true });
    if (input) {
      input.addEventListener("focusin", () => {
        if (!this.userTouched && this.mobile) {
          win.setTimeout(() => doc.activeElement?.blur?.(), 0);
        }
      });
      input.addEventListener("input", () => this.onSearchInput());
    }
    doc.addEventListener("paneshown", event => this.onPaneShown(event));
    win.addEventListener("PreferencesSearchCompleted", event => this.onSearchCompleted(event));

    this.mq = win.matchMedia(MOBILE_QUERY);
    this.mq.addEventListener("change", () => this.render());
    // Firefox switches panes itself as well (links inside panes, sub-panes, search results);
    // panes are created on first use, so new children count as well as un-hidden ones.
    new win.MutationObserver(() => this.updateTitle()).observe(pane, {
      attributes: true,
      attributeFilter: ["hidden"],
      childList: true,
      subtree: true,
    });

    // A link into the settings names its pane in the hash; opened plain, show the list.
    this.view = win.location.hash && win.location.hash !== "#general" ? "pane" : "menu";
    this.render();
    if (this.mobile) {
      doc.activeElement?.blur?.();
    }
  }

  get mobile() {
    return this.mq.matches;
  }

  render() {
    this.root.setAttribute("ffx-view", this.view);
    if (this.view === "menu") {
      this.buildMenu();
    }
    this.updateTitle();
  }

  showMenu() {
    if (this.searchInput?.value) {
      // Firefox leaves the results with history.back() and then gives the focus back to the
      // search field: drop it once that pane is shown, or the keyboard stays up over the list.
      this.blurOnPaneShown = true;
      this.searchInput.value = "";
      this.searchInput.dispatchEvent(new this.win.Event("input", { bubbles: true }));
    }
    this.doc.activeElement?.blur?.();
    this.root.removeAttribute("ffx-searching");
    this.view = "menu";
    this.render();
    this.scrollTop();
  }

  showPane(view) {
    this.view = "pane";
    this.root.setAttribute("ffx-view", "pane");
    // the pane is built and shown asynchronously: start it at its top once it is there
    this.scrollOnPaneShown = true;
    this.win.clearTimeout(this.scrollTimer);
    this.scrollTimer = this.win.setTimeout(() => (this.scrollOnPaneShown = false), 2000);
    try {
      this.win.gotoPref(view);
    } catch (e) {
      console.error("Furifox settings:", e);
    }
    this.updateTitle();
    this.scrollTop();
  }

  scrollTop() {
    const scroller = this.doc.querySelector(".main-content");
    if (scroller) {
      scroller.scrollTop = 0;
    }
  }

  /** Typing in "Find in Settings" shows Firefox's results pane; clearing it returns to the list. */
  onSearchInput() {
    const searching = !!this.searchInput?.value;
    const wasSearching = this.root.hasAttribute("ffx-searching");
    this.root.toggleAttribute("ffx-searching", searching);
    if (searching) {
      this.view = "pane";
      this.root.setAttribute("ffx-view", "pane");
    } else if (wasSearching) {
      this.view = "menu";
      this.render();
    }
    this.updateTitle();
  }

  /**
   * Works around a race in Firefox's settings search: the first search switches to the results
   * pane, and that gotoPref() waits for pending localization (a few hundred ms on the phone)
   * before it calls search(category), which hides every pane again. The searches for the
   * following keystrokes have run (or are running) by then, so their results get wiped: the
   * results header ends up hidden although there is a query. Search again in that case.
   */
  onPaneShown(event) {
    this.updateTitle();
    if (this.scrollOnPaneShown) {
      this.scrollOnPaneShown = false;
      this.scrollTop();
      this.win.requestAnimationFrame(() => this.scrollTop());
    }
    if (this.blurOnPaneShown && event.detail?.category !== "paneSearchResults") {
      this.blurOnPaneShown = false;
      this.win.setTimeout(() => this.doc.activeElement?.blur?.(), 0);
    }
    const pane = this.win.gSearchResultsPane;
    if (event.detail?.category === "paneSearchResults" && pane?.searchCompleted) {
      this.repairSearch(); // the late gotoPref came after the last search had finished
    }
  }

  onSearchCompleted(event) {
    if (event.detail) {
      this.repairSearch(); // ... or while it was running
    }
  }

  repairSearch() {
    const pane = this.win.gSearchResultsPane;
    const header = this.doc.getElementById("header-searchResults");
    const value = this.searchInput?.value.trim().toLowerCase();
    if (!pane || !header?.hidden || !value || pane.query !== value) {
      return;
    }
    if (this.repairedQuery === value) {
      return; // once per query, never a loop
    }
    this.repairedQuery = value;
    pane.query = null;
    pane.searchFunction({ target: this.searchInput }).catch(e => console.error("Furifox settings: search", e));
  }

  updateTitle() {
    if (!this.title) {
      return;
    }
    let text = lazy.S("categories");
    if (this.root.hasAttribute("ffx-searching")) {
      // Firefox's own "Search results" heading (hidden by the sheet, the bar names it)
      text = this.doc.getElementById("search-query-header")?.textContent.trim() || text;
    } else if (this.view === "pane") {
      const pane = this.doc.querySelector("#mainPrefPane > setting-pane:not([hidden])");
      const category = pane?.getAttribute("data-category");
      const button = category && this.nav.querySelector(`moz-page-nav-button[view="${category}"]`);
      text = button?.textContent.trim() || lazy.S("categories");
    }
    this.title.textContent = text;
  }

  // ---- the list of categories -----------------------------------------------------------------------

  buildMenu() {
    const { doc } = this;
    const groups = [];
    let group = [];
    const flush = () => {
      if (group.length) {
        groups.push(el(doc, "div", { class: "ffx-set-group" }, group));
        group = [];
      }
    };
    let lastSlot = null;
    for (const node of this.nav.children) {
      if (node.localName === "hr") {
        flush();
        continue;
      }
      if (node.localName !== "moz-page-nav-button" || node.hidden || node.classList.contains("hidden-category")) {
        continue;
      }
      const slot = node.getAttribute("slot");
      if (slot !== lastSlot) {
        flush(); // "Extensions and themes", "Help" form their own group
        lastSlot = slot;
      }
      const view = node.getAttribute("view");
      const label = el(doc, "span", { class: "ffx-set-label" });
      const l10nId = node.getAttribute("data-l10n-id");
      if (l10nId) {
        doc.l10n.setAttributes(label, l10nId);
      } else {
        label.textContent = node.textContent.trim();
      }
      group.push(
        el(doc, "button", { class: "ffx-set-row", onclick: () => (view ? this.showPane(view) : node.click()) }, [
          el(doc, "img", { class: "ffx-set-icon", alt: "", src: node.getAttribute("iconsrc") || "" }),
          label,
          el(doc, "span", { class: "ffx-set-chevron" }),
        ])
      );
    }
    flush();
    this.menu.replaceChildren(...groups, this.shellCard());
  }

  /** The switches of the mobile shell itself. */
  shellCard() {
    const { doc } = this;
    const rows = SHELL_SWITCHES.map(([suffix, key]) => {
      const pref = `furifox.mobile-ui.${suffix}`;
      const input = el(doc, "input", { type: "checkbox", class: "ffx-set-toggle" });
      input.checked = Services.prefs.getBoolPref(pref, false);
      input.addEventListener("change", () => Services.prefs.setBoolPref(pref, input.checked));
      return el(doc, "label", { class: "ffx-set-row ffx-set-switch" }, [
        el(doc, "span", { class: "ffx-set-label", text: lazy.S(key) }),
        input,
      ]);
    });
    return el(doc, "div", { class: "ffx-set-group" }, [
      el(doc, "div", { class: "ffx-set-heading", text: lazy.S("furifoxSettings") }),
      ...rows,
    ]);
  }
}

/**
 * about:addons: the category rail (a moz-page-nav, like in the settings) becomes a strip of chips
 * above the list, which then has the full width. The chips press Firefox's own buttons.
 */
class MobileAddons {
  constructor(win) {
    this.win = win;
    this.doc = win.document;
  }

  init() {
    const { doc, win } = this;
    this.nav = doc.querySelector("categories-box moz-page-nav");
    const content = doc.getElementById("content");
    if (!this.nav || !content) {
      return;
    }
    doc.documentElement.setAttribute("ffx-addons", "");
    this.strip = el(doc, "div", { id: "ffx-nav-strip", role: "tablist" });
    content.prepend(this.strip);
    const sync = () => win.requestAnimationFrame(() => this.sync());
    this.nav.addEventListener("change-view", sync);
    doc.addEventListener("view-selected", sync); // about:addons' own view switches (links, back)
    new win.MutationObserver(sync).observe(this.nav, { attributes: true, subtree: true, childList: true, characterData: true });
    const main = doc.getElementById("main");
    if (main) {
      new win.MutationObserver(sync).observe(main, { childList: true });
    }
    this.sync();
  }

  /** The click handler of a moz-page-nav-button sits on the button inside its shadow tree. */
  activate(button) {
    (button.shadowRoot?.querySelector("button") || button).click();
  }

  sync() {
    const { doc } = this;
    const buttons = [...this.nav.querySelectorAll("moz-page-nav-button")].filter(button => !button.hidden);
    const key = buttons.map(button => button.id || button.getAttribute("view")).join("|");
    if (key !== this.key) {
      this.key = key;
      this.chips = buttons.map(button => {
        const chip = el(doc, "button", { class: "ffx-nav-chip", role: "tab", onclick: () => this.activate(button) }, [
          el(doc, "img", { class: "ffx-chip-icon", alt: "", src: button.getAttribute("iconsrc") || "" }),
          el(doc, "span", { class: "ffx-chip-label" }),
        ]);
        chip._button = button;
        return chip;
      });
      this.strip.replaceChildren(...this.chips);
    }
    for (const chip of this.chips) {
      // the label is the (localized) text of Firefox's button, which may arrive after the button
      const text = chip._button.textContent.trim() || chip._button.getAttribute("title") || "";
      if (chip.lastElementChild.textContent !== text) {
        chip.lastElementChild.textContent = text;
      }
      // moz-page-nav sets `selected` on its buttons after a render; its currentview attribute is
      // already there when the view changes
      const current = this.nav.getAttribute("currentview") ?? this.nav.currentView;
      const view = chip._button.getAttribute("view") ?? chip._button.view;
      const selected = current && view ? current === view : !!chip._button.selected;
      if (selected && !chip.hasAttribute("selected")) {
        chip.scrollIntoView({ inline: "center", block: "nearest" });
      }
      chip.toggleAttribute("selected", selected);
    }
  }
}

const PAGES = [
  [/^about:(preferences|settings)([#?]|$)/, MobileSettings, "chrome://furifox-mobile/content/css/settings.css"],
  [/^about:addons([#?]|$)/, MobileAddons, null],
];

export const SettingsPage = {
  /** chrome-document-global-created: attach to the privileged pages this module knows. */
  maybeAttach(win) {
    let href;
    try {
      href = win?.location?.href;
    } catch (e) {
      return;
    }
    // Firefox's own pages only: top level, system principal (never a web page, whatever its URL)
    const page =
      href && win.top === win && win.document?.nodePrincipal?.isSystemPrincipal && PAGES.find(([pattern]) => pattern.test(href));
    if (!page) {
      return;
    }
    const [, Handler, sheet] = page;
    if (sheet) {
      try {
        win.windowUtils.loadSheetUsingURIString(sheet, win.windowUtils.AUTHOR_SHEET);
      } catch (e) {
        console.error("Furifox settings: sheet", e);
      }
    }
    win.addEventListener(
      "DOMContentLoaded",
      () => {
        try {
          new Handler(win).init();
        } catch (e) {
          console.error("Furifox settings:", e);
        }
      },
      { once: true }
    );
  },
};
