// Runs inside SharedJSContext, the hidden page that opens every Steam window, so
// it reaches them all. inject.mjs calls it with the stylesheet, the accent and the font.
((css, accent, font) => {
  if (window.__dotfiles) return window.__dotfiles(css);

  // ---- Colours and font: by value, not by class, so a Steam update doesn't undo them ----
  // Steam's blue-tinted greys become neutral and its blues the accent.
  const A = [1, 3, 5].map(i => parseInt(accent.slice(i, i + 2), 16));
  const map = (r, g, b) => {
    const max = Math.max(r, g, b), min = Math.min(r, g, b), d = max - min, l = (max + min) / 510;
    if (d < 4) return null;
    const h = ((max === r ? (g - b) / d : max === g ? (b - r) / d + 2 : (r - g) / d + 4) * 60 + 360) % 360;
    const s = d / (255 * (1 - Math.abs(2 * l - 1)) || 1);
    if (h < 190 || h > 245) return null;
    if (s > 0.5 && l > 0.25 && l < 0.8) return A;
    const v = Math.round(0.3 * r + 0.59 * g + 0.11 * b);
    return [v, v, Math.min(255, v + 2)];
  };
  const hex = c => c.map(v => v.toString(16).padStart(2, '0')).join('');
  const swap = text => text
    .replace(/#([0-9a-f]{8}|[0-9a-f]{6}|[0-9a-f]{3})\b/gi, (all, h) => {
      if (h.length === 3) h = [...h].map(c => c + c).join('');
      const c = map(...[0, 2, 4].map(i => parseInt(h.slice(i, i + 2), 16)));
      return c ? `#${hex(c)}${h.slice(6)}` : all;
    })
    .replace(/(rgba?\(\s*)(\d+)([ ,]+)(\d+)([ ,]+)(\d+)/g, (all, p, r, s1, g, s2, b) => {
      const c = map(+r, +g, +b);
      return c ? p + c[0] + s1 + c[1] + s2 + c[2] : all;
    })
    .replace(/"?Motiva Sans"?(?=\s*(,|$))/g, `${font}, "Motiva Sans"`);
  const coloured = /color|background|shadow|border|fill|stroke|outline|font-family|^--/;
  // The rules that change, as the text of a stylesheet to put after the original.
  const changes = list => {
    let out = '';
    for (const r of list) {
      if (r instanceof CSSKeyframesRule || r.constructor.name === 'CSSKeyframesRule') {
        const text = swap(r.cssText);
        if (text !== r.cssText) out += text;
        continue;
      }
      let own = '';
      if (r.selectorText) for (const p of r.style) {
        const v = r.style.getPropertyValue(p);
        // Steam's thin weights are hard to read on glass.
        const w = p === 'font-weight' && v < 400 ? '400' : coloured.test(p) ? swap(v) : v;
        if (w !== v) own += `${p}:${w}${r.style.getPropertyPriority(p) && '!important'};`;
      }
      const inner = r.cssRules?.length ? changes(r.cssRules) : '';
      if (r.selectorText) { if (own || inner) out += `${r.selectorText}{${own}${inner}}`; }
      else if (inner) out += `${r.cssText.slice(0, r.cssText.indexOf('{'))}{${inner}}`;
    }
    return out;
  };
  // Every window links the same files: each one is worked out once.
  const cache = new Map();

  // ---- Windows ----
  const windows = new Set();
  const style = (doc, text, id) => {
    const e = doc.createElement('style');
    e.textContent = text;
    if (id) e.id = id; else e.dataset.dotfiles = '';
    return e;
  };
  const recolour = doc => {
    for (const link of doc.querySelectorAll('link[rel=stylesheet]:not([data-dotfiles])')) {
      if (!link.sheet) continue;
      let text = cache.get(link.href);
      if (text === undefined) {
        try { text = changes(link.sheet.cssRules); } catch { continue; }
        cache.set(link.href, text);
      }
      link.dataset.dotfiles = '';
      if (text) link.after(style(doc, text));
    }
  };
  const dress = (w, glass) => {
    const doc = w.document;
    const apply = () => {
      // Steam writes the document after opening the window. The empty one before
      // it is in quirks mode: a stylesheet first used there ignores the case of
      // the classes, and Chromium reuses it for every window with the same text.
      if (doc.compatMode !== 'CSS1Compat' || !doc.getElementById('popup_target')) return;
      doc.documentElement.classList.toggle('glass', glass);
      if (!doc.getElementById('dotfiles')) doc.head.append(style(doc, css, 'dotfiles'));
      recolour(doc);
    };
    // Stylesheets are added later too, as they are needed.
    const watch = new MutationObserver(list => {
      if (!doc.getElementById('dotfiles') || list.some(m => m.target === doc.head)) apply();
      if (doc.getElementById('dotfiles')) {
        watch.disconnect();
        watch.observe(doc.head, { childList: true });
      }
    });
    watch.observe(doc, { childList: true, subtree: true });
    w.addEventListener('load', apply, true);
    doc.addEventListener('load', apply, true);
    apply();
    windows.add(w);
  };

  const RESIZABLE = 16, COMPOSITED = 256;
  const open = window.open;
  window.open = function (url, name, ...rest) {
    // Big Picture and the in-game overlay keep Steam's look.
    const ours = !/BPM|GamepadUI|Overlay/i.test(name ?? '');
    let glass = false;
    if (ours && typeof url === 'string') url = url.replace(/createflags=(\d+)/, (all, f) => {
      if (!(f & RESIZABLE)) return all;
      glass = true;
      // Without this flag X11 puts black behind a see-through page.
      return `createflags=${f | COMPOSITED}`;
    });
    const w = open.call(this, url, name, ...rest);
    try { if (w && ours) dress(w, glass); } catch (e) { console.error('dotfiles theme', e); }
    return w;
  };
  // A new stylesheet, without restarting Steam.
  window.__dotfiles = next => {
    css = next;
    for (const w of windows) {
      if (w.closed) { windows.delete(w); continue; }
      const e = w.document.getElementById('dotfiles');
      if (e) e.textContent = css;
    }
    return windows.size;
  };
})
