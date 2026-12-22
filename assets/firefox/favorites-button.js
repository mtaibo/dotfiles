// A star button that shows and hides the bookmarks toolbar, like Safari's
// favourites bar. Firefox has no such button, so this autoconfig script makes
// one (loaded from mozilla.cfg, see modules/home/browsers/firefox.nix). Its
// look is in modules/home/browsers/firefox-theme.nix.
(() => {
  const topic = "final-ui-startup";
  const observer = {
    observe() {
      Services.obs.removeObserver(observer, topic);
      try {
        const { CustomizableUI } = ChromeUtils.importESModule(
          "moz-src:///browser/components/customizableui/CustomizableUI.sys.mjs"
        );
        CustomizableUI.createWidget({
          id: "favorites-button",
          type: "button",
          label: "Favorites",
          tooltiptext: "Show or hide favorites",
          defaultArea: CustomizableUI.AREA_NAVBAR,
          onCommand(event) {
            const bar = event.target.ownerDocument.getElementById("PersonalToolbar");
            CustomizableUI.setToolbarVisibility("PersonalToolbar", bar.collapsed);
          },
        });
      } catch (e) {
        Cu.reportError(e);
      }
    },
  };
  Services.obs.addObserver(observer, topic);
})();
