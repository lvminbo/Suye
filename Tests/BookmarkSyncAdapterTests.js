const assert = require('node:assert/strict');
const fs = require('node:fs');
const vm = require('node:vm');

const nodes = new Map([
  ['1', {id: '1', folderType: 'bookmarks-bar', entries: []}],
  ['2', {id: '2', folderType: 'other', entries: ['5', '9']}],
  ['5', {id: '5', parentId: '2', title: 'Folder', entries: ['6']}],
  ['6', {id: '6', parentId: '5', title: 'Old', url: 'https://example.org/'}],
  ['9', {id: '9', parentId: '2', title: 'Discard', url: 'https://deleted.example/'}],
  ['3', {id: '3', folderType: 'managed', unmodifiable: 'managed', entries: ['8']}],
  ['8', {id: '8', parentId: '3', title: 'Managed', url: 'https://managed.example/'}]
]);
const serialize = id => {
  const {entries, ...row} = nodes.get(id);
  if (entries) row.children = entries.map(serialize);
  return row;
};
let sequence = 20;
let interruptCreate = true;
const api = {
  async getTree() { return [{id: '0', children: ['1', '2', '3'].map(serialize)}]; },
  async get(id) { return [serialize(id)]; },
  async getChildren(id) { return nodes.get(id).entries.map(serialize); },
  async create(details) {
    const id = String(sequence++);
    const row = {id, ...details};
    if (!row.url) row.entries = [];
    nodes.set(id, row);
    nodes.get(row.parentId).entries.push(id);
    if (interruptCreate) { interruptCreate = false; throw new Error('Interrupted create'); }
    return serialize(id);
  },
  async update(id, details) { Object.assign(nodes.get(id), details); },
  async move(id, {parentId, index}) {
    const row = nodes.get(id);
    const source = nodes.get(row.parentId).entries;
    const destination = nodes.get(parentId).entries;
    const previous = source.indexOf(id);
    source.splice(previous, 1);
    if (source === destination && index > previous) --index;
    destination.splice(index ?? destination.length, 0, id);
    row.parentId = parentId;
  },
  async remove(id) {
    const row = nodes.get(id);
    assert.ok(!row.entries?.length, 'Only empty folders can be removed');
    const parent = nodes.get(row.parentId).entries;
    parent.splice(parent.indexOf(id), 1);
    nodes.delete(id);
  }
};
const memory = new Map();
const localStorage = {
  getItem(k) { return memory.get(k) ?? null; },
  setItem(k, v) { memory.set(k, v); },
  key(i) { return Array.from(memory.keys())[i]; },
  removeItem(k) { memory.delete(k); },
  get length() { return memory.size; }
};
const window = {localStorage, crypto: {randomUUID: require('node:crypto').randomUUID}};
const source = fs.readFileSync(process.argv[2] || 'Resources/BookmarkAdapter/bookmarkSync.js', 'utf8');
const reload = () => vm.runInNewContext(source, {window, chrome: {bookmarks: api}});
reload();

(async () => {
  const {identity, items} = await window.suyeBookmarkSync.snapshot();
  assert.ok(!items.some(row => row.id === '8'));
  const target = [
    {id: 'F', parent: '@other', title: 'Folder', order: 0},
    {id: 'L', parent: '@bookmarks-bar', title: 'Edited', url: 'https://example.org/', order: 1},
    {id: 'N', parent: '@bookmarks-bar', title: 'New empty folder', order: 0}
  ];
  const request = {operation: 'qa', identity, items: target, expected: items, bindings: {'5': 'F', '6': 'L', '9': 'D'}};
  nodes.get('6').title = 'Changed since capture';
  assert.equal((await window.suyeBookmarkSync.apply(request)).stale, true);
  assert.equal(nodes.get('6').title, 'Changed since capture');
  nodes.get('6').title = 'Old';
  await assert.rejects(window.suyeBookmarkSync.apply(request), /Interrupted create/);
  reload();
  const result = await window.suyeBookmarkSync.apply(request);
  assert.equal(result.bindings['6'], 'L');
  assert.equal(result.bindings['20'], 'N');
  assert.equal(nodes.get('6').title, 'Edited');
  assert.deepEqual(nodes.get('1').entries, ['20', '6']);
  assert.ok(!nodes.has('9'));
  assert.ok(nodes.has('8'));
  await window.suyeBookmarkSync.apply(request);
  memory.clear();
  assert.notEqual((await window.suyeBookmarkSync.snapshot()).identity, identity);
  assert.equal((await window.suyeBookmarkSync.apply(request)).stale, true);
  assert.equal(sequence, 21, 'Retry after create does not duplicate bookmarks');
  console.log('PASS: bookmark projection rejects stale local edits and resumes interrupted creates without duplicating or touching managed bookmarks');
})().catch(error => { console.error(error); process.exitCode = 1; });
