const assert = require('node:assert/strict');
const fs = require('node:fs');
const vm = require('node:vm');

const header = fs.readFileSync(process.argv[2], 'utf8');
const script = header.match(/R"JS\(([\s\S]+?)\)JS"/)[1];
function DOMRect(left, top, width, height) {
  return {left, top, width, height, right: left + width, bottom: top + height};
}

let pageOffset = 0;
let panelOffset = 0;
const root = {};
const panel = {
  parentElement: root, clientLeft: 2, clientTop: 2, clientWidth: 300, clientHeight: 200,
  scrollWidth: 300, scrollHeight: 2000, overflowX: 'visible', overflowY: 'auto',
  getBoundingClientRect: () => new DOMRect(40, 80 - pageOffset, 304, 204),
  scrollBy: ({left, top, behavior}) => {
    assert.equal(left, 0);
    assert.equal(behavior, 'instant');
    panelOffset += top;
  },
};
const first = {data: 'a.b', parentElement: panel, top: 110};
const second = {data: 'A.B', parentElement: panel, top: 920};
const document = {
  body: root, scrollingElement: root,
  createTreeWalker() {
    const nodes = [first, second].values();
    return {nextNode: () => nodes.next().value};
  },
  createRange() {
    return {
      setStart(node, offset) { assert.equal(offset, 0); this.startContainer = node; },
      setEnd(node, offset) { assert.equal(offset, 3); assert.equal(node, this.startContainer); },
      getBoundingClientRect() { return new DOMRect(52, this.startContainer.top - pageOffset - panelOffset, 18, 12); },
    };
  },
};
const context = vm.createContext({document, DOMRect, NodeFilter: {SHOW_TEXT: 4},
  performance: {now: () => 0}, innerWidth: 800, innerHeight: 600,
  getComputedStyle: element => ({visibility: 'visible', overflowX: element.overflowX, overflowY: element.overflowY}),
  window: {scrollBy: ({top}) => { pageOffset += top; }},
});
const reveal = vm.runInContext(script, context);
reveal([52, 920, 18, 12, 'a.b']);
assert.equal(panelOffset, 744);
assert.equal(pageOffset, 0);
reveal([52, 176, 18, 12, 'a.b']);
assert.equal(panelOffset, 744);
assert.equal(pageOffset, 0);
reveal([50, 1200, 30, 12, 'outside']);
assert.equal(pageOffset, 877);
assert.equal(panelOffset, 744);
console.log('PASS: reveal the active repeated find result in its scroll container and fall back to viewport scrolling');
