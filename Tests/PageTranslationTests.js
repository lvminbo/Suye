const assert = require('node:assert/strict');
const fs = require('node:fs');
const vm = require('node:vm');

const header = fs.readFileSync(process.argv[2], 'utf8');
const expression = header.match(/R"JS\(([\s\S]+?)\)JS"/)[1];
const root = {lang: 'fr', matches: () => false};
const body = {parentElement: root, matches: () => false};
const section = {parentElement: body, matches: () => false};
const hidden = {parentElement: body, matches: () => false, display: 'none'};
const insideHidden = {parentElement: hidden, matches: () => false};
const edit = {parentElement: body, matches: selector => selector.includes('[contenteditable]')};
const node = (data, parentElement = section) => ({data, parentElement, isConnected: true});
const title = node('  Bonjour à tous  ');
const link = node('Lire la suite');
const edited = node('État initial');
const hiddenText = node('Invisible', insideHidden);
const editableText = node('Valeur personnelle', edit);
const numbers = node('123');
const nodes = [title, link, edited, hiddenText, editableText, numbers];
const document = {body, documentElement: root, createTreeWalker() {
  let index = 0;
  return {nextNode: () => nodes[index++]};
}};
const location = {protocol: 'https:', href: 'https://example.test/first'};
const events = [];
const context = vm.createContext({
  document, location, NodeFilter: {SHOW_TEXT: 4},
  getComputedStyle: element => ({display: element.display || 'block', visibility: 'visible'}),
  addEventListener: (name, handler) => events.push({name, handler})
});
const run = (operation, token, translations = []) => vm.runInContext(
  expression + '(' + JSON.stringify([operation, token, translations]) + ')', context);

assert.match(run('sample', '').sample, /Bonjour/);
assert.ok(!run('sample', '').sample.includes('Invisible'));
const captured = run('collect', 'one');
assert.deepEqual(Array.from(captured.strings), ['Bonjour à tous', 'Lire la suite', 'État initial']);
assert.equal(run('apply', 'stale', ['Hello', 'Read more', 'Initial state']), null);
location.href = 'https://example.test/replaced';
assert.equal(run('apply', 'one', ['Hello', 'Read more', 'Initial state']), null);
location.href = 'https://example.test/first';
edited.data = 'Mise à jour du site';
assert.equal(run('apply', 'one', ['Hello', '<b>Read more</b>', 'Initial state']).changed, 2);
assert.equal(title.data, '  Hello  ');
assert.equal(link.data, '<b>Read more</b>');
assert.equal(edited.data, 'Mise à jour du site');
assert.equal(editableText.data, 'Valeur personnelle');
link.data = 'Modified by the site';
run('restore', 'one');
assert.equal(title.data, '  Bonjour à tous  ');
assert.equal(link.data, 'Modified by the site');

run('collect', 'two');
run('apply', 'two', ['Hello', 'A link', 'A new status']);
assert.equal(events.length, 1);
assert.equal(events[0].name, 'pagehide');
events[0].handler();
assert.equal(title.data, '  Bonjour à tous  ');
assert.equal(edited.data, 'Mise à jour du site');
assert.equal(run('apply', 'two', ['Hello', 'A link', 'A new status']), null);
console.log('PASS: page translation preserves editable and hidden content, restores original nodes, and rejects stale replies');
