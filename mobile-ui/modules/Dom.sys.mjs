/* This Source Code Form is subject to the terms of the Mozilla Public
 * License, v. 2.0. If a copy of the MPL was not distributed with this
 * file, You can obtain one at http://mozilla.org/MPL/2.0/. */

// Small DOM helpers for the shell (HTML elements inside browser.xhtml).

export const HTML_NS = "http://www.w3.org/1999/xhtml";

/**
 * el(doc, "button", { class: "a b", text: "Label", onclick: fn, id: "x", hidden: true }, [children])
 * Properties: class, text, on<event>; everything else is an attribute (false/null = absent).
 */
export function el(doc, tag, props = {}, children = []) {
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
  for (const child of children) {
    if (child) {
      node.append(child);
    }
  }
  return node;
}

/** An icon: <span class="mui-icon mui-i-NAME">; the image comes from css/shell.css. */
export function icon(doc, name) {
  return el(doc, "span", { class: `mui-icon mui-i-${name}`, "aria-hidden": "true" });
}

/** A round icon button. */
export function iconButton(doc, name, label, onclick, extra = {}) {
  return el(doc, "button", { class: "mui-btn", title: label, "aria-label": label, onclick, ...extra }, [
    icon(doc, name),
  ]);
}

export function clamp(value, min, max) {
  return Math.min(max, Math.max(min, value));
}

/** Resolves after the next frame was painted (for transitions that start from a new state). */
export function nextFrame(win) {
  return new Promise(resolve => win.requestAnimationFrame(() => win.requestAnimationFrame(resolve)));
}
