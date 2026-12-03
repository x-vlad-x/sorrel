# Sorrel mobile shell (D26)

The phone interface of Sorrel: Firefox's desktop browser window, turned into a Firefox-for-Android-like
UI by a privileged chrome package next to the application. No Firefox source patches; the shell is
plain JS modules + CSS that only rearrange and restyle Firefox's own window and pages.

## Loading

```
/usr/lib/sorrel/mobile-ui-autoconfig.js           (autoconfig, runs as chrome at startup)
  ├─ GreD/mobile-ui/chrome.manifest  → chrome://mobile-ui/content/
  │    boot.sys.mjs: MobileUI.init({ webApp })
  └─ fallback: /usr/lib/mobile-config-firefox (mcf) when mobile-ui.legacy-mcf=true or
       mobile-ui/ is missing
```

The startup cache is invalidated only when the UI tree changes (stamp
`leafName:newestMtime:count:size[:content hash]` in `mobile-ui.stamp`). Timer-precision prefs are
re-asserted after the UI loads (D16).

## Pieces (mobile-ui/)

| File | Role |
|---|---|
| `boot.sys.mjs` | prefs defaults, UA, USER_SHEET `content.css`, actors, per-window `Shell` (keyed by `window.document`) |
| `modules/Shell.sys.mjs` | per browser window: root attributes `mui-touch` (phone-sized), `mui-mobile` (touch and not a web app), `mui-toolbar-top`, `mui-editing`, `mui-overlay`; bottom toolbar (back, URL pill with reload/stop/clear, tab counter, menu), progress bar, toast, overlays |
| `modules/TabsTray.sys.mjs` | full-screen tabs grid with thumbnails (`WindowGlobalParent.drawSnapshot`), swipe card to close + undo, private tabs (= the private window), list mode |
| `modules/MenuSheet.sys.mjs` | bottom-sheet menu: navigation row, new/private tab, library, passwords, extensions, find, desktop site, reader, translate, zoom, settings, more |
| `modules/Library.sys.mjs` | bookmarks / history / downloads overlay; download toasts |
| `modules/Gestures.sys.mjs` | edge swipe back/forward, toolbar swipe = switch tab / open tray, pull-to-refresh indicator, draggable sheets |
| `actors/MobileUIGestures*` | content side of pull-to-refresh (only at scrollTop 0, honours `overscroll-behavior` and `preventDefault`) |
| `actors/MobileUIViewportChild` + `modules/Viewport.sys.mjs` | `<meta viewport>` for internal pages (meta-viewport is on for the web) |
| `modules/SettingsPage.sys.mjs` + `css/settings.css` | about:preferences as a list of categories → full-width pane; search; Sorrel switches card; dialogs as bottom sheets. about:addons category chips |
| `modules/Addons.sys.mjs` | extensions of the OS packages (system scope, root-owned) are on: default `extensions.autoDisableScopes=3` as in Debian's firefox + a one-time migration for profiles where such an extension stayed disabled |
| `modules/UserAgent.sys.mjs` | Firefox-for-Android UA + mcf's per-site exceptions (credited, MPL-2.0); skipped in desktop-site mode |
| `css/chrome.css`, `css/shell.css` | browser window: hidden desktop toolbars, touch-sized panels/menus, dialogs, shell components |
| `css/content.css` | USER_SHEET, every rule inside `@-moz-document` for internal URLs only |

Firefox's toolbar widgets are hidden but kept (1px, `opacity:0`) so CustomizableUI state, panels
anchored to them and extensions keep working. Web app windows (PWAsForFirefox, D24) get only the
touch-sized panels and dialogs, not the shell toolbar.

## Firefox's own popups and layouts on a phone

* **Popups anchored in the toolbar open above it** (`Shell.flipToolbarPopups`, a wrapper of
  `XULPopupElement.prototype.openPopup` in each browser window): Firefox opens permission prompts,
  extension popups, the site panel, downloads and the app menu below their anchor, which is off-screen
  with the toolbar at the bottom (phoc does not flip popups). The position (argument, options object or
  `position` attribute) is mirrored vertically; nothing changes with the toolbar at the top.
* Opening a shell sheet closes Firefox's open panels.
* **Sidebar** (launcher, vertical tabs, AI window): hidden on a phone; a sidebar panel that is opened
  anyway (extension, shortcut) covers the page area.
* **Settings that break the phone layout are hidden** in about:preferences (`settings.css`): browser
  layout (vertical tabs), links in new windows, keyboard-only options, tab groups, picture-in-picture.
* **Print**: preview on top, settings below at full width.
* **Site information** (menu → More) opens the site panel of the address field, not the Page Info window.
* **Long press on a link/image** shows the context menu only (the word selection Gecko adds on Linux
  is dropped by `MobileUIGesturesChild`).
* The main menu fits a 720×1600 screen without scrolling (zoom is under More).

## Switches (`mobile-ui.*`, also in Settings → "Sorrel mobile interface")

`toolbar.top`, `tabs.grid`, `gestures.toolbar-swipe`, `gestures.edge-navigation`,
`gestures.pull-to-refresh`; `legacy-mcf` (restart) brings back mobile-config-firefox.

Identifiers carry no product name (D30): CSS classes, IDs and root attributes start with `mui-`
(`ffx-` before the rename). Profiles from the Furifox releases kept these switches under
`furifox.mobile-ui.*`; the autoconfig loader copies them to `mobile-ui.*` once, before it decides
between the shell and mcf, and records that in `mobile-ui.migration.prefs-v1`.

## Testing

`tools/ui/ui.sh` drives the dev copy on the phone (`~/sorrel-test/ui-dev`, throw-away profile):
Marionette for state, real multitouch through uinput (`tools/ui/touch.py`, root), `wtype` for text,
`grim` screenshots. `tests/smoke/smoke_phone.sh` (SMOKE_MOBILE=1) checks that the shell is loaded and
active; `tests/pwa/pwa_runtime_test.sh` checks the web app path.
