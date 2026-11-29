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

  const cookieRules = [];
  context.chrome.contentSettings = {cookies: {
    async clear({scope}) { assert.equal(scope,'regular'); cookieRules.length = 0; },
    async set(rule) { cookieRules.push(rule); }
  }};
  const cookies = await request({op:'cookieExceptions',origins:['https://one.example','http://two.example:8080'],sessionOnly:true});
  assert.equal(cookies.result.applied,true);
  assert.deepEqual(cookieRules.map(rule => rule.secondaryPattern), ['https://one.example:443/*','http://two.example:8080/*']);
  assert.ok(cookieRules.every(rule => rule.primaryPattern === '<all_urls>' && rule.setting === 'session_only'));
  assert.ok((await request({op:'cookieExceptions',origins:['file:///tmp/test'],sessionOnly:false})).error);
  assert.equal(cookieRules.length,2);
  assert.equal((await request({op:'cookieExceptions',origins:[],sessionOnly:false})).result.applied,true);
  assert.equal(cookieRules.length,0);
  console.log('PASS: top-level cookie exceptions preserve scheme and port, session-only policy, and revocation');

  const item = {id:4, url:'https://download.example/file', startTime:'2026-11-28T01:00:00.312Z',
    incognito:false, state:'interrupted', canResume:true, filename:'/tmp/file', bytesReceived:1024, totalBytes:4096};
  const download = {op:'download', downloadID:item.id, url:item.url, startMilliseconds:Date.parse(item.startTime)};
  const acted = [];
  context.chrome.downloads = {
    async search({id}) { return id === item.id ? [item] : []; },
    async resume(id) { acted.push(['resume',id]); item.state='in_progress'; item.paused=false; },
    async pause(id) { acted.push(['pause',id]); item.paused=true; },
    async cancel(id) { acted.push(['cancel',id]); item.state='interrupted'; item.error='USER_CANCELED'; item.canResume=false; }
  };
  for (const wrong of [{downloadID:5}, {url:'https://other.example/file'}, {startMilliseconds:1000}]) {
    assert.equal((await request({...download, action:'resume', ...wrong})).result.found,false);
  }
  item.incognito = true;
  assert.equal((await request({...download, action:'resume'})).result.found,false);
  item.incognito = false;
  assert.ok((await request({...download, action:'delete'})).error);
  assert.deepEqual(acted,[]);
  const resumed = (await request({...download, action:'resume'})).result;
  assert.equal(resumed.applied,true);
  assert.equal(resumed.item.received,1024);
  assert.equal(resumed.item.status,'running');
  assert.equal((await request({...download, action:'pause'})).result.item.status,'paused');
  assert.equal((await request({...download, action:'cancel'})).result.item.status,'cancelled');
  assert.equal((await request({...download, action:'resume'})).result.applied,false);
  assert.deepEqual(acted,[['resume',4],['pause',4],['cancel',4]]);
  console.log('PASS: resumed downloads match the full saved identity, exclude private items, and honor Chromium resume capability');
})().catch(error=>{console.error(error);process.exitCode=1});
