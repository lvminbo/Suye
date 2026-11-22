#pragma once

inline constexpr char kFillLogin[] = R"JS(
(([origin, username, password]) => {
  if (window.top !== window || !window.isSecureContext || window.location.origin !== origin ||
      /[\r\n]/.test(username) || /[\r\n]/.test(password)) {
    return 'unavailable';
  }

  const visible = input => !input.matches(':disabled') && !input.readOnly &&
    !input.closest('[hidden], [inert], [aria-hidden="true"]') &&
    input.getClientRects().length > 0 &&
    getComputedStyle(input).visibility === 'visible' &&
    getComputedStyle(input).opacity !== '0';
  const token = input => input.autocomplete.toLowerCase().split(/\s+/);
  const inputs = Array.from(document.querySelectorAll('input')).filter(visible);
  const passwordFields = inputs.filter(input => input.type === 'password');
  const marked = passwordFields.filter(input => token(input).includes('current-password'));
  // Registration and password-change forms can have several password fields.
  const candidates = marked.length ? marked : passwordFields;
  if (candidates.length !== 1) return 'unavailable';
  const field = candidates[0];
  if (field.value || token(field).includes('new-password')) return 'unavailable';

  const form = field.form;
  const sameOrigin = url => {
    try { return new URL(url, document.URL).origin === origin; }
    catch { return false; }
  };
  if (form && (!sameOrigin(form.action) ||
      Array.from(form.elements).some(control => control.hasAttribute('formaction') && !sameOrigin(control.formAction)))) {
    return 'unavailable';
  }
  // An unmarked password on a form-less sign-up page is ambiguous.
  if (!form && !marked.length) return 'unavailable';

  const text = inputs.filter(input => input.form === form && ['text', 'email', 'tel'].includes(input.type));
  const markedUsers = text.filter(input => token(input).includes('username'));
  const possibleUsers = markedUsers.length ? markedUsers : text.filter(input =>
    input.type === 'email' || /^(user(name)?|email|login|identifier)$/i.test(input.name || input.id));
  if (possibleUsers.length > 1) return 'unavailable';
  const user = possibleUsers[0];
  if (user && user.value && user.value !== username) return 'unavailable';
  if (form && !user && !marked.length && text.length > 1) return 'unavailable';

  const setValue = Object.getOwnPropertyDescriptor(HTMLInputElement.prototype, 'value').set;
  const fillUser = user && !user.value;
  if (fillUser) {
    setValue.call(user, username);
    if (user.value !== username) {
      setValue.call(user, '');
      return 'unavailable';
    }
  }
  setValue.call(field, password);
  if (field.value !== password) {
    setValue.call(field, '');
    if (fillUser) setValue.call(user, '');
    return 'unavailable';
  }
  if (fillUser) user.dispatchEvent(new Event('input', {bubbles: true}));
  field.dispatchEvent(new Event('input', {bubbles: true}));
  return 'filled';
})
)JS";
