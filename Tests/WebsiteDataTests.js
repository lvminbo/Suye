// Exercise the actual privileged adapter with a fake Chrome API; no profile is opened.
const assert = require('node:assert/strict');
const vm = require('node:vm');
const fs = require('node:fs');
const replies = [], removals = [];
const bookmarks = {};
for (const event of ['onCreated', 'onChanged', 'onMoved', 'onRemoved', 'onChildrenReordered', 'onImportEnded']) bookmarks[event] = {addListener() {}};
const context = {chrome: {bookmarks, browsingData: {async remove(options, types) { removals.push({options, types}); }}}, URL,
  window: {suyeBookmarksReply(json) { replies.push(JSON.parse(json)); }}};
vm.createContext(context); vm.runInContext(fs.readFileSync(process.argv[2] || 'Resources/BookmarkAdapter/bridge.js', 'utf8'), context);
async function request(payload) {
  const id = String(replies.length); context.window.suyeBookmarksRequest(JSON.stringify({...payload, id}));
  for (let i=0; i<50; i++) { await new Promise(resolve => setImmediate(resolve)); const reply=replies.find(r=>r.id===id); if(reply) return reply; }
  throw new Error('No adapter reply');
}
(async () => {
  assert.equal((await request({op:'clearBrowsingData',since:1000,types:['cookies','cache','localStorage','indexedDB','serviceWorkers','cacheStorage']})).error, undefined);
  assert.equal(removals[0].options.since,1000);
  assert.equal(removals[0].options.originTypes.extension,false);
  assert.equal(removals[0].options.originTypes.protectedWeb,false);
  assert.equal((await request({op:'clearBrowsingData',since:0,origin:'https://site.example:8443',types:['cookies','localStorage']})).error,undefined);
  assert.deepEqual(Array.from(removals[1].options.origins),['https://site.example:8443']);
  for (const payload of [
    {since:-1,types:['cookies']}, {since:null,types:['cookies']}, {since:0,types:['passwords']}, {since:0,types:[]},
    {since:0,origin:'file:///tmp/test',types:['cookies']}, {since:0,origin:'https://site.example/path',types:['cookies']},
    {since:0,origin:'https://site.example',types:['history']}, {since:0,origin:'https://user:pass@site.example',types:['cookies']}
  ]) assert.ok((await request({op:'clearBrowsingData',...payload})).error);
  assert.equal(removals.length,2,'Malformed or broader requests must never reach Chrome');
  context.chrome.browsingData.remove=async()=>{throw new Error('Synthetic deletion failure')};
  assert.match((await request({op:'clearBrowsingData',since:0,types:['cache']})).error,/Synthetic deletion failure/);
  console.log('PASS: scoped data removal, time boundaries, extension isolation, unsupported types/origins and real failure propagation');
})().catch(error=>{console.error(error);process.exitCode=1});
