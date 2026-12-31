// macOS only: blurs the desktop behind Firefox's and Thunderbird's glass.
// Hyprland does it on Linux, but macOS leaves see-through windows sharp unless
// the app asks, so this autoconfig script (see modules/home/thunderbird.nix and
// modules/home/browsers/firefox-darwin.nix) makes the same window server call as kitty's background_blur, with its radius.
(() => {
  const RADIUS = @blurRadius@;

  const blur = win => {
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

        const nsWindow = id(ctypes.UInt64(
          win.docShell.treeOwner.QueryInterface(Ci.nsIBaseWindow).nativeHandle));
        // With Firefox's fully clear window background macOS cuts the blur with
        // a smaller corner than the window's, leaving a bright sliver there. A
        // practically invisible one (kitty does the same) makes them match.
        sendObject(nsWindow, selector("setBackgroundColor:"),
          makeColor(getClass("NSColor"), selector("colorWithWhite:alpha:"), 0, 0.001));
        const number = Number(send(nsWindow, selector("windowNumber")));
        setBlur(connection(), number, RADIUS);
      } finally {
        cg.close();
        objc.close();
      }
    } catch (e) {
      Cu.reportError(e);
    }
  };

  // Both apps announce their main windows like this, but not the one
  // Thunderbird writes messages in. That one isn't on screen yet when it loads,
  // and until its first frame macOS has no window to blur.
  Services.obs.addObserver(blur, "browser-delayed-startup-finished");
  Services.obs.addObserver(win => {
    win.addEventListener("load", () => {
      if (win.document.documentElement.id === "msgcomposeWindow") {
        win.requestAnimationFrame(() => blur(win));
      }
    }, { once: true });
  }, "chrome-document-global-created");
})();
