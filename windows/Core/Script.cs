namespace Eevee;

public static class Script
{
    public const string Watch = """
        window.__eeveeTyped = new WeakSet();
        window.addEventListener('input', e => { if (e.isTrusted && !window.__eeveeFilling) window.__eeveeTyped.add(e.composedPath()[0]); }, true);
        """;

    public const string Tools = """
        const squash = t => (t || '').replace(/[\u{E000}-\u{F8FF}\u{F0000}-\u{10FFFD}]/gu, ' ').replace(/\s+/g, ' ').trim();
        const field = e => ['INPUT', 'TEXTAREA', 'SELECT'].includes(e.tagName);
        const pressed = e => e.tagName === 'INPUT' && ['submit', 'button', 'reset', 'image'].includes(e.type);
        const pointed = e => (e.getAttribute('aria-labelledby') || '').split(' ').map(i => i && document.getElementById(i)?.innerText || '').join(' ');
        const named = e => squash((!field(e) && !e.isContentEditable && squash(e.innerText)) || (pressed(e) && (e.getAttribute('value') || e.alt)) || e.getAttribute('aria-label') || pointed(e)
          || (e.labels && e.labels[0]?.innerText) || e.placeholder || e.title || e.querySelector?.('img[alt]')?.alt || e.querySelector?.('[aria-label]')?.getAttribute('aria-label') || e.querySelector?.('svg title')?.textContent || e.getAttribute('data-tooltip') || e.getAttribute('name') || (pressed(e) && e.type === 'submit' && 'Submit') || '');
        const labelled = e => named(e).slice(0, 120);
        const wordsOf = e => squash([!field(e) && !e.isContentEditable && e.innerText, !field(e) && !e.isContentEditable && e.textContent, pressed(e) && e.getAttribute('value'), e.getAttribute('aria-label'), pointed(e), e.title, e.alt, ...[...(e.querySelectorAll?.('img[alt], [aria-label], svg title') || [])].slice(0, 12).map(x => x.alt || x.getAttribute('aria-label') || x.textContent)].filter(Boolean).join(' ')).slice(0, 4000);
        const inner = 'a[href], button, input, select, textarea, [role=button], [onclick]';
        const kindOf = e => {
          const t = e.tagName, r = e.getAttribute('role');
          if (t === 'BODY' || t === 'HTML' || t === 'FORM') return '';
          if (t === 'SELECT') return 'list';
          if (t === 'TEXTAREA' || e.isContentEditable && !e.parentElement?.isContentEditable || r === 'textbox' || r === 'searchbox' || r === 'combobox' && t === 'INPUT') return 'box';
          if (t === 'INPUT') return ['checkbox', 'radio'].includes(e.type) ? 'check' : pressed(e) ? 'button' : ['hidden', 'file'].includes(e.type) ? '' : 'box';
          if (t === 'A' && e.href) return /^https?:/.test(e.href) && !e.hasAttribute('onclick') && e.href.split('#')[0] !== location.href.split('#')[0] ? 'link' : 'button';
          if (t === 'BUTTON') return ['checkbox', 'radio', 'switch'].includes(r) ? 'check' : 'button';
          if (['checkbox', 'radio', 'switch', 'option', 'menuitemradio', 'menuitemcheckbox'].includes(r)) return 'check';
          if (t === 'SUMMARY' || ['button', 'menuitem', 'link', 'combobox', 'tab'].includes(r)) return 'button';
          return e.hasAttribute('onclick') && !e.querySelector(inner) ? 'button' : '';
        };
        const plainCode = /(promo|discount|coupon|voucher|zip|postal|post|country|area|gift|product|item|dial\w*|colou?r|course|airport|error|qr|bar|source)[\s_-]*code|\b(quantity|qty|zip|day|month|year|date|guests?|adults?|child(ren)?|rooms?|nights?|price|min|max|minimum|maximum|age|hours?|minutes?|amount|number of \w+)\b/i;
        const area = /\bpin[\s_-]*code/i, money = /card|atm|debit|credit|bank|upi|wallet|account|log.?in|sign.?in|secur|secret|verif|enter your pin\b/i;
        const strong = /pass[\s_-]?(word|code|phrase|wort)|\botp\b|\bcvv|\bcvc|\bcsc\b|security[\s_-]?code|card[\s_-]?(number|num\b|no\b)|one.?time|verif|expir|\biban\b|\bssn\b|kennwort|kartennummer|contrase|mot de passe|\bsenha\b|\bclave\b|パスワード|密码|비밀번호|парол/i;
        const weak = /\bpin\b|\bcode\b|\bcódigo\b|कोड|குறியீடு/i;
        const secretBox = e => {
          if (kindOf(e) !== 'box') return false;
          const about = named(e) + ' ' + ['name', 'id', 'aria-label', 'placeholder'].map(k => e.getAttribute(k) || '').join(' ').replace(/([a-z])([A-Z])/g, '$1 $2').replace(/[_-]/g, ' ');
          if (e.type === 'password' || /(^|\s)(cc-|one-time-code|current-password|new-password)/i.test(e.getAttribute('autocomplete') || '')) return true;
          if (strong.test(about)) return true;
          if (area.test(about) && !money.test(about)) return false;
          return !plainCode.test(about) && !searchBox(e) && (weak.test(about) || /numeric|tel/.test(e.getAttribute('inputmode') || '') && e.maxLength > 0 && e.maxLength <= 8);
        };
        const looksFor = /^\W*(search|find|suche|buscar|rechercher|cerca|zoek|தேடு|खोज|検索|搜索|검색|поиск)/i;
        const searchBox = e => (e.tagName !== 'TEXTAREA' || e.getAttribute('name') === 'q' || ['combobox', 'searchbox'].includes(e.getAttribute('role'))) && (e.type === 'search' || e.getAttribute('role') === 'searchbox' || !!e.closest('[role=search]') || /^(q|s|k|wd|query|search\w*|search_query|keywords?|field-keywords)$/i.test(e.getAttribute('name') || '') || looksFor.test(named(e)));
        const formOf = e => { const id = e.getAttribute('form'); return id ? document.getElementById(id) : e.closest('form'); };
        const look = e => {
          const kind = kindOf(e), f = formOf(e);
          const boxes = f ? [...document.querySelectorAll('input, textarea, [contenteditable]')].filter(x => kindOf(x) === 'box' && formOf(x) === f) : [];
          const submits = !!f && (e.tagName === 'BUTTON' && !['button', 'reset', 'menu'].includes((e.getAttribute('type') || '').toLowerCase()) || e.tagName === 'INPUT' && ['submit', 'image'].includes(e.type));
          const method = (submits && e.getAttribute('formmethod') || f?.getAttribute('method') || 'get').toLowerCase();
          const d = { kind, label: labelled(e), words: field(e) && !pressed(e) || e.isContentEditable ? wordsOf(e) : squash(labelled(e) + ' ' + wordsOf(e)), to: e.tagName === 'A' && !/^(#|javascript:|$)/i.test((e.getAttribute('href') || '').trim()) ? e.href.replace(/^https?:\/\/[^/]*/, '') : '', form: !!f, submits, post: !!f && method === 'post', secret: secretBox(e) || !!f && kind !== 'box' && boxes.some(secretBox), locked: boxes.some(secretBox), found: /(^|\.)duckduckgo\.com$/.test(location.hostname),
            search: kind === 'box' ? searchBox(e) : !!f && (looksFor.test(named(e)) && !boxes.some(b => b.tagName === 'TEXTAREA' && !searchBox(b)) || boxes.length > 0 && boxes.every(searchBox)) };
          d.raw = JSON.stringify([d.kind, d.words, d.label, d.submits, d.post, d.secret, d.locked, d.search, e.getAttribute('href'), e.getAttribute('formaction') || f?.getAttribute('action') || '']);
          return d;
        };
        const gist = e => { const d = look(e), f = formOf(e); return JSON.stringify([d.submits, d.post, d.secret, d.locked, d.search, f?.getAttribute('action') || '']); };
        const get = n => { const e = (window.__eevee || [])[n]; return e && e.isConnected ? e : null; };
        const changed = "The page changed, so nothing was done. Read the page again.";
        """;

    public const string Read = """
        const all = window.__eevee ||= [], numbers = window.__eeveeNumbers ||= new WeakMap();
        all.forEach((e, i) => { if (e && !e.isConnected) all[i] = null; });
        const blocks = /^(ADDRESS|ARTICLE|ASIDE|BLOCKQUOTE|DD|DIV|DL|DT|FIELDSET|FIGURE|FOOTER|FORM|H[1-6]|HEADER|HR|LI|MAIN|NAV|OL|P|PRE|SECTION|TABLE|TR|UL)$/;
        let out = '';
        const shown = e => { const s = getComputedStyle(e); return s.display !== 'none' && s.visibility !== 'hidden' && s.opacity !== '0'; };
        const walk = e => {
          if (e.nodeType === 3) { const t = e.data.replace(/\s+/g, ' '); if (t.trim()) out += t; return; }
          if (e.nodeType !== 1 || ['SCRIPT', 'STYLE', 'NOSCRIPT', 'TEMPLATE', 'SVG', 'svg', 'IFRAME', 'VIDEO', 'CANVAS', 'HEAD'].includes(e.tagName) || e.getAttribute('aria-hidden') === 'true' && !e.children.length || !shown(e)) return;
          const kind = kindOf(e), block = blocks.test(e.tagName);
          if (kind) {
            if (!numbers.has(e)) numbers.set(e, all.push(e) - 1);
            const n = numbers.get(e), label = labelled(e);
            all[n] = e;
            let more = '';
            if (kind === 'box' && window.__eeveeTyped?.has(e)) more = ' (filled in by the user)';
            else if (kind === 'box' && !secretBox(e)) { const v = squash(e.value ?? e.innerText).slice(0, 80); if (v) more = ` = "${v}"`; }
            if (kind === 'check') more = (e.checked || e.getAttribute('aria-checked') === 'true' || e.getAttribute('aria-selected') === 'true') ? ' on' : ' off';
            if (kind === 'list') more = ` = "${squash(e.selectedOptions[0]?.text)}" of ${[...e.options].slice(0, 25).map(o => squash(o.text)).join(' | ')}`;
            if (e.disabled || e.getAttribute('aria-disabled') === 'true') more += ' (off)';
            if (label || kind !== 'link') out += ` [${n} ${secretBox(e) ? 'secret box' : kind}: ${label}${more}] `;
            if (field(e) || kind === 'box' || (e.innerText || '').length <= 120) return;
          }
          if (block) out += '\n';
          if (/^H[1-6]$/.test(e.tagName)) out += '# ';
          if (e.tagName === 'LI') out += '- ';
          if (e.tagName === 'IMG' && e.alt) out += ` (picture: ${squash(e.alt).slice(0, 80)}) `;
          if (['TD', 'TH'].includes(e.tagName)) out += ' | ';
          for (const c of e.tagName === 'SLOT' && e.assignedNodes().length ? e.assignedNodes({ flatten: true }) : (e.shadowRoot || e).childNodes) walk(c);
          if (block) out += '\n';
        };
        if (document.body) walk(document.body);
        out = out.split('\n').map(l => l.replace(/[\u{E000}-\u{F8FF}]/gu, '').replace(/ +/g, ' ').replace(/\|(?: \|)+/g, '|').trim()).filter(l => /[^\s|-]/.test(l)).join('\n');
        const start = Math.max(0, from), end = start + 9000;
        const links = [...document.links].map(a => { try { const u = new URL(a.href), to = u.searchParams.get('uddg'); return to && /(^|\.)duckduckgo\.com$/.test(u.hostname) ? to : u.href; } catch { return ''; } }).filter(h => /^https?:/.test(h) && !/^https?:\/\/([^/]*\.)?duckduckgo\.com/.test(h)).slice(0, 80);
        return { url: location.href, title: document.title, text: out.slice(start, end), next: end < out.length ? end : 0, links, loaded: performance.timeOrigin };
        """;

    public const string About = """
        const e = get(n);
        return e ? look(e) : null;
        """;

    public const string Click = """
        const e = get(n);
        if (!e || look(e).raw !== raw) return changed;
        e.scrollIntoView({ block: 'center' });
        if (e.target === '_blank') e.target = '_self';
        for (const t of ['pointerdown', 'mousedown', 'pointerup', 'mouseup']) e.dispatchEvent(new (t.startsWith('p') ? PointerEvent : MouseEvent)(t, { bubbles: true, cancelable: true, composed: true, view: window }));
        e.click();
        return 'ok';
        """;

    public const string Fill = """
        const e = get(n);
        if (!e || look(e).raw !== raw) return changed;
        const before = gist(e);
        e.scrollIntoView({ block: 'center' }); window.__eeveeFilling = true; e.focus();
        if (e.isContentEditable) { document.getSelection().selectAllChildren(e); document.execCommand('insertText', false, text); }
        else {
          const set = Object.getOwnPropertyDescriptor(e.tagName === 'TEXTAREA' ? HTMLTextAreaElement.prototype : HTMLInputElement.prototype, 'value')?.set;
          set ? set.call(e, text) : e.value = text;
          e.dispatchEvent(new InputEvent('input', { bubbles: true, data: text, inputType: 'insertText' })); e.dispatchEvent(new Event('change', { bubbles: true }));
        }
        window.__eeveeFilling = false; window.__eeveeTyped?.delete(e);
        if (enter) {
          if (gist(e) !== before) return "The text is in the box, but the page changed, so Return wasn’t pressed. Read the page again.";
          const go = ['keydown', 'keypress', 'keyup'].map(t => e.dispatchEvent(new KeyboardEvent(t, { key: 'Enter', code: 'Enter', keyCode: 13, which: 13, bubbles: true, cancelable: true })));
          if (go[0] && e.form && (e.tagName !== 'TEXTAREA' || searchBox(e))) e.form.requestSubmit ? e.form.requestSubmit() : e.form.submit();
        }
        return 'ok';
        """;

    public const string Choose = """
        const e = get(n);
        if (!e || e.tagName !== 'SELECT') return "That isn’t a list.";
        const o = [...e.options].find(o => squash(o.text).toLowerCase() === text.toLowerCase()) || [...e.options].find(o => squash(o.text).toLowerCase().includes(text.toLowerCase()));
        if (!o) return "That isn’t one of its choices.";
        e.value = o.value;
        e.dispatchEvent(new Event('input', { bubbles: true })); e.dispatchEvent(new Event('change', { bubbles: true }));
        return 'ok';
        """;
}
