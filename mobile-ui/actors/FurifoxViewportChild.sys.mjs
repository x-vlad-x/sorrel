/* This Source Code Form is subject to the terms of the Mozilla Public
 * License, v. 2.0. If a copy of the MPL was not distributed with this
 * file, You can obtain one at http://mozilla.org/MPL/2.0/. */

// Content-process half of modules/Viewport.sys.mjs: a process actor that only observes
// document-element-inserted. It has no parent side and sends no messages.

import { fixViewport } from "chrome://furifox-mobile/content/modules/Viewport.sys.mjs";

export class FurifoxViewportChild extends JSProcessActorChild {
  observe(subject, topic) {
    if (topic === "document-element-inserted") {
      fixViewport(subject);
    }
  }
}
