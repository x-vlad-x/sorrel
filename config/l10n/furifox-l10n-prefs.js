// Furifox: follow the language of the OS (D27). Installed by the furifox .deb as
// /usr/lib/furifox/defaults/pref/furifox-l10n-prefs.js. (MPL-2.0)
//
// Furifox is a multi-locale build (build/scripts/l10n-repack.sh, config/l10n/locales). An EMPTY
// intl.locale.requested makes LocaleService take the requested locales from the OS
// (OSPreferences: LC_ALL / LC_MESSAGES / LANG, e.g. ru_RU.UTF-8 on FuriOS) and negotiate them
// against the packaged locales; without the pref a non-snap Linux build always starts in en-US
// (intl/locale/LocaleService.cpp ReadRequestedLocales, case 1). Debian's firefox sets the same in
// /etc/firefox/firefox.js. A language picked in Settings is stored as a user pref and wins.
// $GRE/defaults/pref is read during the very first preferences initialisation, i.e. before
// LocaleService reads the pref; firefox.js does not set this pref, so nothing overrides it.
// (Prefs that firefox.js DOES set cannot be changed here — it is read after this directory: the
// intl.multilingual.* download switches are therefore set by the autoconfig, see
// config/autoconfig/furifox-mobile-autoconfig.js FURIFOX_DEFAULTS.)
pref("intl.locale.requested", "");
