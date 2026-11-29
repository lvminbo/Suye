// No content scripts, remote resources, host access or network requests.
(() => {
  const send = value => window.suyeBookmarksReply(JSON.stringify(value));
  const api = chrome.bookmarks;
  let serial = Promise.resolve();
  const node = id => api.get(String(id)).then(rows => rows[0]);
  const children = id => api.getChildren(String(id));
  const writableRoot = async () => {
    const roots = (await api.getTree())[0].children || [];
    return (roots.find(row => row.folderType === 'other' && !row.unmodifiable && !row.syncing)
      || roots.find(row => !row.unmodifiable && !row.syncing))?.id;
  };
  // Journal identity is stored in a dedicated folder, so retrying a partially
  // completed import after a crash reuses nodes instead of duplicating them.
  async function importRows(request) {
    const root = await writableRoot();
    if (!root) throw new Error('No writable bookmark folder');
    let target = root;
    if (request.batchTitle) {
      let folder = (await children(root)).find(n => !n.url && n.title === request.batchTitle && !n.unmodifiable);
      if (!folder) folder = await api.create({parentId: root, title: request.batchTitle});
      target = folder.id;
    }
    const cache = new Map();
    async function rows(id) { if (!cache.has(id)) cache.set(id, await children(id)); return cache.get(id); }
    let added = 0;
    for (const entry of request.rows || []) {
      let parentId = target;
      const parts = Array.isArray(entry.path) ? entry.path : (entry.folder || '').split('/').filter(Boolean);
      for (const title of parts) {
        const list = await rows(parentId);
        let folder = list.find(n => !n.url && n.title === title && !n.unmodifiable);
        if (!folder) { folder = await api.create({parentId, title}); list.push(folder); }
        parentId = folder.id;
      }
      if (!entry.url) continue;
      if (!/^(https?|file):/i.test(entry.url)) throw new Error('Unsupported bookmark URL');
      const url = new URL(entry.url).href;
      const title = typeof entry.title === 'string' ? entry.title : url;
      const list = await rows(parentId);
      if (!list.some(n => n.url === url && n.title === title)) {
        list.push(await api.create({parentId, title, url})); added++;
      }
    }
    return {added};
  }
  let cookieWrite = Promise.resolve();
  async function perform(request) {
    switch (request.op) {
      case 'cookieExceptions': {
        if (!Array.isArray(request.origins) || request.origins.length > 200 || typeof request.sessionOnly !== 'boolean') {
          throw new Error('Invalid cookie configuration');
        }
        const patterns = [...new Set(request.origins.map(origin => {
          const site = new URL(origin);
          if (!['http:', 'https:'].includes(site.protocol) || site.origin !== origin || site.username || site.password) {
            throw new Error('Invalid cookie exception origin');
          }
          return site.protocol + '//' + site.hostname + ':' + (site.port || (site.protocol === 'https:' ? '443' : '80')) + '/*';
        }))];
        const pending = cookieWrite.then(async () => {
          await chrome.contentSettings.cookies.clear({scope:'regular'});
          for (const secondaryPattern of patterns) {
            await chrome.contentSettings.cookies.set({primaryPattern:'<all_urls>', secondaryPattern,
              setting: request.sessionOnly ? 'session_only' : 'allow', scope:'regular'});
          }
          return {applied:true};
        });
        cookieWrite = pending.catch(() => {});
        return pending;
      }
      case 'download': {
        const {downloadID: id, url, startMilliseconds, action} = request;
        if (!Number.isSafeInteger(id) || id < 1 || typeof url !== 'string' ||
            !Number.isSafeInteger(startMilliseconds) || startMilliseconds < 1 ||
            !['status', 'pause', 'resume', 'cancel'].includes(action)) throw new Error('Invalid download request');
        const find = async () => {
          const [item] = await chrome.downloads.search({id});
          if (item && !item.incognito && item.url === url && Date.parse(item.startTime) === startMilliseconds) return item;
        };
        let item = await find();
        if (!item) return {found:false};
        let applied = false;
        if (action === 'resume' && item.canResume) {
          await chrome.downloads.resume(id);
          applied = true;
        } else if (action === 'pause' && item.state === 'in_progress' && !item.paused) {
          await chrome.downloads.pause(id);
          applied = true;
        } else if (action === 'cancel' && item.state === 'in_progress') {
          await chrome.downloads.cancel(id);
          applied = true;
        }
        if (applied) item = await find() ?? item;
        const status = item.state === 'in_progress' ? (item.paused ? 'paused' : 'running')
          : item.error === 'USER_CANCELED' ? 'cancelled' : item.state === 'complete' ? 'complete' : 'failed';
        return {found:true, applied, item:{id, url, startMilliseconds, status, path:item.filename,
          received:item.bytesReceived, total:item.totalBytes, resumable:item.canResume}};
      }
      case 'clearBrowsingData': {
        // This privileged operation is reachable only through the pinned local IPC page.
        const allowed = new Set(['cookies', 'cache', 'cacheStorage', 'fileSystems', 'indexedDB', 'localStorage', 'serviceWorkers', 'history']);
        if (!Number.isFinite(request.since) || request.since < 0 || !Array.isArray(request.types) || !request.types.length || request.types.some(t => !allowed.has(t))) throw new Error('Invalid data removal request');
        const options = {since: request.since, originTypes: {unprotectedWeb: true, protectedWeb: false, extension: false}};
        if (request.origin !== undefined) {
          const origin = new URL(request.origin);
          if (!['https:', 'http:'].includes(origin.protocol) || origin.origin !== request.origin || request.types.includes('history')) throw new Error('Invalid removal origin');
          options.origins = [origin.origin];
        }
        await chrome.browsingData.remove(options, Object.fromEntries(request.types.map(t => [t, true])));
        return {cleared: request.types};
      }
      case 'syncTree': return await window.suyeBookmarkSync.snapshot();
      case 'syncApply': return await window.suyeBookmarkSync.apply(request);
      case 'tree': return await api.getTree();
      case 'children': return await children(request.parentId);
      case 'create': return await api.create(request.details);
      case 'update': return await api.update(String(request.nodeId), request.details);
      case 'move': return await api.move(String(request.nodeId), request.details);
      case 'remove': {
        const row = await node(request.nodeId);
        if (row.url) await api.remove(row.id); else await api.removeTree(row.id);
        return {};
      }
      case 'import': return await importRows(request);
      default: throw new Error('Unsupported bookmark operation');
    }
  }
  window.suyeBookmarksRequest = json => {
    const request = JSON.parse(json);
    serial = serial.then(async () => {
      try { send({id: request.id, result: await perform(request)}); }
      catch (error) { send({id: request.id, error: String(error.message || error)}); }
    });
  };
  for (const event of ['onCreated', 'onChanged', 'onMoved', 'onRemoved', 'onChildrenReordered', 'onImportEnded']) {
    api[event].addListener(() => send({event: 'changed'}));
  }
  send({event: 'ready'});
})();
