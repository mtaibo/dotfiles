// macOS only: the windows 1Password opens as a menu under its key in the
// toolbar: no title bar, and tied to the browser window, so they move with it.
// On Linux Hyprland makes them a panel (modules/home/desktop/hyprland.nix). Esc
// closes them, like any menu. They and the popup are glass
// (modules/home/browsers/firefox-theme.nix).
(() => {
  const ONEPASSWORD = "{d634138d-c276-4fc8-924b-40a0ea21d284}";
  const BUTTON = `${ONEPASSWORD.replace(/[{}]/g, "_")}-browser-action`;
  // Its two columns, which don't get narrower.
  const SIZE = { width: 600, height: 450 };
  const GAP = 6;

  const firstURL = arg => {
    if (arg instanceof Ci.nsIArray) {
      return arg.length ? arg.queryElementAt(0, Ci.nsISupportsString).data : "";
    }
    return arg instanceof Ci.nsISupportsString ? arg.data : String(arg ?? "");
  };

  const isOurs = url => url.startsWith("moz-extension://") &&
    Cu.getGlobalForObject(Services).WebExtensionPolicy.getByHostname(url.split("/")[2])?.id === ONEPASSWORD;

  // The browser window it was asked from: the last one used with a toolbar.
  const mainWindow = () => {
    const { BrowserWindowTracker } = ChromeUtils.importESModule("resource:///modules/BrowserWindowTracker.sys.mjs");
    return BrowserWindowTracker.orderedWindows.find(win => win.toolbar.visible && !win.closed);
  };

  const place = (win, main) => {
    const { width, height } = SIZE;
    win.resizeTo(width, height);
    if (!main || main.closed) {
      return;
    }
    const button = main.document.getElementById(BUTTON)?.getBoundingClientRect();
    const bar = main.document.getElementById("nav-bar").getBoundingClientRect();
    const right = button?.width ? button.right : bar.right - GAP;
    const { availLeft, availTop, availWidth, availHeight } = main.screen;
    const within = (value, min, max) => Math.round(Math.max(min, Math.min(value, max)));
    win.moveTo(
      within(main.mozInnerScreenX + right - width, availLeft + GAP, availLeft + availWidth - width - GAP),
      within(main.mozInnerScreenY + bar.bottom + GAP, availTop, availTop + availHeight - height - GAP)
    );
  };

  // macOS keeps a child window over its parent and moves them together.
  const attach = (win, main) => {
    const { ctypes } = ChromeUtils.importESModule("resource://gre/modules/ctypes.sys.mjs");
    const objc = ctypes.open("/usr/lib/libobjc.A.dylib");
    try {
      const abi = ctypes.default_abi;
      const id = ctypes.voidptr_t;
      const selector = objc.declare("sel_registerName", abi, id, ctypes.char.ptr);
      const send = objc.declare("objc_msgSend", abi, ctypes.void_t, id, id, id, ctypes.long);
      const native = w =>
        id(ctypes.UInt64(w.docShell.treeOwner.QueryInterface(Ci.nsIBaseWindow).nativeHandle));
      const NSWindowAbove = 1;
      send(native(main), selector("addChildWindow:ordered:"), native(win), NSWindowAbove);
    } finally {
      objc.close();
    }
  };

  const makeMenu = win => {
    const main = mainWindow();
    const root = win.document.documentElement;

    // Firefox gives windows without tabs a title bar, and puts it back.
    const hideTitle = () => {
      if (!root.hasAttribute("customtitlebar")) {
        root.setAttribute("customtitlebar", "true");
      }
    };
    hideTitle();
    new win.MutationObserver(hideTitle).observe(root, { attributeFilter: ["customtitlebar"] });

    place(win, main);
    win.addEventListener("load", () => place(win, main), { once: true });
    // In case the add-on gives it another size.
    win.addEventListener("resize", () => {
      if (win.outerWidth !== SIZE.width || win.outerHeight !== SIZE.height) {
        place(win, main);
      }
    });
    win.addEventListener("keydown", event => {
      if (event.key === "Escape") {
        win.close();
      }
    }, true);

    const onStartup = started => {
      if (started !== win) {
        return;
      }
      Services.obs.removeObserver(onStartup, "browser-delayed-startup-finished");
      if (main && !main.closed) {
        attach(win, main);
      }
    };
    Services.obs.addObserver(onStartup, "browser-delayed-startup-finished");
  };

  Services.obs.addObserver(win => {
    win.addEventListener("DOMContentLoaded", () => {
      try {
        if (win.location.href !== "chrome://browser/content/browser.xhtml" || win.toolbar.visible) {
          return;
        }
        if (isOurs(firstURL(win.arguments?.[0]))) {
          makeMenu(win);
        }
      } catch (e) {
        Cu.reportError(e);
      }
    }, { once: true });
  }, "domwindowopened");
})();
