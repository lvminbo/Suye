// This adapter is only loaded in the pinned local browser-services page.
(() => {
  const api = chrome.bookmarks;
  const rootTypes = new Set(['bookmarks-bar', 'other', 'mobile']);
  const receiptKey = 'suye.bookmarkSync.receipt';
  const identityKey = 'suye.bookmarkSync.library';
  const stagedPrefix = 'suye.bookmarkSync.created.';
  const storage = window.localStorage;

  async function snapshot() {
    const [root] = await api.getTree();
    let identity = storage.getItem(identityKey);
    if (!identity) {
      identity = window.crypto.randomUUID();
      storage.setItem(identityKey, identity);
    }
    const roots = {};
    const items = [];
    function visit(children, parent, depth = 0) {
      if (depth > 128) throw new Error('Bookmark folder nesting exceeds the sync limit');
      const editable = (children ?? []).filter(row => !row.unmodifiable && !row.folderType);
      editable.forEach((row, order) => {
        items.push({id: row.id, parent, title: row.title, url: row.url ?? null, order});
        visit(row.children, row.id, depth + 1);
      });
    }
    for (const row of root.children ?? []) {
      if (!rootTypes.has(row.folderType) || row.unmodifiable || row.syncing) continue;
      const key = '@' + row.folderType;
      roots[key] = row.id;
      visit(row.children, key);
    }
    if (!roots['@other']) throw new Error('No writable local bookmark root');
    return {identity, roots, items};
  }

  function sameSnapshot(current, expected) {
    return current.length === expected.length && current.every((item, i) => {
      const other = expected[i];
      return item.id === other.id && item.parent === other.parent && item.title === other.title &&
        item.url === (other.url ?? null) && item.order === other.order;
    });
  }

  async function apply(request) {
    const {identity, items, roots} = await snapshot();
    if (request.identity !== identity) return {stale: true};
    let receipt = JSON.parse(storage.getItem(receiptKey) ?? 'null');
    const saveReceipt = () => storage.setItem(receiptKey, JSON.stringify(receipt));
    if (receipt?.id !== request.operation) {
      if (!sameSnapshot(items, request.expected)) return {stale: true};
      for (let i = storage.length - 1; i >= 0; --i) {
        const key = storage.key(i);
        if (key?.startsWith(stagedPrefix)) storage.removeItem(key);
      }
      receipt = {id: request.operation, creating: null, done: false};
      saveReceipt();
    }
    const createdKey = id => stagedPrefix + request.operation + '.' + id;
    const live = new Map(items.map(row => [row.id, row]));
    const target = new Map(request.items.map(row => [row.id, row]));
    const actualIDs = new Map(Object.entries(roots));
    const claimed = new Set();
    for (const [local, synced] of Object.entries(request.bindings)) {
      if (live.has(local)) {
        actualIDs.set(synced, local);
        claimed.add(local);
      }
    }
    for (const row of request.items) {
      const local = storage.getItem(createdKey(row.id));
      if (local && live.has(local) && !claimed.has(local)) {
        actualIDs.set(row.id, local);
        claimed.add(local);
      }
    }
    const matching = (row, child) => row.title === child.title && (row.url ?? null) === (child.url ?? null);
    if (receipt.creating) {
      const {key, parent, before} = receipt.creating;
      const row = target.get(key);
      const known = new Set(before);
      const adopted = row && (await api.getChildren(parent)).find(child => !known.has(child.id) &&
        !claimed.has(child.id) && matching(row, child));
      if (adopted) {
        actualIDs.set(key, adopted.id);
        claimed.add(adopted.id);
        storage.setItem(createdKey(key), adopted.id);
      }
      receipt.creating = null;
      saveReceipt();
    }
    const result = () => ({bindings: Object.fromEntries(Array.from(actualIDs)
      .filter(([key]) => target.has(key)).map(([key, local]) => [local, key]))});
    if (receipt.done) return result();

    const groups = new Map();
    for (const row of request.items) {
      const parent = row.parent.startsWith('@') && !roots[row.parent] ? '@other' : row.parent;
      if (!groups.has(parent)) groups.set(parent, []);
      groups.get(parent).push(row);
    }
    for (const rows of groups.values()) rows.sort((a, b) => a.order - b.order);
    const stage = roots['@other'];
    // Temporarily detach changed branches to make opposite parent/child
    // moves safe even when both relationships reverse in the same merge.
    for (const row of request.items) {
      const id = actualIDs.get(row.id);
      const current = live.get(id);
      if (!current) continue;
      const targetParent = actualIDs.get(row.parent) ?? (row.parent.startsWith('@') ? stage : undefined);
      const currentParent = roots[current.parent] ?? current.parent;
      if (currentParent !== targetParent && currentParent !== stage) await api.move(id, {parentId: stage});
    }
    async function ensure(parentKey, parentID) {
      for (const row of groups.get(parentKey) ?? []) {
        let id = actualIDs.get(row.id);
        if (!id) {
          const before = (await api.getChildren(parentID)).filter(child => matching(row, child)).map(child => child.id);
          receipt.creating = {key: row.id, parent: parentID, before};
          saveReceipt();
          const details = {parentId: parentID, title: row.title};
          if (row.url != null) details.url = row.url;
          const made = await api.create(details);
          id = made.id;
          actualIDs.set(row.id, id);
          storage.setItem(createdKey(row.id), id);
          receipt.creating = null;
          saveReceipt();
        } else {
          const [current] = await api.get(id);
          const details = {};
          if (current.title !== row.title) details.title = row.title;
          if (row.url != null && current.url !== row.url) details.url = row.url;
          if (Object.keys(details).length) await api.update(id, details);
          if (current.parentId !== parentID) await api.move(id, {parentId: parentID});
        }
        if (row.url == null) await ensure(row.id, id);
      }
    }
    for (const [key, id] of Object.entries(roots)) await ensure(key, id);
    // Remove folders only after their surviving children have moved. A
    // bookmark outside the captured set can never be deleted recursively.
    for (const row of items.slice().reverse()) {
      const key = request.bindings[row.id];
      if (key && !target.has(key)) {
        if (row.url != null || (await api.getChildren(row.id)).length === 0) await api.remove(row.id);
      }
    }
    for (const [parent, rows] of groups) {
      const parentID = actualIDs.get(parent);
      const children = (await api.getChildren(parentID)).map(child => child.id);
      for (const [position, row] of rows.entries()) {
        const id = actualIDs.get(row.id);
        const index = children.indexOf(id, position);
        if (index > position) {
          await api.move(id, {parentId: parentID, index: position});
          children.splice(position, 0, children.splice(index, 1)[0]);
        }
      }
    }
    receipt.done = true;
    saveReceipt();
    return result();
  }

  window.suyeBookmarkSync = {snapshot, apply};
})();
