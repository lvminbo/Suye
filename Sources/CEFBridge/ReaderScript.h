#pragma once

static constexpr char kReadArticle[] = R"JS((() => {
  const selectors = 'h2,h3,h4,p,blockquote,li,pre';
  const excluded = 'nav,aside,footer,form,dialog,[hidden],[inert],[aria-hidden="true"],[role="navigation"],[role="complementary"],script,style';
  const visible = element => !element.closest(excluded) && element.getClientRects().length > 0 &&
    getComputedStyle(element).visibility === 'visible';
  function read(root) {
    const blocks = [];
    let length = 0, prose = 0;
    for (const element of Array.from(root.querySelectorAll(selectors)).slice(0, 1500)) {
      if (!visible(element)) continue;
      const ancestor = element.parentElement?.closest(selectors);
      if (ancestor && root.contains(ancestor) && ancestor.matches('blockquote,li,pre')) continue;
      const text = (element.innerText || '').trim().slice(0, 8000);
      if (!text) continue;
      const tag = element.localName;
      if (tag === 'p' && text.length >= 20) prose += text.length;
      blocks.push({ tag, text });
      length += text.length;
      if (blocks.length >= 500 || length >= 140000) break;
    }
    return { blocks, prose };
  }
  const candidates = Array.from(document.querySelectorAll('article,main,[role="main"]')).slice(0, 24).filter(visible);
  if (!candidates.length) return null;
  let best = null;
  for (const root of candidates) {
    const content = read(root);
    const score = content.prose * (root.localName === 'article' ? 1.25 : 1);
    if (content.prose >= 110 && (!best || score > best.score)) best = { root, score, blocks: content.blocks };
  }
  if (!best) return null;
  const title = (best.root.querySelector('h1')?.innerText?.trim() || document.title).slice(0, 500);
  return { title, blocks: best.blocks };
})())JS";
