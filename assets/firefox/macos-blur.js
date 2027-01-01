// macOS only: blurs the desktop behind Firefox's and Thunderbird's glass.
// Hyprland does it on Linux, but macOS leaves see-through windows sharp unless
// the app asks, so this autoconfig script (see modules/home/thunderbird.nix and
// modules/home/browsers/firefox-darwin.nix) makes the same window server call as kitty's background_blur, with its radius.
(() => {
  const RADIUS = @blurRadius@;

  // `popup`, if given, is the panel of `win` to blur instead of the window, and
  // `corner` its radius.
  // Returns whether there was a window to blur.
  const blur = (win, popup, corner) => {
    try {
      const { ctypes } = ChromeUtils.importESModule("resource://gre/modules/ctypes.sys.mjs");
      const objc = ctypes.open("/usr/lib/libobjc.A.dylib");
      const cg = ctypes.open("/System/Library/Frameworks/CoreGraphics.framework/CoreGraphics");
      try {
        const abi = ctypes.default_abi;
        const id = ctypes.voidptr_t;
        const selector = objc.declare("sel_registerName", abi, id, ctypes.char.ptr);
        const send = objc.declare("objc_msgSend", abi, ctypes.long, id, id);
        const getClass = objc.declare("objc_getClass", abi, id, ctypes.char.ptr);
        const makeColor = objc.declare("objc_msgSend", abi, id, id, id, ctypes.double, ctypes.double);
        const sendObject = objc.declare("objc_msgSend", abi, ctypes.void_t, id, id, id);
        const connection = cg.declare("CGSMainConnectionID", abi, ctypes.int);
        const setBlur = cg.declare("CGSSetWindowBackgroundBlurRadius", abi,
          ctypes.int, ctypes.int, ctypes.int, ctypes.int);

        let nsWindow = id(ctypes.UInt64(
          win.docShell.treeOwner.QueryInterface(Ci.nsIBaseWindow).nativeHandle));
        if (popup) {
          // Firefox doesn't say which window a panel is in: it is the child of
          // the browser's, or of the menu it comes out of, with the same place
          // and size.
          const rectType = new ctypes.StructType("NSRect", ["x", "y", "width", "height"].map(n => ({ [n]: ctypes.double })));
          const getObject = objc.declare("objc_msgSend", abi, id, id, id);
          const getItem = objc.declare("objc_msgSend", abi, id, id, id, ctypes.long);
          const getRect = objc.declare("objc_msgSend", abi, rectType, id, id);
          const rect = popup.getOuterScreenRect();
          const find = parent => {
            const children = getObject(parent, selector("childWindows"));
            const count = children.isNull() ? 0 : Number(send(children, selector("count")));
            let found = null;
            for (let i = 0; i < count; i++) {
              const child = getItem(children, selector("objectAtIndex:"), i);
              const frame = getRect(child, selector("frame"));
              if (Math.abs(frame.x - rect.x) < 2 && Math.abs(frame.width - rect.width) < 2 && Math.abs(frame.height - rect.height) < 2) {
                found = child;
              }
              found = find(child) ?? found;
            }
            return found;
          };
          nsWindow = find(nsWindow);
          if (!nsWindow) {
            return false;
          }
        }
        // With Firefox's fully clear window background macOS cuts the blur with
        // a smaller corner than the window's, leaving a bright sliver there. A
        // practically invisible one (kitty does the same) makes them match.
        sendObject(nsWindow, selector("setBackgroundColor:"),
          makeColor(getClass("NSColor"), selector("colorWithWhite:alpha:"), 0, 0.001));
        // A panel's window is square, and so would be its blur.
        if (popup) {
          const responds = objc.declare("objc_msgSend", abi, ctypes.bool, id, id, id);
          const sendDouble = objc.declare("objc_msgSend", abi, ctypes.void_t, id, id, ctypes.double);
          const setCorner = selector("_setCornerRadius:");
          if (!responds(nsWindow, selector("respondsToSelector:"), setCorner)) {
            return true;
          }
          sendDouble(nsWindow, setCorner, corner);
        }
        const number = Number(send(nsWindow, selector("windowNumber")));
        setBlur(connection(), number, RADIUS);
        return true;
      } finally {
        cg.close();
        objc.close();
      }
    } catch (e) {
      Cu.reportError(e);
      return true;
    }
  };

  // Panels that userChrome.css marks as glass with --window-blur, which says how
  // round they are. The window
  // exists a few frames after the panel starts to show.
  const blurPanels = win => {
    win.addEventListener("popupshowing", ({ target }) => {
      const corner = ["panel", "menupopup"].includes(target.localName) &&
        parseFloat(win.getComputedStyle(target).getPropertyValue("--window-blur"));
      if (!corner) {
        return;
      }
      let tries = 60;
      const next = () => {
        if (["showing", "open"].includes(target.state) && !blur(win, target, corner) && tries-- > 0) {
          win.requestAnimationFrame(next);
        }
      };
      win.requestAnimationFrame(next);
    });
  };

  // Both apps announce their main windows like this, but not the one
  // Thunderbird writes messages in. That one isn't on screen yet when it loads,
  // and until its first frame macOS has no window to blur.
  Services.obs.addObserver(win => {
    blur(win);
    blurPanels(win);
  }, "browser-delayed-startup-finished");
  Services.obs.addObserver(win => {
    win.addEventListener("load", () => {
      if (win.document.documentElement.id === "msgcomposeWindow") {
        win.requestAnimationFrame(() => blur(win));
      }
    }, { once: true });
  }, "chrome-document-global-created");
})();
