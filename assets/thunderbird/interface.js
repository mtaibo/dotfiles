// What userChrome.css can't do by itself. Autoconfig script, loaded from
// mozilla.cfg (see modules/home/thunderbird.nix).
(() => {
  // Wide messages are made smaller to fit, down to this; past it they scroll.
  const MIN_ZOOM = 0.6;

  // Messages, read or being written, on the window's glass: a <browser> paints
  // an opaque background behind its page unless it has this attribute
  // (assets/thunderbird/userContent.css makes the messages see-through).
  const showGlass = browser => browser.setAttribute("transparent", "true");

  const fitMessages = (win, browser) => {
    const fit = () => {
      const page = browser.contentDocument?.documentElement;
      if (!page || !/^(imap|mailbox|ews|file)/.test(browser.currentURI?.scheme ?? "")) {
        return;
      }
      // The zoom gets rounded, which can leave a few pixels to scroll: it is
      // measured again until the message fits.
      let zoom = 1;
      for (let tries = 0; tries < 6; tries++) {
        browser.fullZoom = zoom;
        const ratio = page.clientWidth / page.scrollWidth;
        if (!(ratio > 0 && ratio < 1) || zoom === MIN_ZOOM) {
          break;
        }
        zoom = Math.max(MIN_ZOOM, Math.min(zoom * ratio, zoom - 0.005));
      }
    };
    // Capturing: the load of the message, and of each of its images.
    browser.addEventListener("load", fit, true);
    let width = 0;
    new win.ResizeObserver(([entry]) => {
      if (entry.contentRect.width !== width) {
        width = entry.contentRect.width;
        fit();
      }
    }).observe(browser);
  };

  // With a single tab, the search and the menu go at the top of the folders
  // instead of in a bar of their own. They belong to different documents, so
  // both get told, and the window learns how wide the folders are.
  const followSidebar = win => {
    const root = win.document.documentElement;
    const tabmail = win.document.getElementById("tabmail");
    const watched = new WeakSet();
    const update = () => {
      const pane = tabmail.currentAbout3Pane;
      const folders = pane?.document.getElementById("folderPane");
      if (folders && !watched.has(folders)) {
        watched.add(folders);
        new pane.ResizeObserver(update).observe(folders);
      }
      const width = folders?.getBoundingClientRect().width ?? 0;
      const joined = width > 0 && tabmail.tabInfo.length === 1;
      root.style.setProperty("--sidebar-width", `${width}px`);
      root.toggleAttribute("sidebar-search", joined);
      pane?.document.documentElement.toggleAttribute("sidebar-search", joined);
    };
    for (const type of ["TabOpen", "TabClose", "TabSelect"]) {
      tabmail.tabContainer.addEventListener(type, () => win.setTimeout(update));
    }
    // The folders load in a document of their own.
    const wait = win.setInterval(() => {
      if (tabmail.currentAbout3Pane?.document.getElementById("folderPane")) {
        win.clearInterval(wait);
        update();
      }
    }, 50);
  };

  // The window to write in opens smaller than Thunderbird makes it, until it is
  // resized by hand: from then on it remembers its size.
  const COMPOSE_SIZE = { width: 720, height: 560 };
  const sizeCompose = win => {
    const root = win.document.documentElement;
    for (const [side, value] of Object.entries(COMPOSE_SIZE)) {
      if (!Services.xulStore.hasValue(win.location.href, root.id, side)) {
        root.setAttribute(side, value);
      }
    }
  };

  // The summary of several messages writes "Name <address>" and, when it finds
  // no text in a message, only dots: the name is enough, and no dots.
  const tidySummary = (win, list) => {
    const tidy = () => {
      for (const author of list.querySelectorAll(".author")) {
        const name = author.textContent.match(/^\s*"?(.*?)"?\s*<[^<>]*>\s*$/)?.[1];
        if (name) {
          author.textContent = name;
        }
      }
      for (const snippet of list.querySelectorAll(".snippet")) {
        if (/^[\s.\u2026]+$/.test(snippet.textContent)) {
          snippet.textContent = "";
        }
      }
    };
    new win.MutationObserver(tidy).observe(list, { childList: true, subtree: true, characterData: true });
  };

  Services.obs.addObserver(win => {
    win.addEventListener("DOMContentLoaded", () => {
      try {
        const doc = win.document;
        const message = doc.getElementById("messagepane");
        const editor = doc.getElementById("messageEditor");
        if (message) {
          showGlass(message);
          fitMessages(win, message);
        }
        const summary = doc.getElementById("multiMessageBrowser");
        const summaryList = doc.getElementById("messageList");
        if (summary) {
          showGlass(summary);
        }
        if (summaryList) {
          tidySummary(win, summaryList);
        }
        if (editor) {
          showGlass(editor);
          sizeCompose(win);
        }
        if (doc.getElementById("messengerBody")) {
          win.addEventListener("load", () => followSidebar(win), { once: true });
        }
      } catch (e) {
        Cu.reportError(e);
      }
    }, { once: true });
  }, "chrome-document-global-created");
})();
