// Only blank tabs are glass. browser.tabs.allow_transparent_browser makes every
// tab see-through, so sites that count on the browser's default background
// (App Store Connect) end up with dark text over the wallpaper. This autoconfig
// script (loaded from mozilla.cfg, see modules/home/browsers/firefox.nix) keeps
// the "transparent" attribute on blank pages and takes it off everywhere else,
// where Firefox then paints its usual white, or dark if the site supports it.
(() => {
  const update = (win, browser, uri) =>
    browser.toggleAttribute("transparent", win.isBlankPageURL(uri.spec));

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
