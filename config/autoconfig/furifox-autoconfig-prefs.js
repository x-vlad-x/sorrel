// Furifox: enable the mobile UI loader. Installed by the furifox .deb as
// /usr/lib/furifox/defaults/pref/furifox-autoconfig-prefs.js. Not part of omni.ja on purpose:
// a configured but missing autoconfig file is fatal at start-up, so only the package that ships
// /usr/lib/furifox/furifox-mobile-autoconfig.js may set this. (MPL-2.0)
pref("general.config.filename", "furifox-mobile-autoconfig.js");
pref("general.config.obscure_value", 0);
// The loader needs chrome privileges (it registers mcf's chrome.manifest). The file is
// root-owned in /usr/lib/furifox, like the system firefox's mobile-config-autoconfig.js.
pref("general.config.sandbox_enabled", false);
