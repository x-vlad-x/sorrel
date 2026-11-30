// l10n_check.js — chrome JS for tools/ui/ui.sh jsf (D27): which locale the running Furifox uses,
// what it packages and what the brand strings resolve to. Returns a JSON object.
const L = new Localization(
  ["branding/brand.ftl", "browser/aboutDialog.ftl", "browser/preferences/preferences.ftl"],
  true
);
const [aboutTitle] = L.formatMessagesSync([{ id: "aboutDialog-title" }]);
const osp = Cc["@mozilla.org/intl/ospreferences;1"].getService(Ci.mozIOSPreferences);
const brandProps = Services.strings.createBundle("chrome://branding/locale/brand.properties");
const defaults = Services.prefs.getDefaultBranch("");
const win = Services.wm.getMostRecentWindow("navigator:browser");
return {
  appLocale: Services.locale.appLocaleAsBCP47,
  requestedLocales: Services.locale.requestedLocales,
  systemLocales: osp.systemLocales,
  packagedLocales: Services.locale.packagedLocales,
  availableLocales: Services.locale.availableLocales,
  "intl.locale.requested(default)": defaults.getStringPref("intl.locale.requested", "<unset>"),
  "intl.locale.requested(hasUserValue)": Services.prefs.prefHasUserValue("intl.locale.requested"),
  "intl.multilingual.enabled": Services.prefs.getBoolPref("intl.multilingual.enabled"),
  "intl.multilingual.downloadEnabled": Services.prefs.getBoolPref("intl.multilingual.downloadEnabled"),
  "intl.multilingual.aboutWelcome.languageMismatchEnabled": Services.prefs.getBoolPref(
    "intl.multilingual.aboutWelcome.languageMismatchEnabled"
  ),
  aboutDialogTitle: aboutTitle.attributes.find(a => a.name == "title").value,
  chooseLanguageDescription: L.formatValueSync("choose-browser-language-description"),
  brandShortName_properties: brandProps.GetStringFromName("brandShortName"),
  brandFullName_properties: brandProps.GetStringFromName("brandFullName"),
  windowTitle: win.document.title,
  // legacy .properties (chrome registry) follow the app locale too
  appstringsFileNotFound: Services.strings
    .createBundle("chrome://browser/locale/appstrings.properties")
    .GetStringFromName("fileNotFound"),
};
