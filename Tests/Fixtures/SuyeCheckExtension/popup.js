chrome.storage.local.get('installed').then(value => {
  document.getElementById('storage').textContent = value.installed ? 'Service worker + chrome.storage: PASS' : 'Storage available; install event pending';
});
document.getElementById('mark').addEventListener('click', async () => {
  try {
    const [tab] = await chrome.tabs.query({active: true, currentWindow: true});
    await chrome.scripting.executeScript({target: {tabId: tab.id}, func: () => {
      const el = document.getElementById('extension-status');
      if (el) el.textContent = 'Chrome extension scripting API: PASS';
    }});
    document.getElementById('result').textContent = 'chrome.scripting: PASS';
  } catch (error) { document.getElementById('result').textContent = error.message; }
});
