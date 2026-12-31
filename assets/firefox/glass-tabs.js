// Only blank tabs and Telegram are glass.
// browser.tabs.allow_transparent_browser makes every tab see-through, so sites
// that count on the browser's default background (App Store Connect) end up
// with dark text over the wallpaper. This autoconfig script (loaded from
// mozilla.cfg, see modules/home/browsers/firefox.nix) keeps
// the "transparent" attribute on blank pages and on the sites that
// modules/home/browsers/firefox-theme.nix restyles for it, and takes it off
// everywhere else, where Firefox then paints its usual white, or dark if the
// site supports it.
(() => {
  const GLASS_SITES = ["https://web.telegram.org/a/"];

  const isGlass = (win, url) =>
    win.isBlankPageURL(url) || GLASS_SITES.some(site => url.startsWith(site));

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
