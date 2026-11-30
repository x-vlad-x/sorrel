/* This Source Code Form is subject to the terms of the Mozilla Public
 * License, v. 2.0. If a copy of the MPL was not distributed with this
 * file, You can obtain one at http://mozilla.org/MPL/2.0/. */

// Strings of the mobile shell. English is the fallback; a locale table overrides it when the
// application locale starts with its key (the shell follows the language of Furifox itself).

const EN = {
  back: "Back",
  forward: "Forward",
  reload: "Reload",
  stop: "Stop",
  tabs: "Tabs",
  menu: "Menu",
  cancel: "Cancel",
  clear: "Clear",
  close: "Close",
  done: "Done",
  newTab: "New tab",
  newPrivateTab: "New private tab",
  privateTabs: "Private",
  privateBrowsing: "Private browsing",
  closeTab: "Close tab",
  closeAllTabs: "Close all tabs",
  closeOtherTabs: "Close other tabs",
  reopenClosedTab: "Reopen closed tab",
  tabClosed: "Tab closed",
  tabsClosed: "Tabs closed",
  undo: "Undo",
  noTabs: "No open tabs",
  tabsCount: n => `${n} ${n === 1 ? "tab" : "tabs"}`,
  bookmarks: "Bookmarks",
  history: "History",
  downloads: "Downloads",
  passwords: "Passwords",
  extensions: "Extensions",
  manageExtensions: "Manage extensions",
  settings: "Settings",
  findInPage: "Find in page",
  desktopSite: "Desktop site",
  readerView: "Reader view",
  translatePage: "Translate page",
  zoom: "Zoom",
  bookmarkAdd: "Bookmark",
  bookmarkEdit: "Edit bookmark",
  bookmarkAdded: "Bookmark saved",
  bookmarkRemoved: "Bookmark removed",
  copyLink: "Copy link",
  linkCopied: "Link copied",
  share: "Share",
  print: "Print…",
  savePage: "Save page",
  fullMenu: "All Firefox menus",
  moreTools: "More",
  quit: "Quit",
  fullscreen: "Full screen",
  viewSource: "Page source",
  siteInfo: "Site information",
  clearData: "Clear browsing data",
  search: "Search",
  searchHistory: "Search history",
  searchBookmarks: "Search bookmarks",
  empty: "Nothing here yet",
  today: "Today",
  yesterday: "Yesterday",
  older: "Older",
  open: "Open",
  remove: "Remove",
  delete: "Delete",
  openInNewTab: "Open in new tab",
  openInPrivateTab: "Open in private tab",
  showInFolder: "Show in folder",
  downloadDone: "Download finished",
  downloadFailed: "Download failed",
  downloadStarted: "Download started",
  pullToRefresh: "Pull to refresh",
  home: "Home",
  addToHome: "Install as app",
  toolbarTop: "Address bar at the top",
  gestures: "Gestures",
  appearance: "Appearance",
  furifoxSettings: "Furifox mobile interface",
  gestureEdge: "Swipe from a screen edge to go back or forward",
  gestureToolbar: "Swipe on the address bar to switch tabs, swipe up for all tabs",
  gesturePull: "Pull down at the top of a page to reload",
  tabsGrid: "Show tabs as a grid of previews",
  categories: "Settings",
};

const RU = {
  back: "Назад",
  forward: "Вперёд",
  reload: "Обновить",
  stop: "Остановить",
  tabs: "Вкладки",
  menu: "Меню",
  cancel: "Отмена",
  clear: "Очистить",
  close: "Закрыть",
  done: "Готово",
  newTab: "Новая вкладка",
  newPrivateTab: "Новая приватная вкладка",
  privateTabs: "Приватные",
  privateBrowsing: "Приватный просмотр",
  closeTab: "Закрыть вкладку",
  closeAllTabs: "Закрыть все вкладки",
  closeOtherTabs: "Закрыть другие вкладки",
  reopenClosedTab: "Вернуть закрытую вкладку",
  tabClosed: "Вкладка закрыта",
  tabsClosed: "Вкладки закрыты",
  undo: "Вернуть",
  noTabs: "Нет открытых вкладок",
  tabsCount: n => {
    const m10 = n % 10;
    const m100 = n % 100;
    const word = m10 === 1 && m100 !== 11 ? "вкладка" : m10 >= 2 && m10 <= 4 && (m100 < 12 || m100 > 14) ? "вкладки" : "вкладок";
    return `${n} ${word}`;
  },
  bookmarks: "Закладки",
  history: "История",
  downloads: "Загрузки",
  passwords: "Пароли",
  extensions: "Расширения",
  manageExtensions: "Управление расширениями",
  settings: "Настройки",
  findInPage: "Найти на странице",
  desktopSite: "Версия для ПК",
  readerView: "Режим чтения",
  translatePage: "Перевести страницу",
  zoom: "Масштаб",
  bookmarkAdd: "В закладки",
  bookmarkEdit: "Изменить закладку",
  bookmarkAdded: "Закладка сохранена",
  bookmarkRemoved: "Закладка удалена",
  copyLink: "Копировать ссылку",
  linkCopied: "Ссылка скопирована",
  share: "Поделиться",
  print: "Печать…",
  savePage: "Сохранить страницу",
  fullMenu: "Все меню Firefox",
  moreTools: "Ещё",
  quit: "Выйти",
  fullscreen: "Во весь экран",
  viewSource: "Исходный код",
  siteInfo: "Сведения о сайте",
  clearData: "Очистить данные",
  search: "Поиск",
  searchHistory: "Поиск в истории",
  searchBookmarks: "Поиск в закладках",
  empty: "Здесь пока пусто",
  today: "Сегодня",
  yesterday: "Вчера",
  older: "Раньше",
  open: "Открыть",
  remove: "Убрать",
  delete: "Удалить",
  openInNewTab: "Открыть в новой вкладке",
  openInPrivateTab: "Открыть в приватной вкладке",
  showInFolder: "Показать в папке",
  downloadDone: "Загрузка завершена",
  downloadFailed: "Загрузка не удалась",
  downloadStarted: "Загрузка началась",
  pullToRefresh: "Потяните, чтобы обновить",
  home: "Домой",
  addToHome: "Установить как приложение",
  toolbarTop: "Адресная строка сверху",
  gestures: "Жесты",
  appearance: "Внешний вид",
  furifoxSettings: "Мобильный интерфейс Furifox",
  gestureEdge: "Свайп от края экрана — назад или вперёд",
  gestureToolbar: "Свайп по адресной строке — переключение вкладок, вверх — все вкладки",
  gesturePull: "Потянуть страницу вниз в самом верху — обновить",
  tabsGrid: "Показывать вкладки сеткой с миниатюрами",
  categories: "Настройки",
};

const TABLES = { ru: RU };

let table = null;
function current() {
  if (!table) {
    let locale = "en";
    try {
      locale = Services.locale.appLocaleAsBCP47 || "en";
    } catch (e) {
      // keep English
    }
    table = TABLES[locale.split("-")[0].toLowerCase()] || EN;
  }
  return table;
}

/** S("key") or S("key", arg) for the entries that are functions. */
export function S(key, ...args) {
  const value = current()[key] ?? EN[key] ?? key;
  return typeof value === "function" ? value(...args) : value;
}
