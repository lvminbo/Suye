const assert = require('node:assert/strict');
const fs = require('node:fs');
const vm = require('node:vm');

function script(header, name) {
  const start = header.indexOf('R"JS(', header.indexOf(name + '[]'));
  const end = header.indexOf(')JS";', start);
  assert.ok(start >= 0 && end > start);
  return header.slice(start + 5, end);
}

async function main() {
  const source = fs.readFileSync(process.argv[2], 'utf8');
  const apply = script(source, 'kApplySiteAppearance');
  const pick = script(source, 'kPickSiteElement');
  const origin = 'https://example.test';
  const events = new Map();
  const overlays = new Set();
  const siteSheet = {};
  const root = { append: (...elements) => elements.forEach(element => overlays.add(element)) };
  const body = { parentElement: root };
  const target = {
    id: '', localName: 'span', parentElement: body, previousElementSibling: { localName: 'span' },
    getBoundingClientRect: () => ({ left: 20, top: 15, width: 90, height: 20 }),
  };
  const document = {
    adoptedStyleSheets: [siteSheet], documentElement: root, body,
    createElement() {
      return { style: {}, setAttribute() {}, remove() { overlays.delete(this); } };
    },
    elementFromPoint: () => target,
    querySelectorAll: () => [],
  };
  const context = vm.createContext({
    document, location: { origin }, setTimeout, clearTimeout,
    CSSStyleSheet: class { replaceSync(css) { this.css = css; } },
    addEventListener: (name, listener) => events.set(name, listener),
    removeEventListener: (name) => events.delete(name),
  });
  const run = (expression, args) => vm.runInContext(expression + '(' + JSON.stringify(args) + ')', context);
  run(apply, ['https://other.test', 'body { display: none }']);
  assert.equal(document.adoptedStyleSheets.length, 1);
  run(apply, [origin, 'body { color: #ffffff }']);
  run(apply, [origin, 'body { color: #eeeeee }']);
  assert.equal(document.adoptedStyleSheets.length, 2);
  assert.equal(document.adoptedStyleSheets[1].css, 'body { color: #eeeeee }');
  run(apply, [origin, '']);
  assert.equal(document.adoptedStyleSheets.length, 1);
  assert.equal(document.adoptedStyleSheets[0], siteSheet);
  assert.equal(run(pick, ['http://example.test']), null);
  const picked = run(pick, [origin]);
  assert.equal(overlays.size, 2);
  const pointer = { prevented: false, preventDefault() { this.prevented = true; }, stopImmediatePropagation() {} };
  events.get('pointermove')(pointer);
  events.get('click')(pointer);
  assert.equal(pointer.prevented, true);
  assert.equal(await picked, 'body:nth-of-type(1) > span:nth-of-type(2)');
  assert.equal(overlays.size, 0);
  const cancelled = run(pick, [origin]);
  events.get('keydown')({ ...pointer, key: 'Escape' });
  assert.equal(await cancelled, null);
  assert.equal(overlays.size, 0);
  assert.equal(events.size, 0);
  console.log('PASS: site-scoped CSS replacement, picker selection, click suppression and cancellation');
}

main().catch(error => { console.error(error); process.exitCode = 1; });
