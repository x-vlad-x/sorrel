/* This Source Code Form is subject to the terms of the Mozilla Public
 * License, v. 2.0. If a copy of the MPL was not distributed with this
 * file, You can obtain one at http://mozilla.org/MPL/2.0/. */

// Library: bookmarks, history and downloads as one full-screen list with three tabs and a search
// field (Firefox's own Library is a separate desktop window with trees). Tap = open in the current
// tab; the "..." of a row offers the rest (new tab, private tab, copy link, delete).
// Data comes from Places and the Downloads list; nothing is stored by the shell.

import { el, icon, iconButton } from "chrome://furifox-mobile/content/modules/Dom.sys.mjs";
import { S } from "chrome://furifox-mobile/content/modules/Strings.sys.mjs";

const lazy = {};
ChromeUtils.defineESModuleGetters(lazy, {
  PlacesUtils: "resource://gre/modules/PlacesUtils.sys.mjs",
  Downloads: "resource://gre/modules/Downloads.sys.mjs",
  DownloadUtils: "resource://gre/modules/DownloadUtils.sys.mjs",
  BrowserWindowTracker: "resource:///modules/BrowserWindowTracker.sys.mjs",
  DownloadsCommon: "resource:///modules/DownloadsCommon.sys.mjs",
});

/** Open a finished download the way Firefox's own downloads UI does (its checks included). */
function openDownload(download) {
  lazy.DownloadsCommon.openDownload(download).catch(console.error);
}

const VIEWS = ["bookmarks", "history", "downloads"];
const HISTORY_LIMIT = 300;
const FOLDER = "text/x-moz-place-container";
const BOOKMARK = "text/x-moz-place";

function fileName(path) {
  return String(path || "").split("/").pop() || path;
}

export class Library {
  constructor(shell) {
    this.shell = shell;
    this.win = shell.win;
    this.doc = shell.doc;
    this.name = "library";
    this.scrim = false;
    this.view = "bookmarks";
    this.folders = []; // bookmark folder path below the root, as tree nodes
    this.generation = 0;
    this.build();
  }

  build() {
    const { doc } = this;
    this.title = el(doc, "span", { class: "ffx-tray-title" });
    this.backButton = iconButton(doc, "back", S("back"), () => this.goUp());
    this.segments = el(
      doc,
      "div",
      { class: "ffx-seg", role: "tablist" },
      VIEWS.map(view =>
        el(doc, "button", { class: "ffx-seg-btn", role: "tab", "data-view": view, text: S(view), onclick: () => this.show(view) })
      )
    );
    this.search = el(doc, "input", { class: "ffx-search", type: "search", enterkeyhint: "search" });
    this.search.addEventListener("input", () => this.scheduleRefresh());
    this.list = el(doc, "div", { class: "ffx-lib-list" });
    this.actions = el(doc, "div", { class: "ffx-lib-actions", hidden: true });
    this.actionsScrim = el(doc, "div", { class: "ffx-lib-scrim", hidden: true, onclick: () => this.hideActions() });
    // one way out, as in the tabs tray: "down" closes at the top level, "back" leaves a folder
    const header = el(doc, "div", { class: "ffx-tray-header" }, [this.backButton, this.title]);
    this.root = el(doc, "div", { id: "ffx-library", class: "ffx-overlay", hidden: true, role: "dialog" }, [
      header,
      this.segments,
      el(doc, "div", { class: "ffx-search-box" }, [icon(doc, "find"), this.search]),
      this.list,
      this.actionsScrim,
      this.actions,
    ]);
    this.shell.gestures?.makeSheetDraggable(this.root, header, () => this.shell.closeOverlay());
  }

  open(view = "bookmarks") {
    this.shell.openOverlay(this);
    this.search.value = "";
    this.folders = [];
    this.tree = null;
    this.show(view);
  }

  onClosed() {
    this.generation++; // a refresh still in flight must not fill the closed list
    this.win.clearTimeout(this.refreshTimer);
    this.hideActions();
    this.detachDownloads();
    this.list.replaceChildren();
    this.tree = null;
  }

  show(view) {
    this.view = VIEWS.includes(view) ? view : "bookmarks";
    for (const button of this.segments.children) {
      button.toggleAttribute("selected", button.dataset.view === this.view);
    }
    this.search.placeholder = this.view === "history" ? S("searchHistory") : this.view === "bookmarks" ? S("searchBookmarks") : S("search");
    this.search.parentNode.hidden = this.view === "downloads";
    if (this.view !== "downloads") {
      this.detachDownloads();
    }
    this.refresh();
  }

  scheduleRefresh() {
    this.win.clearTimeout(this.refreshTimer);
    this.refreshTimer = this.win.setTimeout(() => this.refresh({ keepScroll: true }), 180);
  }

  /** @param keepScroll  same list updated (download progress, a deleted row): stay where the user is */
  async refresh({ keepScroll = false } = {}) {
    const generation = ++this.generation;
    const query = this.search.value.trim();
    let rows = [];
    try {
      if (this.view === "bookmarks") {
        rows = await this.bookmarkRows(query);
      } else if (this.view === "history") {
        rows = await this.historyRows(query);
      } else {
        rows = await this.downloadRows(generation);
      }
    } catch (e) {
      console.error("Furifox library:", e);
    }
    if (generation !== this.generation) {
      return; // a newer request finished the job
    }
    const folder = this.currentFolder();
    this.title.textContent = folder ? this.folderTitle(folder) : S(this.view);
    this.backButton.firstElementChild.style.transform = folder ? "" : "rotate(-90deg)";
    this.backButton.title = folder ? S("back") : S("close");
    this.backButton.setAttribute("aria-label", this.backButton.title);
    if (!rows.length) {
      rows = [el(this.doc, "div", { class: "ffx-lib-empty", text: S("empty") })];
    }
    const scrollTop = this.list.scrollTop;
    this.list.replaceChildren(...rows);
    this.list.scrollTop = keepScroll ? scrollTop : 0;
  }

  /** The open bookmark folder, or null at the top (a root opened by itself counts as the top). */
  currentFolder() {
    if (this.view !== "bookmarks" || this.search.value.trim()) {
      return null;
    }
    const minDepth = this.autoRoot ? 2 : 1;
    return this.folders.length >= minDepth ? this.folders.at(-1) : null;
  }

  goUp() {
    if (this.currentFolder()) {
      this.folders.pop();
      this.refresh();
    } else {
      this.shell.closeOverlay();
    }
  }

  // ---- rows -------------------------------------------------------------------------------------------

  row({ image, iconName, title, subtitle, onclick, menu }) {
    const { doc } = this;
    const lead = iconName
      ? icon(doc, iconName)
      : el(doc, "img", { class: "ffx-row-icon", alt: "", src: image, loading: "lazy" });
    const row = el(doc, "div", { class: "ffx-row", role: "button", tabindex: "0", onclick }, [
      lead,
      el(doc, "div", { class: "ffx-row-text" }, [
        el(doc, "span", { class: "ffx-row-title", text: title }),
        subtitle ? el(doc, "span", { class: "ffx-row-sub", text: subtitle }) : null,
      ]),
      menu
        ? iconButton(doc, "more", S("menu"), event => {
            event.stopPropagation();
            menu();
          })
        : iconName === "folder"
          ? icon(doc, "chevron")
          : null,
    ]);
    if (menu) {
      row.addEventListener("contextmenu", event => {
        event.preventDefault();
        menu();
      });
    }
    return row;
  }

  /** @param bookmark  true for bookmarks: only they may hold javascript: / data: URLs (as in Firefox) */
  pageRow(url, title, remove, bookmark = false) {
    let host = url;
    try {
      host = Services.io.newURI(url).displayHostPort || url;
    } catch (e) {
      // keep the raw string
    }
    return this.row({
      image: `page-icon:${url}`,
      title: title || host,
      subtitle: host,
      onclick: () => this.openUrl(url, "current", bookmark),
      menu: () =>
        this.showActions(title || host, [
          ["new-tab", S("openInNewTab"), () => this.openUrl(url, "tab", bookmark)],
          ["private", S("openInPrivateTab"), () => this.openUrl(url, "private", bookmark)],
          ["link", S("copyLink"), () => this.copy(url)],
          ["delete", S("delete"), remove],
        ]),
    });
  }

  heading(text) {
    return el(this.doc, "div", { class: "ffx-lib-heading", text });
  }

  // ---- bookmarks ----------------------------------------------------------------------------------------

  async bookmarkRows(query) {
    const { bookmarks } = lazy.PlacesUtils;
    const removeBookmark = guid => async () => {
      await bookmarks.remove(guid);
      this.tree = null;
      this.refresh({ keepScroll: true });
    };
    if (query) {
      const found = await bookmarks.search(query);
      return found.filter(item => item.url).slice(0, 200).map(item => this.pageRow(item.url.href, item.title, removeBookmark(item.guid), true));
    }
    if (!this.tree) {
      this.tree = await lazy.PlacesUtils.promiseBookmarksTree(bookmarks.rootGuid);
      // re-resolve the open folders in the fresh tree
      let node = this.tree;
      const path = [];
      for (const old of this.folders) {
        node = node?.children?.find(child => child.guid === old.guid);
        if (!node) {
          break;
        }
        path.push(node);
      }
      this.folders = path;
    }
    const folder = this.folders.at(-1);
    let children = (folder || this.tree)?.children || [];
    if (!folder) {
      // the roots: show their folders only when they hold something; a single one is opened
      // right away and is then the top level
      children = children.filter(child => child.children?.length);
      this.autoRoot = children.length === 1;
      if (this.autoRoot) {
        this.folders.push(children[0]);
        children = children[0].children || [];
      }
    }
    return children
      .filter(child => child.type === FOLDER || child.type === BOOKMARK)
      .map(child =>
        child.type === FOLDER
          ? this.row({
              iconName: "folder",
              title: this.folderTitle(child),
              subtitle: String(child.children?.length || 0),
              onclick: () => {
                this.folders.push(child);
                this.refresh();
              },
            })
          : this.pageRow(child.uri, child.title, removeBookmark(child.guid), true)
      );
  }

  /** Root folders have internal titles ("menu", "unfiled"); Places knows their real names. */
  folderTitle(node) {
    try {
      return lazy.PlacesUtils.bookmarks.getLocalizedTitle({ guid: node.guid, title: node.title }) || S("bookmarks");
    } catch (e) {
      return node.title || S("bookmarks");
    }
  }

  // ---- history --------------------------------------------------------------------------------------------

  async historyRows(query) {
    const db = await lazy.PlacesUtils.promiseDBConnection();
    const where = query ? "AND (h.title LIKE :q ESCAPE '/' OR h.url LIKE :q ESCAPE '/')" : "";
    const params = { limit: HISTORY_LIMIT };
    if (query) {
      params.q = `%${query.replace(/[/%_]/g, "/$&")}%`;
    }
    const result = await db.executeCached(
      `SELECT h.url AS url, h.title AS title, MAX(v.visit_date) AS last
         FROM moz_historyvisits v JOIN moz_places h ON h.id = v.place_id
        WHERE h.hidden = 0 ${where}
        GROUP BY h.id ORDER BY last DESC LIMIT :limit`,
      params
    );
    const rows = [];
    const dayStart = new Date();
    dayStart.setHours(0, 0, 0, 0);
    const today = dayStart.getTime();
    const format = new Intl.DateTimeFormat(undefined, { day: "numeric", month: "long", year: "numeric" });
    let lastLabel = null;
    for (const record of result) {
      const url = record.getResultByName("url");
      const time = record.getResultByName("last") / 1000;
      const label = time >= today ? S("today") : time >= today - 86400000 ? S("yesterday") : format.format(new Date(time));
      if (label !== lastLabel) {
        rows.push(this.heading(label));
        lastLabel = label;
      }
      rows.push(
        this.pageRow(url, record.getResultByName("title"), async () => {
          await lazy.PlacesUtils.history.remove(url);
          this.refresh({ keepScroll: true });
        })
      );
    }
    return rows;
  }

  // ---- downloads ------------------------------------------------------------------------------------------

  async downloadRows(generation) {
    // a private window lists its own downloads, a normal one never shows private ones
    const list = await lazy.Downloads.getList(this.shell.isPrivate() ? lazy.Downloads.PRIVATE : lazy.Downloads.PUBLIC);
    if (generation !== this.generation) {
      return []; // closed or switched away meanwhile: do not attach a view nobody detaches
    }
    if (!this.downloadsView) {
      this.downloadsView = {
        onDownloadAdded: () => this.scheduleRefresh(),
        onDownloadChanged: () => this.scheduleRefresh(),
        onDownloadRemoved: () => this.scheduleRefresh(),
      };
      this.downloadsList = list;
      await list.addView(this.downloadsView);
    }
    const downloads = (await list.getAll()).sort((a, b) => (b.startTime || 0) - (a.startTime || 0));
    return downloads.map(download => {
      const name = fileName(download.target.path);
      let status;
      if (download.succeeded) {
        status = lazy.DownloadUtils.getTransferTotal(download.target.size || download.totalBytes || 0);
      } else if (download.error) {
        status = S("downloadFailed");
      } else if (download.canceled) {
        status = S("cancel");
      } else {
        status = download.hasProgress ? `${download.progress}%` : "…";
      }
      const remove = async () => {
        await list.remove(download);
        await download.finalize(true);
      };
      return this.row({
        image: `moz-icon://${encodeURIComponent(name)}?size=32`,
        title: name,
        subtitle: status,
        onclick: () => {
          if (download.succeeded) {
            openDownload(download);
          }
        },
        menu: () =>
          this.showActions(name, [
            download.succeeded && ["open", S("open"), () => openDownload(download)],
            download.succeeded && ["folder", S("showInFolder"), () => download.showContainingDirectory().catch(console.error)],
            !download.stopped && ["close", S("cancel"), () => download.cancel().catch(console.error)],
            ["link", S("copyLink"), () => this.copy(download.source.url)],
            ["delete", S("remove"), remove],
          ]),
      });
    });
  }

  detachDownloads() {
    if (this.downloadsView) {
      try {
        this.downloadsList.removeView(this.downloadsView); // synchronous in Firefox 161
      } catch (e) {
        console.error("Furifox library: downloads view", e);
      }
      this.downloadsView = null;
      this.downloadsList = null;
    }
  }

  // ---- actions ----------------------------------------------------------------------------------------------

  /**
   * Opens like Firefox's Library (PlacesUIUtils): javascript: and data: only from bookmarks (bug
   * 224521), a bookmarklet runs in the current page.
   */
  openUrl(url, where, bookmark = false) {
    const { win } = this;
    const scriptLike = /^\s*(javascript|data):/i.test(url);
    if (scriptLike && !bookmark) {
      return;
    }
    const isJavaScript = /^\s*javascript:/i.test(url);
    this.shell.closeOverlay();
    const options = { allowPopups: isJavaScript, allowInheritPrincipal: isJavaScript };
    if (where === "private") {
      win.openTrustedLinkIn(url, "window", { ...options, private: true });
    } else {
      win.openTrustedLinkIn(url, isJavaScript ? "current" : where, options);
    }
  }

  copy(text) {
    Cc["@mozilla.org/widget/clipboardhelper;1"].getService(Ci.nsIClipboardHelper).copyString(text);
    this.shell.showToast(S("linkCopied"));
  }

  /** entries: [iconName, label, run] (false entries are skipped) */
  showActions(title, entries) {
    const { doc } = this;
    const rows = entries.filter(Boolean).map(([iconName, label, run]) =>
      el(doc, "button", {
        class: "ffx-item",
        onclick: async () => {
          this.hideActions();
          try {
            await run();
          } catch (e) {
            console.error("Furifox library:", e);
          }
        },
      }, [icon(doc, iconName), el(doc, "span", { class: "ffx-item-label", text: label })])
    );
    this.actions.replaceChildren(el(doc, "div", { class: "ffx-lib-actions-title", text: title }), ...rows);
    this.actions.hidden = false;
    this.actionsScrim.hidden = false;
    this.win.requestAnimationFrame(() =>
      this.win.requestAnimationFrame(() => {
        this.actions.setAttribute("open", "");
        this.actionsScrim.setAttribute("open", "");
      })
    );
  }

  hideActions() {
    this.actions.removeAttribute("open");
    this.actionsScrim.removeAttribute("open");
    this.win.setTimeout(() => {
      if (!this.actions.hasAttribute("open")) {
        this.actions.hidden = true;
        this.actionsScrim.hidden = true;
      }
    }, 220);
  }
}

/**
 * Downloads report themselves with a toast in the active window (Firefox's downloads panel does
 * not open by itself in the mobile shell, browser.download.alwaysOpenPanel=false).
 */
export const DownloadToasts = {
  started: false,

  async init(shellFor) {
    if (this.started) {
      return;
    }
    this.started = true;
    try {
      const list = await lazy.Downloads.getList(lazy.Downloads.ALL);
      const known = new WeakSet(await list.getAll());
      const done = new WeakSet();
      // a private download reports in a private window only, a normal one in a normal window only
      const toast = (download, text, action) => {
        const win = lazy.BrowserWindowTracker.getTopWindow({ private: !!download.source.isPrivate });
        const shell = win && shellFor(win);
        if (shell?.mobile) {
          shell.showToast(text, action);
        }
      };
      await list.addView({
        onDownloadAdded(download) {
          if (!known.has(download)) {
            known.add(download);
            toast(download, `${S("downloadStarted")}: ${fileName(download.target.path)}`);
          }
        },
        onDownloadChanged(download) {
          if (done.has(download) || !known.has(download)) {
            return;
          }
          if (download.succeeded) {
            done.add(download);
            toast(download, `${S("downloadDone")}: ${fileName(download.target.path)}`, {
              label: S("open"),
              run: () => openDownload(download),
            });
          } else if (download.error) {
            done.add(download);
            toast(download, `${S("downloadFailed")}: ${fileName(download.target.path)}`);
          }
        },
      });
    } catch (e) {
      console.error("Furifox mobile: downloads", e);
    }
  },
};
