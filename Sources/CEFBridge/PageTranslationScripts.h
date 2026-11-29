#pragma once

// The caller runs this in a named DevTools isolated world. Keep the snapshot
// and node references in that document, separate from the website's scripts.
static const char kPageTranslation[] = R"JS(
(([operation, token, translations]) => {
    if (!document.body || !/^https?:$/.test(location.protocol)) return null;
    const key = "__suyePageTranslation";
    const previous = globalThis[key];
    const restore = snapshot => {
        for (const entry of snapshot.entries) {
            if (entry.translated !== undefined && entry.node.isConnected && entry.node.data === entry.translated) {
                entry.node.data = entry.original;
            }
        }
        globalThis[key] = undefined;
    };

    if (operation === "restore") {
        if (previous?.token === token) restore(previous);
        return {restored: true};
    }
    if (operation === "apply") {
        if (previous?.token !== token || previous.address !== location.href ||
            !Array.isArray(translations) || translations.length !== previous.entries.length ||
            translations.some(text => typeof text !== "string")) return null;
        let changed = 0;
        for (const [index, entry] of previous.entries.entries()) {
            const text = translations[index].trim();
            if (!text || !entry.node.isConnected || entry.node.data !== entry.original) continue;
            const leading = entry.original.match(/^\s*/u)[0];
            const trailing = entry.original.match(/\s*$/u)[0];
            const translated = leading + text + trailing;
            if (translated === entry.original) continue;
            entry.node.data = translated;
            entry.translated = translated;
            changed += 1;
        }
        if (!changed) globalThis[key] = undefined;
        return {changed};
    }

    const sampleOnly = operation === "sample";
    if (!sampleOnly && operation !== "collect") return null;
    // A new task must start from the original document, even when a view
    // moved before the native UI received the previous task's reply.
    if (!sampleOnly && previous) restore(previous);
    const skip = "script,style,noscript,template,textarea,select,input,option,pre,code,kbd,samp,svg,math,iframe," +
        "[hidden],[aria-hidden='true'],[contenteditable]:not([contenteditable='false']),[translate='no'],.notranslate";
    const visibility = new WeakMap();
    function visible(element) {
        if (!element) return true;
        if (visibility.has(element)) return visibility.get(element);
        const style = getComputedStyle(element);
        const shown = !element.matches(skip) && style.display !== "none" && style.visibility !== "hidden" &&
            style.visibility !== "collapse" && visible(element.parentElement);
        visibility.set(element, shown);
        return shown;
    }
    const entries = [], strings = [];
    let sample = "", size = 0, visited = 0;
    const walker = document.createTreeWalker(document.body, NodeFilter.SHOW_TEXT);
    for (let node; (node = walker.nextNode());) {
        if (++visited > (sampleOnly ? 4000 : 40000)) {
            if (sampleOnly) break;
            return {tooLarge: true};
        }
        const text = node.data.trim();
        if (!/\p{L}/u.test(text) || !node.parentElement || !visible(node.parentElement)) continue;
        if (sample.length < 2000) sample += text.slice(0, 2000 - sample.length) + " ";
        if (sampleOnly) {
            if (sample.length >= 2000) break;
            continue;
        }
        size += text.length;
        if (strings.length >= 6000 || size > 300000 || text.length > 16000) return {tooLarge: true};
        strings.push(text);
        entries.push({node, original: node.data});
    }
    const language = document.documentElement.lang.slice(0, 40);
    if (sampleOnly) return {language, sample};
    if (entries.length) {
        globalThis[key] = {token, address: location.href, entries};
        // A back-forward cache entry should start in its original language.
        if (!globalThis.__suyePageTranslationPageHide) {
            globalThis.__suyePageTranslationPageHide = true;
            addEventListener("pagehide", () => {
                if (globalThis[key]) restore(globalThis[key]);
            });
        }
    }
    return {language, sample, strings};
})
)JS";
