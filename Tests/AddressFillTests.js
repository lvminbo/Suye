const assert = require('node:assert/strict');
const fs = require('node:fs');
const vm = require('node:vm');

const script = fs.readFileSync(process.argv[2], 'utf8').match(/R"JS\(([\s\S]+)\)JS"/)[1];
const origin = 'https://example.test';
const values = {name: 'Fixture Person', email: 'person@example.test', 'address-line1': '12 Sample Road'};

function attempt({pageOrigin = origin, action = `${origin}/order`, insecure = false, frame = false,
                  override = false, ambiguous = false, focus = false} = {}) {
    class Input extends EventTarget {
        constructor(autocomplete, {value = '', visible = true} = {}) {
            super();
            this.type = 'text';
            this.autocomplete = autocomplete;
            this.value = value;
            this.visible = visible;
            this.isConnected = true;
        }
        get value() { return this.currentValue; }
        set value(value) { this.currentValue = value; }
        matches() { return false; }
        closest() { return null; }
        getClientRects() { return this.visible ? [{}] : []; }
        hasAttribute() { return false; }
    }
    const name = new Input('shipping name');
    const email = new Input('email', {value: 'already@example.test'});
    const hidden = new Input('address-line1', {visible: false});
    const untouched = new Input('address-line1');
    const inputs = [name, email, hidden];
    const form = {action, elements: inputs.slice()};
    for (const field of inputs) field.form = form;
    if (override) form.elements.push({hasAttribute: () => true, formAction: 'https://other.test/order'});
    if (ambiguous) {
        inputs.push(untouched);
        untouched.form = {action, elements: [untouched]};
    }
    const window = {isSecureContext: !insecure};
    window.top = frame ? {} : window;
    const document = { URL: pageOrigin, activeElement: focus ? name : null, querySelectorAll: () => inputs };
    const context = {window, document, location: {origin: pageOrigin}, URL, Event,
        HTMLInputElement: Input, HTMLTextAreaElement: class {}, HTMLSelectElement: class {}, data: [origin, values],
        getComputedStyle: () => ({visibility: 'visible', opacity: '1'})};
    const {filled} = vm.runInNewContext(script + '(data)', context);
    return {filled, name: name.value, email: email.value, hidden: hidden.value, other: untouched.value};
}

const expected = {filled: true, name: values.name, email: 'already@example.test', hidden: '', other: ''};
assert.deepEqual(attempt(), expected);
assert.deepEqual(attempt({ambiguous: true, focus: true}), expected);
for (const options of [{pageOrigin: 'https://example.test:8080'}, {insecure: true}, {frame: true},
                       {action: 'https://other.test/order'}, {override: true}, {ambiguous: true}]) {
    assert.deepEqual(attempt(options), {...expected, filled: false, name: ''});
}
console.log('PASS: address fill is explicit, preserves existing values and refuses ambiguous or cross-origin forms');
