#pragma once

inline constexpr char kApplySiteAppearance[] = R"JS(
(([origin, css]) => {
  if (location.origin !== origin) return;
  const key = Symbol.for('app.suye.siteAppearance');
  const previous = globalThis[key];
  const sheets = document.adoptedStyleSheets.filter(sheet => sheet !== previous);
  if (css) {
    const sheet = new CSSStyleSheet();
    sheet.replaceSync(css);
    sheets.push(sheet);
    globalThis[key] = sheet;
  } else {
    delete globalThis[key];
  }
  document.adoptedStyleSheets = sheets;
})
)JS";

inline constexpr char kPickSiteElement[] = R"JS(
(([origin]) => {
  if (location.origin !== origin || !document.documentElement) return null;
  const key = Symbol.for('app.suye.siteElementPick');
  if (typeof globalThis[key] === 'function') globalThis[key]();
  return new Promise(resolve => {
    const surface = document.createElement('div');
    surface.style.cssText = 'position:fixed;inset:0;z-index:2147483647;cursor:crosshair;';
    surface.setAttribute('aria-hidden', 'true');
    const outline = document.createElement('div');
    outline.style.cssText = 'position:fixed;pointer-events:none;z-index:2147483647;display:none;' +
      'box-sizing:border-box;outline:2px solid #768dfb;background:rgb(118 141 251 / 15%);';
    outline.setAttribute('aria-hidden', 'true');
    document.documentElement.append(surface, outline);
    const selector = target => {
      const parts = [];
      for (let node = target; node && node !== document.documentElement && node !== document.body; node = node.parentElement) {
        if (parts.length >= 24) return null;
        if (/^[A-Za-z_][A-Za-z0-9_-]{0,127}$/.test(node.id) && document.querySelectorAll('#' + node.id).length === 1) {
          parts.unshift('#' + node.id);
          return parts.join(' > ');
        }
        const tag = node.localName;
        if (!/^[a-z][a-z0-9-]{0,63}$/.test(tag)) return null;
        let index = 1;
        for (let sibling = node.previousElementSibling; sibling; sibling = sibling.previousElementSibling)
          if (sibling.localName === tag) index += 1;
        parts.unshift(tag + ':nth-of-type(' + index + ')');
      }
      // Anchor paths at the body so their first segment cannot match elsewhere.
      return parts.length && parts.length < 24 ? 'body:nth-of-type(1) > ' + parts.join(' > ') : null;
    };
    const targetAt = event => {
      // The transparent layer captures clicks even over embedded frames.
      surface.style.pointerEvents = 'none';
      const target = document.elementFromPoint(event.clientX, event.clientY);
      surface.style.pointerEvents = 'auto';
      return target && target !== document.body && target !== document.documentElement ? target : null;
    };
    const move = event => {
      const target = targetAt(event);
      if (!target) { outline.style.display = 'none'; return; }
      const rect = target.getBoundingClientRect();
      Object.assign(outline.style, { display: 'block', left: rect.left + 'px', top: rect.top + 'px',
        width: rect.width + 'px', height: rect.height + 'px' });
    };
    const stop = event => {
      event.preventDefault();
      event.stopImmediatePropagation();
    };
    const click = event => {
      stop(event);
      const target = targetAt(event);
      finish(target ? selector(target) : null);
    };
    const keyDown = event => { if (event.key === 'Escape') { stop(event); finish(null); } };
    const cancel = () => finish(null);
    const handlers = [['pointermove', move], ['pointerdown', stop], ['pointerup', stop],
      ['click', click], ['keydown', keyDown], ['contextmenu', stop], ['pagehide', cancel]];
    const finish = result => {
      clearTimeout(timer);
      for (const [event, handler] of handlers) removeEventListener(event, handler, true);
      surface.remove();
      outline.remove();
      if (globalThis[key] === cancel) delete globalThis[key];
      resolve(result);
    };
    const timer = setTimeout(cancel, 25000);
    globalThis[key] = cancel;
    for (const [event, handler] of handlers) addEventListener(event, handler, true);
  });
})
)JS";

inline constexpr char kCancelSiteElementPick[] =
    "if (typeof globalThis[Symbol.for('app.suye.siteElementPick')] === 'function') "
    "globalThis[Symbol.for('app.suye.siteElementPick')]();";
