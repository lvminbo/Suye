chrome.runtime.onInstalled.addListener(() => chrome.storage.local.set({ installed: true }));
chrome.runtime.onMessage.addListener((message, sender, respond) => {
  if (message.type !== 'Suye.CheckRuntime' || !sender.tab) return;
  (async () => {
    try {
      await chrome.storage.local.set({ suyeCheck: message.token });
      const stored = await chrome.storage.local.get('suyeCheck');
      const results = await chrome.scripting.executeScript({
        target: { tabId: sender.tab.id },
        func: () => {
          const status = document.getElementById('extension-status');
          if (status) status.textContent = 'Chrome extension scripting API: PASS';
          return Boolean(status);
        }
      });
      respond({ storage: stored.suyeCheck === message.token, scripting: results[0]?.result === true });
    } catch (error) { respond({ error: String(error) }); }
  })();
  return true;
});
