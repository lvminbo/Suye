#pragma once

inline constexpr char kFillAddress[] = R"JS(
(([origin, values]) => {
  if (window.top !== window || !window.isSecureContext || location.origin !== origin) return {filled: false};

  const fields = [...document.querySelectorAll('input[autocomplete],textarea[autocomplete],select[autocomplete]')];
  const candidates = fields.flatMap(field => {
    const token = field.autocomplete.trim().toLowerCase().split(/\s+/).at(-1);
    if (!Object.hasOwn(values, token) || !values[token] || field.value || !field.form ||
        field.matches(':disabled') || field.readOnly || field.closest('[hidden],[inert],[aria-hidden="true"]') ||
        !field.getClientRects().length || getComputedStyle(field).visibility !== 'visible' ||
        getComputedStyle(field).opacity === '0' ||
        (field instanceof HTMLInputElement && !['text', 'email', 'tel'].includes(field.type))) return [];
    return [{field, value: values[token]}];
  });
  const sameOrigin = url => {
    try { return new URL(url, document.URL).origin === origin; }
    catch { return false; }
  };
  const forms = [...new Set(candidates.map(({field}) => field.form))];
  const activeForm = document.activeElement?.form;
  const form = forms.includes(activeForm) ? activeForm : forms.length === 1 ? forms[0] : null;
  if (!form || !sameOrigin(form.action) || [...form.elements].some(control =>
      control.hasAttribute('formaction') && !sameOrigin(control.formAction))) return {filled: false};

  let filled = false;
  for (const {field, value} of candidates) {
    if (field.form !== form || field.value || !field.isConnected || !sameOrigin(form.action)) continue;
    const prototype = field instanceof HTMLInputElement ? HTMLInputElement.prototype :
      field instanceof HTMLTextAreaElement ? HTMLTextAreaElement.prototype : HTMLSelectElement.prototype;
    if (field instanceof HTMLSelectElement && ![...field.options].some(option => !option.disabled && option.value === value)) continue;
    Object.getOwnPropertyDescriptor(prototype, 'value').set.call(field, value);
    if (!field.value) continue;
    filled = true;
    field.dispatchEvent(new Event('input', {bubbles: true}));
    field.dispatchEvent(new Event('change', {bubbles: true}));
  }
  return {filled};
})
)JS";
