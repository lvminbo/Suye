const assert = require('node:assert/strict');
const fs = require('node:fs');
const vm = require('node:vm');

const script = fs.readFileSync(process.argv[2], 'utf8').match(/R"JS\(([\s\S]+)\)JS"/)[1];
const origin = 'https://example.test';
const login = [origin, 'name@example.test', 'p",word'];

function attempt(options = {}) {
    class Input extends EventTarget {
        constructor(type, autocomplete, value) {
            super();
            this.type = type;
            this.autocomplete = autocomplete;
            this.value = value;
        }
        matches() { return false; }
        closest() { return null; }
        getClientRects() { return options.hidden && this.type === 'password' ? [] : [{}]; }
        hasAttribute() { return false; }
        get value() { return this.text; }
        set value(value) { this.text = value; }
    }
    const username = new Input('email', 'username', options.username ?? '');
    const password = new Input('password', options.kind ?? 'current-password', options.password ?? '');
    const inputs = [username, password];
    if (options.secondPassword) inputs.push(new Input('password', ''));
    const form = {action: options.action ?? origin + '/sign-in', elements: inputs};
    for (const input of inputs) input.form = form;
    if (options.override) {
        form.elements = [...inputs, { hasAttribute: k => k === 'formaction', formAction: options.override }];
    }
    const window = { location: {origin: options.origin ?? origin}, isSecureContext: !options.insecure };
    window.top = options.frame ? {} : window;
    const document = { URL: window.location.origin + '/', querySelectorAll: () => inputs };
    const context = { window, document, HTMLInputElement: Input, Event, URL, login: options.login ?? login,
        getComputedStyle: () => ({ visibility: 'visible', opacity: '1' }) };
    const events = [];
    for (const field of inputs) field.addEventListener('input', () => events.push(field.type));
    const result = vm.runInNewContext(script + '(login)', context);
    return { result, username: username.value, password: password.value, events };
}

assert.deepEqual(attempt(), { result: 'filled', username: login[1], password: login[2], events: ['email', 'password'] });
assert.equal(attempt({ username: login[1] }).result, 'filled');
assert.equal(attempt({ password: 'already typed' }).password, 'already typed');
for (const options of [
    { frame: true }, { insecure: true }, { origin: 'https://sub.example.test' },
    { origin: 'https://example.test:8443' }, { action: 'https://elsewhere.test/send' },
    { override: 'https://elsewhere.test/send' }, { username: 'different@example.test' },
    { hidden: true }, { kind: 'new-password' }, { kind: '', secondPassword: true },
    { login: [origin, login[1], 'before\nafter'] }
]) {
    assert.equal(attempt(options).result, 'unavailable');
    assert.equal(attempt(options).password, '');
    assert.equal(attempt(options).events.length, 0);
}
console.log('PASS: explicit login fill, exact HTTPS origin, safe form action and no autofill for hidden, new or populated fields');
