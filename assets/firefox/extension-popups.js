// Names the windows that extensions open (Bitwarden's and 1Password's passkey
// prompts) before they show. They start as "Mozilla Firefox", like any other,
// and Hyprland decides where a window goes from its first title: with this one
// it opens them as a small panel (modules/home/desktop/hyprland.nix).
(() => {
  const firstURL = arg => {
    if (arg instanceof Ci.nsIArray) {
      return arg.length ? arg.queryElementAt(0, Ci.nsISupportsString).data : "";
    }
    return arg instanceof Ci.nsISupportsString ? arg.data : String(arg ?? "");
  };

  Services.obs.addObserver(win => {
    try {
      if (!win.toolbar.visible && firstURL(win.arguments?.[0]).startsWith("moz-extension://")) {
        win.document.title = "Extension popup";
      }
    } catch (e) {
      Cu.reportError(e);
    }
  }, "browser-window-before-show");
})();
