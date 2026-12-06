#pragma once

// Reveal Chromium's active match without replacing the native find session.
static constexpr char kRevealFindMatch[] = R"JS((([x, y, width, height, query]) => {
  const match = new DOMRect(x, y, width, height);
  const scrollingRoot = document.scrollingElement;
  const scrollDelta = (start, end, near, far) =>
    start >= near && end <= far ? 0 : (start + end - near - far) / 2;
  const scroll = (target, rect, left, top, right, bottom) => {
    const dx = scrollDelta(rect.left, rect.right, left, right);
    const dy = scrollDelta(rect.top, rect.bottom, top, bottom);
    if (dx || dy) target.scrollBy({left: dx, top: dy, behavior: 'instant'});
  };

  // The native rectangle can belong to text clipped by an overflow container.
  // Locate that range so its own scrollers can be adjusted before the viewport.
  let range;
  if (document.body && query) {
    const pattern = new RegExp(query.replace(/[.*+?^${}()|[\]\\]/g, '\\$&'), 'giu');
    const walker = document.createTreeWalker(document.body, NodeFilter.SHOW_TEXT);
    const candidate = document.createRange();
    const deadline = performance.now() + 32;
    const tolerance = 3;
    for (let node = walker.nextNode(); node && performance.now() < deadline; node = walker.nextNode()) {
      const element = node.parentElement;
      if (!element || ['SCRIPT', 'STYLE', 'NOSCRIPT'].includes(element.tagName)) continue;
      for (const hit of node.data.matchAll(pattern)) {
        candidate.setStart(node, hit.index);
        candidate.setEnd(node, hit.index + hit[0].length);
        const rect = candidate.getBoundingClientRect();
        if (!rect.width || !rect.height || Math.abs(rect.left - x) > tolerance || Math.abs(rect.top - y) > tolerance) continue;
        if (getComputedStyle(element).visibility !== 'visible') continue;
        range = candidate;
        break;
      }
      if (range) break;
    }
  }
  if (range) {
    for (let element = range.startContainer.parentElement; element; element = element.parentElement) {
      if (element === scrollingRoot || (element.scrollWidth <= element.clientWidth && element.scrollHeight <= element.clientHeight)) continue;
      const style = getComputedStyle(element);
      const scrollable = overflow => ['auto', 'scroll', 'hidden', 'overlay'].includes(overflow);
      const box = element.getBoundingClientRect();
      const left = box.left + element.clientLeft;
      const top = box.top + element.clientTop;
      scroll(element, range.getBoundingClientRect(),
        scrollable(style.overflowX) ? left : -Infinity,
        scrollable(style.overflowY) ? top : -Infinity,
        scrollable(style.overflowX) ? left + element.clientWidth : Infinity,
        scrollable(style.overflowY) ? top + element.clientHeight : Infinity);
    }
  }
  scroll(window, range ? range.getBoundingClientRect() : match, 0, 58, innerWidth, innerHeight);
}) )JS";
