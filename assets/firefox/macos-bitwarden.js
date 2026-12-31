// macOS only: the windows Bitwarden opens (unlocking, passkeys, editing a login)
// as a menu under its key in the toolbar: no title bar, and tied to the browser
// window, so they move with it. On Linux Hyprland makes them a panel
// (modules/home/desktop/hyprland.nix). Esc closes them, like any menu.
// It also leaves Apple's passkeys to macOS.
(() => {
  const BITWARDEN = "{446900e4-71c2-419f-a6a7-df9c091e268b}";
  const BUTTON = "_446900e4-71c2-419f-a6a7-df9c091e268b_-browser-action";
  // The passkey prompt has little in it.
  const PASSKEY = { width: 360, height: 320 };
  const PANEL = { width: 380, height: 560 };
  const GAP = 6;

  const sizeFor = url => (url.includes("#/fido2") ? PASSKEY : PANEL);

  const firstURL = arg => {
    if (arg instanceof Ci.nsIArray) {
      return arg.length ? arg.queryElementAt(0, Ci.nsISupportsString).data : "";
    }
    return arg instanceof Ci.nsISupportsString ? arg.data : String(arg ?? "");
  };

  const isBitwarden = url =>
    url.startsWith("moz-extension://") &&
    Cu.getGlobalForObject(Services).WebExtensionPolicy.getByHostname(url.split("/")[2])?.id === BITWARDEN;

  // The browser window it was asked from: the last one used with a toolbar.
  const mainWindow = () => {
    const { BrowserWindowTracker } = ChromeUtils.importESModule("resource:///modules/BrowserWindowTracker.sys.mjs");
    return BrowserWindowTracker.orderedWindows.find(win => win.toolbar.visible && !win.closed);
  };

  const place = (win, main, { width, height }) => {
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

  const makeMenu = (win, url) => {
    const main = mainWindow();
    const root = win.document.documentElement;
    let size = sizeFor(url);

    // Firefox gives windows without tabs a title bar, and puts it back.
    const hideTitle = () => {
      if (!root.hasAttribute("customtitlebar")) {
        root.setAttribute("customtitlebar", "true");
      }
    };
    hideTitle();
    new win.MutationObserver(hideTitle).observe(root, { attributeFilter: ["customtitlebar"] });

    place(win, main, size);
    win.addEventListener("load", () => place(win, main, size), { once: true });
    // Bitwarden puts a window that was already open back at its own size.
    win.addEventListener("resize", () => {
      if (win.outerWidth !== size.width || win.outerHeight !== size.height) {
        place(win, main, size);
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
      // One window can go from unlocking to the passkey, or the other way round.
      win.gBrowser.addTabsProgressListener({
        onLocationChange(browser, webProgress, request, location) {
          const next = sizeFor(location.spec);
          if (webProgress.isTopLevel && location.spec !== "about:blank" && next !== size) {
            size = next;
            place(win, main, size);
          }
        },
      });
    };
    Services.obs.addObserver(onStartup, "browser-delayed-startup-finished");
  };

  Services.obs.addObserver(win => {
    win.addEventListener("DOMContentLoaded", () => {
      try {
        if (win.location.href !== "chrome://browser/content/browser.xhtml" || win.toolbar.visible) {
          return;
        }
        const url = firstURL(win.arguments?.[0]);
        if (isBitwarden(url)) {
          makeMenu(win, url);
        }
      } catch (e) {
        Cu.reportError(e);
      }
    }, { once: true });
  }, "domwindowopened");

  // Apple's own passkey lives in the Mac's keychain, but Bitwarden puts itself
  // in between and the sign-in fails ("Failed to verify your identity",
  // github.com/bitwarden/clients/issues/22136). Its passkey scripts stay out of
  // Apple's sites, so macOS answers; filling in passwords there still works.
  const APPLE = ["https://*.apple.com/*", "https://*.icloud.com/*"];
  const { ExtensionParent } = ChromeUtils.importESModule("resource://gre/modules/ExtensionParent.sys.mjs");
  ExtensionParent.apiManager.on("startup", (event, extension) => {
    if (extension.id !== BITWARDEN) {
      return;
    }
    const scripts = extension.registeredContentScripts;
    const set = scripts.set;
    scripts.set = function (id, options) {
      if (options.jsPaths?.some(path => path.includes("/fido2-"))) {
        options.excludeMatches = [...(options.excludeMatches ?? []), ...APPLE];
      }
      return set.call(this, id, options);
    };
  });
})();
