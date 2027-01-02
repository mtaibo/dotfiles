// Only blank tabs, Firefox's settings, Telegram, TPCloud and 1Password are glass.
// browser.tabs.allow_transparent_browser makes every tab see-through, so sites
// that count on the browser's default background (App Store Connect) end up
// with dark text over the wallpaper. This autoconfig script (loaded from
// mozilla.cfg, see modules/home/browsers/firefox.nix) keeps
// the "transparent" attribute on blank pages and on the sites that
// modules/home/browsers/firefox-theme.nix restyles for it, and takes it off
// everywhere else, where Firefox then paints its usual white, or dark if the
// site supports it.
(() => {
  const GLASS_SITES = [
    "https://web.telegram.org/a/",
    "https://cloud.migueltaibo.com/",
    "https://cloud.migueltaibo.com:8444/", // TPDot
    "https://cloud.local/", // TPCloud at home
    "https://tpcloud.local/",
    "about:preferences",
    "about:addons",
    "about:config",
  ];

  const ONEPASSWORD = "{d634138d-c276-4fc8-924b-40a0ea21d284}";
  const { WebExtensionPolicy } = Cu.getGlobalForObject(Services);

  // Its popup's page, in the windows it opens.
  const isOnePassword = url =>
    /^moz-extension:\/\/[^/]+\/popup\//.test(url) &&
    WebExtensionPolicy.getByHostname(url.split("/")[2])?.id === ONEPASSWORD;

  const isGlass = (win, url) =>
    win.isBlankPageURL(url) || isOnePassword(url) || GLASS_SITES.some(site => url.startsWith(site));

  // And its popup in the toolbar, before it loads.
  const { ExtensionParent } = ChromeUtils.importESModule("resource://gre/modules/ExtensionParent.sys.mjs");
  ExtensionParent.apiManager.on("extension-browser-inserted", (event, browser) => {
    const group = WebExtensionPolicy.getByID(ONEPASSWORD)?.browsingContextGroupId;
    if (browser.getAttribute("webextension-view-type") === "popup" &&
        group && browser.getAttribute("initialBrowsingContextGroupId") === String(group)) {
      browser.setAttribute("transparent", "true");
    }
  });

  const update = (win, browser, uri) =>
    browser.toggleAttribute("transparent", isGlass(win, uri.spec));

  Services.obs.addObserver(win => {
    try {
      if (!Services.prefs.getBoolPref("browser.tabs.allow_transparent_browser", false)) {
        return;
      }
      win.gBrowser.addTabsProgressListener({
        onLocationChange(browser, webProgress, request, location) {
          if (webProgress.isTopLevel) {
            update(win, browser, location);
          }
        },
      });
      // Pages that loaded before the listener was there.
      for (const browser of win.gBrowser.browsers) {
        update(win, browser, browser.currentURI);
      }
    } catch (e) {
      Cu.reportError(e);
    }
  }, "browser-delayed-startup-finished");
})();
