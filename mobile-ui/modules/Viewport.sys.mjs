/* This Source Code Form is subject to the terms of the Mozilla Public
 * License, v. 2.0. If a copy of the MPL was not distributed with this
 * file, You can obtain one at http://mozilla.org/MPL/2.0/. */

// Pages of the browser itself on a phone-sized viewport.
//
// The shell turns on dom.meta-viewport.enabled so that web pages behave as in a mobile browser:
// a page without <meta name=viewport> is a desktop page, laid out 980px wide and zoomed out. The
// browser's own pages (about:preferences, about:addons, extension popups and option pages, ...)
// were written for desktop Firefox, which never looks at that tag, so most do not carry it - and
// would be shown as shrunken desktop pages. They get the tag here. Runs in every process (parent:
// observer in boot.sys.mjs; content: actors/FurifoxViewportChild.sys.mjs) when the root element
// of a document is inserted, i.e. before the first layout.

const HTML_NS = "http://www.w3.org/1999/xhtml";
const CONTENT = "width=device-width, initial-scale=1";
// The tag goes in at once (no flash of a zoomed-out page, and extension popups are measured at
// their real width); when the page turns out to have its own tag, ours is removed again.
const INTERNAL = new Set(["about", "chrome", "resource", "moz-src", "view-source", "moz-extension"]);

function makeMeta(doc) {
  const meta = doc.createElementNS(HTML_NS, "meta");
  meta.setAttribute("name", "viewport");
  meta.setAttribute("content", CONTENT);
  meta.setAttribute("data-furifox", "");
  return meta;
}

export function fixViewport(doc) {
  try {
    const root = doc?.documentElement;
    const win = doc?.defaultView;
    if (!root || !win || root.namespaceURI !== HTML_NS || root.localName !== "html") {
      return;
    }
    if (win.top !== win || win.docShell?.itemType !== Ci.nsIDocShellTreeItem.typeContent) {
      return; // frames ignore the tag; browser windows are not scaled
    }
    const scheme = doc.documentURIObject?.scheme;
    const plainText = doc.contentType === "text/plain";
    if (!INTERNAL.has(scheme) && !plainText) {
      return;
    }
    if (doc.documentURI === "about:blank") {
      return;
    }
    const own = makeMeta(doc);
    root.append(own);
    win.addEventListener(
      "DOMContentLoaded",
      () => {
        const theirs = [...doc.querySelectorAll('meta[name="viewport" i]')].some(meta => meta !== own);
        if (theirs) {
          own.remove(); // the page knows what it wants
        } else if (doc.head) {
          doc.head.append(own);
        }
      },
      { once: true }
    );
  } catch (e) {
    // a document that goes away while it loads is nothing to report
  }
}
