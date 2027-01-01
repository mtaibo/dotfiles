// macOS only: the windows Bitwarden opens (unlocking, passkeys, editing a login)
// as a menu under its key in the toolbar: no title bar, and tied to the browser
// window, so they move with it. On Linux Hyprland makes them a panel
// (modules/home/desktop/hyprland.nix). Esc closes them, like any menu.
// Those windows and its popup are glass (modules/home/browsers/firefox-theme.nix).
// It also leaves Apple's passkeys to macOS.
(() => {
  const BITWARDEN = "{446900e4-71c2-419f-a6a7-df9c091e268b}";
  const BUTTON = "_446900e4-71c2-419f-a6a7-df9c091e268b_-browser-action";
  // The passkey prompt has little in it: it gets this and then fits what it shows.
  const PASSKEY = { width: 360, height: 220 };
  const PANEL = { width: 380, height: 560 };
  const GAP = 6;
  const MARGIN = 14;

  const sizeFor = url => (url.includes("#/fido2") ? PASSKEY : PANEL);

  // Runs in the window's page. Bitwarden changes its address to the vault's
  // while it shows the passkey prompt, so it looks for the passkey prompt and says how tall it
  // is, with its menu if it is open, or 0 when it is showing something else.
  const measure = function () {
    let last;
    const look = () => {
      const doc = content.document;
      const prompt = doc.querySelector("app-fido2");
      let height = 0;
      if (prompt) {
        const scrolled = prompt.querySelector('[data-testid="popup-layout-scroll-region"]')?.scrollTop ?? 0;
        for (const element of prompt.querySelectorAll("*")) {
          if (!element.childElementCount && !element.closest("popup-footer")) {
            const box = element.getBoundingClientRect();
            height = Math.max(height, box.height && box.bottom + scrolled);
          }
        }
        height += prompt.querySelector("popup-footer")?.getBoundingClientRect().height ?? 0;
        const menu = doc.querySelector('.cdk-overlay-pane [role="menu"]');
        const button = prompt.querySelector('[aria-expanded="true"]');
        // It opens above its button when it fits there.
        if (menu && button) {
          const { top, bottom } = button.getBoundingClientRect();
          const room = menu.getBoundingClientRect().height;
          height = Math.max(height, top < room ? bottom + room : 0);
        }
      }
      height = Math.ceil(height);
      if (height !== last) {
        last = height;
        sendAsyncMessage("Bitwarden:Height", height);
      }
    };
    addEventListener("DOMContentLoaded", ({ target }) => {
      if (target !== content.document || !target.documentURI.startsWith("moz-extension:")) {
        return;
      }
      let waiting = false;
      new content.MutationObserver(() => {
        if (!waiting) {
          waiting = true;
          content.setTimeout(() => {
            waiting = false;
            look();
          }, 30);
        }
      }).observe(target, { childList: true, subtree: true, characterData: true, attributeFilter: ["aria-expanded", "class"] });
      look();
    });
  };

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
    // One window can go from unlocking to the passkey, or the other way round.
    win.messageManager.addMessageListener("Bitwarden:Height", ({ data: height }) => {
      size = height
        ? { width: PASSKEY.width, height: Math.min(Math.max(height + MARGIN, 120), PANEL.height) }
        : PANEL;
      place(win, main, size);
    });
    win.messageManager.loadFrameScript(`data:application/javascript,${encodeURIComponent(`(${measure})()`)}`, true);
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
        const url = firstURL(win.arguments?.[0]);
        if (isBitwarden(url)) {
          makeMenu(win, url);
        }
      } catch (e) {
        Cu.reportError(e);
      }
    }, { once: true });
  }, "domwindowopened");

  const { ExtensionParent } = ChromeUtils.importESModule("resource://gre/modules/ExtensionParent.sys.mjs");

  // Apple's own passkey lives in the Mac's keychain, but Bitwarden puts itself
  // in between and the sign-in fails ("Failed to verify your identity",
  // github.com/bitwarden/clients/issues/22136). Its passkey scripts stay out of
  // Apple's sites, so macOS answers; filling in passwords there still works.
  const APPLE = ["https://*.apple.com/*", "https://*.icloud.com/*"];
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
