const status = document.getElementById('extension-status');
if (status) {
  status.textContent = 'Chrome extension content script: PASS';
  chrome.runtime.sendMessage({ type: 'Suye.CheckRuntime', token: 'suye-local-check' }, result => {
    const passed = !chrome.runtime.lastError && result?.storage && result?.scripting;
    status.textContent = passed ? 'Content script + service worker + storage + scripting: PASS' : 'Extension runtime: FAIL';
    fetch('/__suye-extension-check?result=' + (passed ? 'PASS' : 'FAIL')).catch(() => {});
  });
}
