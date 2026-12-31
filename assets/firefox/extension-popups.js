// Names the windows that extensions open (Bitwarden's and 1Password's passkey
// prompts) before they show. They start as "Mozilla Firefox", like any other,
// and Hyprland decides where a window goes from its first title: with these
// it opens them as a small panel (modules/home/desktop/hyprland.nix).
// It has to be on DOMContentLoaded: "browser-window-before-show" comes with
// the load event, and the window is sometimes on screen by then.
(() => {
  const firstURL = arg => {
    if (arg instanceof Ci.nsIArray) {
      return arg.length ? arg.queryElementAt(0, Ci.nsISupportsString).data : "";
    }
    return arg instanceof Ci.nsISupportsString ? arg.data : String(arg ?? "");
  };

  Services.obs.addObserver(win => {
    win.addEventListener("DOMContentLoaded", () => {
      try {
        const url = firstURL(win.arguments?.[0]);
        if (
          win.location.href === "chrome://browser/content/browser.xhtml" &&
          !win.toolbar.visible &&
          url.startsWith("moz-extension://")
        ) {
          // Bitwarden's passkey prompt has little in it: a smaller panel.
          win.document.title = url.includes("#/fido2") ? "Extension passkey" : "Extension popup";
        }
      } catch (e) {
        Cu.reportError(e);
      }
    }, { once: true });
  }, "domwindowopened");
})();
