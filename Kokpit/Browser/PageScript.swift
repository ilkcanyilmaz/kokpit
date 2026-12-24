/// Claude'un araçlarının sayfada kullandığı betik. Sayfanınkinden ayrı bir dünyada çalışır: sayfa onu göremez ve
/// değiştiremez. Google konsolları Trusted Types zorunlu kıldığı için `innerHTML` ve `eval` kullanılmaz.
enum PageScript {
    /// Her çağrının başına eklenir; `K` sayfa ömrü boyunca bir kez kurulur. `gen` referansları sayfaya bağlar: önceki
    /// sayfadan kalan bir referans yeni sayfada başka bir öğeyi göstermez.
    static let library = #"""
    const K = globalThis.__kokpit ??= (() => {
      const refs = new Map(), ids = new WeakMap(); let next = 1;
      const tag = e => e.tagName.toLowerCase();
      const norm = s => String(s ?? '').normalize('NFKC').replace(/\s+/g, ' ').trim();
      const fold = s => norm(s).replace(/[İIı]/g, 'i').toLowerCase();
      const squash = s => fold(s).replace(/ /g, '');
      const cut = (s, n) => s.length > n ? s.slice(0, n - 1) + '…' : s;
      const SKIP = new Set(['script', 'style', 'noscript', 'template', 'head', 'title', 'meta', 'link']);
      const ACTIVE = new Set('button link textbox searchbox combobox listbox option checkbox radio switch slider spinbutton menuitem menuitemcheckbox menuitemradio tab treeitem file'.split(' '));
      const OWNER = new Set([...ACTIVE, 'row', 'gridcell', 'cell', 'listitem'].filter(r => r !== 'listbox'));
      const OPTION = new Set(['option', 'menuitem', 'menuitemcheckbox', 'menuitemradio', 'treeitem']);

      // Gölge ağaçları ve aynı kaynaktan çerçeveler dahil bütün kökler ve öğeler.
      const frame = e => { try { return e.contentDocument } catch { return null } };
      const roots = () => { const out = [document]; for (let i = 0; i < out.length; i++) for (const e of out[i].querySelectorAll('*')) {
        if (e.shadowRoot) out.push(e.shadowRoot);
        const d = /^i?frame$/i.test(e.tagName) ? frame(e) : null; if (d && d.documentElement) out.push(d) } return out };
      const all = () => { const out = [], visit = p => { for (const e of p.children) { if (SKIP.has(tag(e))) continue; out.push(e);
        if (e.shadowRoot) visit(e.shadowRoot); const d = /^i?frame$/i.test(e.tagName) ? frame(e) : null; if (d) visit(d); visit(e) } }; visit(document); return out };
      const up = e => { if (e.parentElement) return e.parentElement; const r = e.getRootNode(); if (r.host) return r.host;
        try { return r.defaultView ? r.defaultView.frameElement : null } catch { return null } };
      const inside = (e, box) => { for (let x = e; x; x = up(x)) if (x === box) return true; return false };
      const shown = e => { if (!e.checkVisibility({visibilityProperty: true, checkVisibilityCSS: true})) return false; const r = e.getBoundingClientRect(); return r.width > 0 && r.height > 0 };
      const text = e => { const t = norm(e.innerText ?? e.textContent); return t || (e.shadowRoot ? norm(Array.from(e.shadowRoot.children).filter(c => !SKIP.has(tag(c))).map(c => c.innerText ?? '').join(' ')) : '') };

      const role = e => { const r = (e.getAttribute('role') || '').trim().split(/\s+/)[0].toLowerCase(); if (r && r !== 'none' && r !== 'presentation') return r;
        const t = tag(e);
        if (t === 'a') return e.hasAttribute('href') ? 'link' : '';
        if (t === 'input') return ({button: 'button', submit: 'button', reset: 'button', image: 'button', checkbox: 'checkbox', radio: 'radio', range: 'slider', number: 'spinbutton', search: 'searchbox', file: 'file', hidden: ''})[e.type] ?? (e.hasAttribute('list') ? 'combobox' : 'textbox');
        if (t === 'select') return e.multiple || e.size > 1 ? 'listbox' : 'combobox';
        const fixed = {button: 'button', textarea: 'textbox', summary: 'button', option: 'option', dialog: 'dialog', tr: 'row', td: 'cell', li: 'listitem', iframe: 'iframe'}[t] ?? (/^h[1-6]$/.test(t) ? 'heading' : '');
        return fixed || (e.isContentEditable && !(e.parentElement && e.parentElement.isContentEditable) ? 'textbox' : '') };
      const labelled = e => { const by = e.getAttribute('aria-labelledby'), root = e.getRootNode(); return by && root.getElementById ? by.trim().split(/\s+/).map(i => root.getElementById(i)).filter(Boolean) : [] };
      const isField = e => ['input', 'textarea', 'select'].includes(tag(e));
      // Öğenin kendi özniteliklerinden ya da etiketinden gelen ad; içeriğindeki metin değil.
      const given = e => { let s = norm(labelled(e).map(text).join(' ')) || norm(e.getAttribute('aria-label')); if (s) return s;
        if (isField(e)) { if (['button', 'submit', 'reset'].includes(e.type)) s = norm(e.value); s = s || norm(Array.from(e.labels || []).map(text).join(' ')) || norm(e.getAttribute('placeholder')) }
        return s || norm(e.getAttribute('alt')) || norm(e.getAttribute('title')) || (isField(e) ? norm(e.getAttribute('name')) : '') };
      const name = e => { const own = labelled(e).length || e.hasAttribute('aria-label') || isField(e) ? given(e) : ''; if (own) return own;
        const s = isField(e) ? '' : text(e); if (s) return s;
        const inner = e.querySelector('[aria-label],img[alt],[title]'); return given(e) || (inner ? given(inner) : '') };
      const isSecret = e => e.type === 'password' || /password|one-time-code|cc-/.test(e.getAttribute('autocomplete') || '');
      const value = e => { const t = tag(e); if (t === 'select') return norm(Array.from(e.selectedOptions).map(o => o.label).join(', '));
        if (t === 'input' && ['checkbox', 'radio', 'button', 'submit', 'reset', 'image'].includes(e.type)) return '';
        if (t === 'input' && e.type === 'file') return Array.from(e.files || []).map(f => f.name).join(', ');
        if (t === 'input' || t === 'textarea') return isSecret(e) ? (e.value ? '••••' : '') : e.value;
        return e.isContentEditable && role(e) === 'textbox' ? text(e) : norm(e.getAttribute('aria-valuetext') || e.getAttribute('aria-valuenow')) };
      const disabled = e => { try { if (e.matches(':disabled')) return true } catch {} return e.getAttribute('aria-disabled') === 'true' };
      const states = e => { const out = [], a = n => e.getAttribute('aria-' + n); if (disabled(e)) out.push('disabled');
        if (['checkbox', 'radio'].includes(e.type) ? e.checked : a('checked') === 'true') out.push('checked');
        if (a('expanded')) out.push(a('expanded') === 'true' ? 'expanded' : 'collapsed'); if (a('selected') === 'true') out.push('selected');
        if (e.type === 'file' && !shown(e)) out.push('hidden'); return out };

      // Öğeyi saran, biraz daha geniş metin: hangi satırda olduğu.
      const around = (e, n) => { for (let p = up(e), i = 0; p && i < 6; p = up(p), i++) { const t = text(p); if (t.length > 200) break; if (t.length > n.length) return t } return '' };
      // Adsız öğeyi (satır kutusu) satırının metni tanıtır; sanal liste satırı başkasına verince ref geçersiz kalır.
      const sign = e => { const n = name(e); return role(e) + '|' + (n || '~' + around(e, '')) };
      const info = e => { let id = ids.get(e); if (!id) { id = 's' + gen + 'e' + next++; ids.set(e, id) }
        const n = name(e); refs.set(id, {e: new WeakRef(e), sign: sign(e)});
        return {ref: id, role: role(e) || 'element', name: cut(n, 200), value: cut(value(e), 200), states: states(e), context: around(e, n)} };

      const owner = at => { for (let e = at; e; e = up(e)) { if (tag(e) === 'label' && e.control) return e.control; if (OWNER.has(role(e))) return e } return at };
      const matches = (s, q) => q.exact ? fold(s) === fold(q.want) : fold(s).includes(fold(q.want));
      const byText = q => { const want = squash(q.want), hits = [];
        const dig = e => { if (SKIP.has(tag(e)) || !squash(e.textContent).includes(want)) return false;
          let deeper = false; for (const c of e.children) deeper = dig(c) || deeper;
          if (!deeper && shown(e)) { const t = text(e); if (matches(t, q) || (want.length > 7 && (q.exact ? squash(t) === want : squash(t).includes(want)))) hits.push({e: owner(e), at: e}) }
          return true };
        for (const r of roots()) for (const c of r.children) dig(c);
        const named = all().filter(e => ACTIVE.has(role(e)) && shown(e) && matches(given(e), q));
        const kept = hits.filter(h => !named.some(e => h.e === e || (role(e) !== 'listbox' && inside(h.at, e)) || labelled(e).some(l => inside(h.at, l))));
        return kept.concat(named.map(e => ({e, at: e}))) };
      const unique = hits => { const seen = new Map(); for (const h of hits) if (!seen.has(h.e)) seen.set(h.e, h); return [...seen.values()] };
      const find = q => {
        if (q.ref) { const x = refs.get(q.ref), e = x && x.e.deref(); if (!e || !e.isConnected) return {status: 'stale'};
          if (x.sign !== sign(e)) return {status: 'changed', target: info(e)}; return {status: 'ok', e, at: e} }
        if (q.selector) { let l = Array.from(document.querySelectorAll(q.selector)); if (!l.length) l = all().filter(e => e.matches(q.selector));
          return l.length ? {status: 'ok', e: l[0], at: l[0], count: l.length, loose: true} : {status: 'none'} }
        let hits = q.text ? byText({want: q.text, exact: q.exact}) : all().filter(e => q.role ? role(e) === q.role : ACTIVE.has(role(e))).filter(e => shown(e) || role(e) === 'file' || (proxy(e) !== e && shown(proxy(e)))).map(e => ({e, at: e}));
        if (q.role) hits = hits.filter(h => role(h.e) === q.role);
        if (q.name) hits = hits.filter(h => matches(name(h.e), {want: q.name, exact: q.exact}));
        hits = unique(hits);
        return !hits.length ? {status: 'none'} : hits.length > 1 ? many(hits.map(h => h.e)) : {status: 'ok', ...hits[0]} };
      const many = l => ({status: 'many', count: l.length, items: l.slice(0, 20).map(info)});

      // Metnin ilk satırının ortası; satırın ortasındaki başka bir düğmeye denk gelinmez.
      const point = at => { let r = null; if (!isField(at)) { const w = at.ownerDocument.createTreeWalker(at, 4); for (let n = w.nextNode(); n; n = w.nextNode()) if (norm(n.data) && shown(n.parentElement)) {
          const g = at.ownerDocument.createRange(); g.selectNodeContents(n); r = g.getClientRects()[0]; break } }
        const b = at.getBoundingClientRect(), p = r && {x: r.left + r.width / 2, y: r.top + r.height / 2}; return !p || !r.width || r.bottom <= b.top || r.top >= b.bottom || !onScreen(p, at) ? middle(at) : p };
      const view = e => e.ownerDocument.defaultView;
      const onScreen = (p, e) => p.x >= 0 && p.y >= 0 && p.x < view(e).innerWidth && p.y < view(e).innerHeight;
      // Öğenin ekranda görünen bölümünün ortası.
      const middle = e => { const r = e.getBoundingClientRect(), w = view(e), side = (a, b, max) => { const lo = Math.max(a, 0), hi = Math.min(b, max); return hi > lo ? (lo + hi) / 2 : (a + b) / 2 }; return {x: side(r.left, r.right, w.innerWidth), y: side(r.top, r.bottom, w.innerHeight)} };
      // Çerçevenin içindeki noktanın üst sayfadaki yeri.
      const outer = (p, e) => { let {x, y} = p; for (let f = view(e).frameElement; f; f = view(f).frameElement) { const r = f.getBoundingClientRect(); x += r.left + f.clientLeft; y += r.top + f.clientTop } return {x, y} };
      const cover = (t, p) => { const x = t.at.getRootNode().elementFromPoint(p.x, p.y); if (!x) return document.documentElement;
        if (inside(x, t.e) || inside(x, t.at) || inside(t.at, x) || owner(x) === t.e) return null;
        // Onay kutusu gibi denetimlerin süs katmanı: katman ve ortak kapları öğenin kendisi kadar küçüktür.
        const a = t.e.getBoundingClientRect(), o = x.getBoundingClientRect(); if (o.width * o.height > 6 * a.width * a.height) return x; for (let c = up(x), i = 0; c && i < 3; c = up(c), i++) if (inside(t.at, c)) { const b = c.getBoundingClientRect(); return b.width * b.height <= 6 * a.width * a.height ? null : x }
        return x };
      const fire = (e, p) => { const o = {bubbles: true, cancelable: true, composed: true, clientX: p.x, clientY: p.y, button: 0, detail: 1};
        const pointer = (t, b) => e.dispatchEvent(new PointerEvent(t, {...o, detail: 0, buttons: b, pointerId: 1, pointerType: 'mouse', isPrimary: true})), mouse = (t, b) => e.dispatchEvent(new MouseEvent(t, {...o, buttons: b}));
        pointer('pointerover', 0); mouse('mouseover', 0); pointer('pointermove', 0); mouse('mousemove', 0); pointer('pointerdown', 1);
        if (mouse('mousedown', 1)) for (let f = e; f; f = up(f)) if (f.tabIndex >= 0 && !disabled(f)) { f.focus({preventScroll: true}); break }
        pointer('pointerup', 0); mouse('mouseup', 0); if (e.isConnected) mouse('click', 0) };
      const hover = (x, y) => { let e = document.elementFromPoint(x, y), p = {x, y}; for (;;) { const d = e && (e.shadowRoot || (/^i?frame$/i.test(e.tagName) && frame(e))); if (!d) break; if (!e.shadowRoot) { const r = e.getBoundingClientRect(); p = {x: p.x - r.left - e.clientLeft, y: p.y - r.top - e.clientTop} } const i = d.elementFromPoint(p.x, p.y); if (!i || i === e) break; e = i }
        if (e) for (const [k, t] of [[PointerEvent, 'pointerover'], [MouseEvent, 'mouseover'], [PointerEvent, 'pointermove'], [MouseEvent, 'mousemove']]) e.dispatchEvent(new k(t, {bubbles: true, cancelable: true, composed: true, clientX: p.x, clientY: p.y, pointerId: 1, pointerType: 'mouse', isPrimary: true})) };

      // Gizli onay kutusunun kullanıcıya görünen parçası: etiketi ya da küçük kabı.
      const proxy = e => { if (!['checkbox', 'radio'].includes(e.type)) return e; const r = e.getBoundingClientRect(); if (shown(e) && r.width > 4 && r.height > 4) return e;
        const l = Array.from(e.labels || []).find(shown); if (l) return l; for (let c = e.parentElement, i = 0; c && i < 3; c = c.parentElement, i++) if (shown(c)) { const b = c.getBoundingClientRect(); return b.width * b.height <= 6400 ? c : e } return e };
      const POPUPS = ['menu', 'listbox', 'dialog', 'alertdialog'];
      const popup = e => { for (let x = e; x; x = up(x)) if (POPUPS.includes(role(x))) return x; return null };
      // Ekranı kaplayan, boş ve saydam katman: açılır menülerin dışarı tıklamayı yakalayan arka planı.
      const isClear = x => { if (text(x) || ACTIVE.has(role(x)) || x.querySelector('img,svg,canvas,video,iframe,input,button,a[href]')) return false; const s = getComputedStyle(x), r = x.getBoundingClientRect();
        return (Number(s.opacity) === 0 || (/^(transparent|rgba\(.*, 0\))$/.test(s.backgroundColor) && s.backgroundImage === 'none')) && r.width * r.height >= view(x).innerWidth * view(x).innerHeight / 2 };
      // Katman hedefin kendi menüsünün mü: hedef bir menüdedir ve onun dışında açık başka menü yoktur.
      const isOwnLayer = (at, x) => { const p = popup(at); return !!p && !inside(x, p) && isClear(x) && !all().some(q => POPUPS.includes(role(q)) && q !== p && !inside(p, q) && shown(q)) };
      const blocker = (t, p) => { const x = cover(t, p); if (x) return x; let q = p; for (let f = view(t.at).frameElement; f; f = view(f).frameElement) { const r = f.getBoundingClientRect(); q = {x: q.x + r.left + f.clientLeft, y: q.y + r.top + f.clientTop}; const o = f.getRootNode().elementFromPoint(q.x, q.y); if (o !== f) return o || document.documentElement } return null };
      let lifted = [];
      const release = () => { aside(() => { for (const [x, v, p] of lifted) v ? x.style.setProperty('pointer-events', v, p) : x.style.removeProperty('pointer-events') }); lifted = [] };

      // Hedefi görünür ve durağan hale getirir, tıklanacak noktayı bulur. `flag`: tıklamayı uygulama gerçek fare olayıyla yapar;
      // değilse (dosya alanı, seçiciyle verilen gizli ya da örtülü öğe) burada betikle yapılmıştır.
      const aim = async t => { release(); if (disabled(t.e) && !(t.loose && !t.e.matches(':disabled'))) return {status: 'disabled', target: info(t.e)};
        if (tag(t.e) === 'select') return {status: 'select', target: info(t.e)};
        const g = {...t, at: proxy(t.e) === t.e ? t.at : proxy(t.e)}, target = info(t.e), result = p => { const o = outer(p, g.at); return {target, count: t.count, x: Math.round(o.x), y: Math.round(o.y), px: o.x, py: o.y} };
        const byScript = (p, items) => { observe(t.e); fire(g.at, p); return {status: 'ok', flag: false, items, ...result(p)} };
        if (t.e.type === 'file' || (t.loose && !shown(g.at))) return byScript(point(g.at), []);
        let p = point(g.at), over = null; if (!onScreen(p, g.at) || blocker(g, p)) g.at.scrollIntoView({block: 'center', inline: 'nearest', behavior: 'instant'});
        for (let i = 0, old = null; i < 8; i++) { await settled(); if (!g.at.isConnected) return {status: 'stale'}; p = point(g.at); over = blocker(g, p); if (!over && old && Math.abs(old.x - p.x) < 1 && Math.abs(old.y - p.y) < 1) break; old = p }
        for (let i = 0; over && i < 3 && isOwnLayer(g.at, over); i++) { lifted.push([over, over.style.getPropertyValue('pointer-events'), over.style.getPropertyPriority('pointer-events')]); over.style.setProperty('pointer-events', 'none', 'important'); over = blocker(g, p) }
        const top = over && over !== document.documentElement ? info(over) : null;
        if (over && !t.loose) { release(); return {status: 'covered', target, items: top ? [top] : [], flag: !!top && isClear(over)} }
        if (over) return byScript(p, top ? [top] : []);
        observe(t.e); clicking = {e: t.e, wrapped: g.at !== t.at && tag(g.at) !== 'label'}; return {status: 'ok', flag: true, items: [], ...result(p)} };
      let clicking = null;
      const clicked = async () => { release(); await settled(); let r = changes(); const c = clicking; clicking = null;
        // Kabı tıklamaya tepki vermeyen gizli kutu: kutunun kendisine tıklanır.
        if (c && c.wrapped && c.e.isConnected && !r.altered && !r.mutations) { c.e.click(); await settled(); r = changes() } return {status: 'ok', ...r} };

      const editable = e => { const ok = x => (tag(x) === 'input' && !['checkbox', 'radio', 'button', 'submit', 'reset', 'image', 'file', 'hidden'].includes(x.type)) || tag(x) === 'textarea' || x.isContentEditable;
        if (ok(e)) return e; const dig = p => { for (const c of p.children) { if (ok(c) && shown(c)) return c; const d = (c.shadowRoot && dig(c.shadowRoot)) || dig(c); if (d) return d } return null };
        return (e.shadowRoot && dig(e.shadowRoot)) || dig(e) };
      const say = (e, t) => e.dispatchEvent(new Event(t, {bubbles: true, composed: t === 'input'}));
      const assign = (e, v) => { const w = e.ownerDocument.defaultView, p = tag(e) === 'textarea' ? w.HTMLTextAreaElement : w.HTMLInputElement; Object.getOwnPropertyDescriptor(p.prototype, 'value').set.call(e, v); say(e, 'input') };
      // `mode: "set"`: değer doğrudan yazılır. Yerel ayarlayıcı kullanıldığı için React değişikliği görür.
      const set = async (t, v) => { const e = editable(t.e); if (!e) return {status: 'readonly', target: info(t.e)}; if (disabled(e) || e.readOnly) return {status: 'disabled', target: info(e)};
        observe(e); e.focus(); if (e.isContentEditable) { e.textContent = v; say(e, 'input') } else assign(e, v); say(e, 'change'); typing = {e, spell: e.getAttribute('spellcheck')}; await settled(); return {status: 'ok', target: info(e), count: t.count} };

      // Gerçek tuşlarla yazma: `prepare` alanı odaklar ve eski değeri seçer, tuşları uygulama gönderir, `typed` sonucu okur.
      let typing = null, lastField = null;
      const raw = e => e.isContentEditable ? e.innerText.replace(/\n$/, '') : e.value;
      const selectAll = e => { if (e.isContentEditable) view(e).getSelection().selectAllChildren(e); else try { e.select() } catch {} };
      // Klavyeyle parça parça yazılamayan alanlar.
      const PICKERS = new Set(['date', 'time', 'month', 'week', 'datetime-local', 'color', 'range']);
      const prepare = async t => { let e = editable(t.e); if (!e) return {status: 'readonly', target: info(t.e)}; if (disabled(e) || e.readOnly) return {status: 'disabled', target: info(e)};
        if (PICKERS.has(e.type)) return {status: 'picker', target: info(e)};
        if (active() !== e) { e.focus(); await settled(); const now = active(); if (now !== e && editable(now) === now) e = now }
        if (active() !== e) return {status: 'unfocused', target: info(e)};
        typing = {e, spell: e.getAttribute('spellcheck')}; e.setAttribute('spellcheck', 'false'); observe(e); lastField = new WeakRef(e); selectAll(e); await settled(); return {status: 'ok', target: info(e), count: t.count, flag: raw(e) === ''} };
      const submitField = () => typing.e.isConnected && submit(typing.e);
      const reselect = () => { selectAll(typing.e); return {status: 'ok'} };
      const bare = s => squash(s).replace(/[^\p{L}\p{N}]/gu, '');
      // Yazılanın alandaki hali. Biçimlenen (250 → ₺250,00) ve kısaltılan değer kabul edilir.
      const typed = async want => { await settled(); const {e} = typing, now = raw(e), a = bare(now), b = bare(want); return {status: 'ok', flag: now.replace(/\r\n/g, '\n') === want.replace(/\r\n/g, '\n') || (a === b && (a !== '' || !now === !want)) || (b !== '' && a.includes(b)) || (e.maxLength >= 0 && now !== '' && want.startsWith(now)), target: info(e)} };
      const popped = e => { if (e.getAttribute('aria-expanded') === 'true') return true; const ids = ((e.getAttribute('aria-controls') || '') + ' ' + (e.getAttribute('aria-owns') || '')).trim().split(/\s+/).filter(Boolean); return ids.some(i => { const l = e.getRootNode().getElementById?.(i); return l && shown(l) }) };
      // Alandan çıkış: `change` ve `blur` ile kaydeden sayfalar değeri alsın. Öneri listesi açıksa kapanmasın diye beklenir.
      const finish = async leave => { const {e, spell} = typing, open = e.isConnected && popped(e), go = leave ?? !open; if (go) e.blur(); await settled();
        aside(() => spell === null ? e.removeAttribute('spellcheck') : e.setAttribute('spellcheck', spell)); return {status: 'ok', target: info(e), flag: open && !go, ...changes()} };

      const active = () => { let e = document.activeElement || document.body; for (;;) { const i = (e.shadowRoot && e.shadowRoot.activeElement) || (/^i?frame$/i.test(e.tagName) && frame(e) && frame(e).activeElement); if (!i) return e; e = i } };
      const submit = e => { const f = e.form; if (!f) return false; const b = Array.from(f.elements).find(x => x.type === 'submit' || x.type === 'image'); if (b && b.disabled) return true; f.requestSubmit(b || undefined); return true };
      const CODES = {Enter: 13, Escape: 27, Tab: 9, Backspace: 8, Delete: 46, ArrowUp: 38, ArrowDown: 40, ArrowLeft: 37, ArrowRight: 39, Home: 36, End: 35, PageUp: 33, PageDown: 34, ' ': 32};
      // Tuşlar sayılır; hepsi sayfaya ulaşınca sonuç okunur.
      let keys = null;
      const count = () => { if (keys) keys.stop(); const w = [...new Set([window, view(active())])], k = {n: 0, stop: () => w.forEach(x => x.removeEventListener('keyup', up, true))}, up = e => { if (e.isTrusted) k.n++ }; w.forEach(x => x.addEventListener('keyup', up, true)); keys = k };
      const arrived = async n => { const end = performance.now() + 2000; while (keys.n < n && performance.now() < end) await new Promise(r => setTimeout(r, 10)); keys.stop(); await settled(); return {status: 'ok', flag: keys.n >= n} };
      // Tuşu çözer ve alana odaklanır. `flag`: tuşu uygulama gerçek klavye olayıyla basar. Kısayollar, odağı uygulamanın başka
      // yerine taşıyabilen Tab ve menüsü uygulamayı bekleten yerel seçim kutusu burada betikle yapılır; `text` kalan düzenleme komutudur.
      const press = async (combo, e) => { const parts = combo === '+' ? ['+'] : combo.split(/\+(?!$)/), raw = parts.pop(), mods = parts.map(m => ({ctrl: 'Control', control: 'Control', cmd: 'Meta', command: 'Meta', meta: 'Meta', alt: 'Alt', option: 'Alt', shift: 'Shift'})[m.toLowerCase()]);
        const alias = {esc: 'Escape', return: 'Enter', space: ' ', up: 'ArrowUp', down: 'ArrowDown', left: 'ArrowLeft', right: 'ArrowRight'};
        let k = alias[raw.toLowerCase()] || Object.keys(CODES).find(c => c.toLowerCase() === raw.toLowerCase()) || raw; if (mods.includes(undefined) || (!CODES[k] && [...k].length !== 1)) return {status: 'badkey'};
        // Yazma alandan çıkarak biter; ardından hedefsiz basılan tuş yine o alana gider.
        if (!e && active() === document.body) { const f = lastField && lastField.deref(); if (f && f.isConnected && shown(f)) e = f }
        if (e && active() !== e) { e.focus(); await settled() } e = active(); observe(e); const target = info(e);
        const chord = mods.some(m => m !== 'Shift'); if (!chord && k !== 'Tab' && tag(e) !== 'select') { count(); return {status: 'ok', flag: true, target, text: k, shift: mods.includes('Shift')} }
        const edit = simulate(k, mods, e); await settled(); return {status: 'ok', flag: false, target, text: edit || ''} };
      const EDITS = {a: 'selectAll', c: 'copy', x: 'cut', v: 'paste'};
      const simulate = (k, mods, e) => { const has = m => mods.includes(m), d = e.ownerDocument, chord = has('Control') || has('Meta') || has('Alt');
        const code = CODES[k] ? (k === ' ' ? 'Space' : k) : /[a-z]/i.test(k) ? 'Key' + k.toUpperCase() : /\d/.test(k) ? 'Digit' + k : '';
        const o = {key: k, code, keyCode: CODES[k] || k.toUpperCase().charCodeAt(0), bubbles: true, cancelable: true, composed: true, shiftKey: has('Shift'), ctrlKey: has('Control'), altKey: has('Alt'), metaKey: has('Meta')}; o.which = o.keyCode;
        const go = e.dispatchEvent(new KeyboardEvent('keydown', o)), t = tag(e); let edit = null;
        if (go && !chord) {
          if (k === 'Tab') { const l = all().filter(x => x.tabIndex >= 0 && !disabled(x) && shown(x)); const i = l.indexOf(e), n = l[has('Shift') ? (i < 0 ? l.length - 1 : i - 1) : i + 1]; if (n) n.focus(); else e.blur() }
          else if (t === 'select' && /^Arrow(Up|Down)$/.test(k)) { const i = e.selectedIndex + (k === 'ArrowDown' ? 1 : -1); if (e.options[i]) { e.selectedIndex = i; say(e, 'input'); say(e, 'change') } }
        } else if (go && !has('Alt') && has('Meta') !== has('Control')) { const key = k.toLowerCase(); if (key === 'z') d.execCommand(has('Shift') ? 'redo' : 'undo'); else if (!has('Shift')) edit = EDITS[key] || null }
        active().dispatchEvent(new KeyboardEvent('keyup', o)); return edit };

      // Sıradaki iki çizim karesi; sayfa çizilmiyorsa kısa bir süre. Sonuçlar olaydan hemen sonra değil, sayfa işini bitirince okunur.
      const settled = () => new Promise(r => { let done = false; const end = () => { if (!done) { done = true; setTimeout(r, 0) } }; setTimeout(end, 250); requestAnimationFrame(() => requestAnimationFrame(end)) });
      // Eylemden önce `observe`, sonra `changes`: sayfanın eyleme tepki verip vermediği.
      let seen = null;
      const face = e => value(e) + '|' + states(e).join();
      const observe = e => { if (seen) seen.o.disconnect(); const s = {n: 0, add: 0, del: 0, focus: active(), e, face: e ? face(e) : ''}, take = l => { for (const m of l) { s.n++; s.add += m.addedNodes.length; s.del += m.removedNodes.length } };
        s.o = new MutationObserver(take); s.take = () => take(s.o.takeRecords()); for (const r of roots()) s.o.observe(r, {subtree: true, childList: true, attributes: true, characterData: true}); seen = s };
      // Araçların sayfadaki kendi izleri değişiklik sayılmaz.
      const aside = f => { if (seen) seen.take(); f(); if (seen) seen.o.takeRecords() };
      const changes = () => { if (!seen) return {}; const s = seen, now = active(); s.take(); const gone = !!s.e && !(s.e.isConnected && (shown(s.e) || isField(s.e)));
        return {mutations: s.n, added: s.add, removed: s.del, focus: now !== s.focus && now !== document.body ? info(now) : null, blurred: now !== s.focus && now === document.body, gone, altered: !!s.e && !gone && face(s.e) !== s.face, after: s.e && !gone ? info(s.e) : null} };

      const page = () => document.scrollingElement || document.documentElement;
      const spare = (b, x) => Math.max(0, x ? b.scrollWidth - b.clientWidth : b.scrollHeight - b.clientHeight);
      // Kaydırılacak yönde taşan ve o yönde kaydırılabilen kap. `overflow: hidden` sayfa betikle oynar ama kullanıcı için kaymaz.
      const flows = (e, x) => { if (spare(e, x) <= 1) return false; const of = n => getComputedStyle(n)[x ? 'overflowX' : 'overflowY'];
        if (e === page()) { const v = of(document.documentElement); return !/hidden|clip/.test(v === 'visible' && document.body ? of(document.body) : v) } return /auto|scroll|overlay/.test(of(e)) };
      const widest = (l, x) => l.filter(e => e !== page() && e !== document.body && flows(e, x) && shown(e)).sort((a, b) => b.clientWidth * b.clientHeight - a.clientWidth * a.clientHeight)[0];
      const boxOf = (at, x) => { for (let e = at; e; e = up(e)) { if (e === document.body || e === page()) break; if (flows(e, x)) return e;
          // Pencerenin başlığındaki öğe için pencerenin kendi kaydırılan bölümü.
          if (['dialog', 'alertdialog'].includes(role(e))) { const inner = widest(Array.from(e.querySelectorAll('*')), x); if (inner) return inner } }
        return flows(page(), x) ? page() : widest(all(), x) };
      const boxName = b => b === page() ? 'sayfa' : 'iç kap <' + tag(b) + (b.id ? '#' + b.id : b.classList[0] ? '.' + b.classList[0] : '') + '>' + (given(b) ? ' "' + cut(given(b), 60) + '"' : '');
      const at = (b, x) => Math.round(x ? b.scrollLeft : b.scrollTop);
      const moved = (b, x, from, back) => { const now = at(b, x), max = spare(b, x); return boxName(b) + ' — konum ' + now + '/' + max + ' px' + (now !== from ? ' (önce ' + from + ')' : (back ? now <= 0 : now >= max - 1) ? '; zaten ' + (back ? 'başında' : 'sonunda') : '; konum değişmedi') };
      const sideways = d => d === 'left' || d === 'right', backwards = d => d === 'up' || d === 'left';
      const scroll = async (t, dir, amount) => { const x = sideways(dir), back = backwards(dir);
        if (t && !dir) { const b = boxOf(up(t.at), false) || page(), from = at(b, false); observe(t.e); t.at.scrollIntoView({block: 'center', inline: 'nearest', behavior: 'instant'}); await settled(); const now = at(b, false);
          return {status: 'ok', target: info(t.e), text: boxName(b) + ' — konum ' + now + '/' + spare(b, false) + ' px' + (now !== from ? ' (önce ' + from + ')' : ''), ...changes()} }
        const b = t ? boxOf(t.at, x) : flows(page(), x) ? page() : widest(all(), x); if (!b) return {status: 'noscroll', target: t && info(t.e)};
        const from = at(b, x), step = (amount || Math.round((x ? b.clientWidth : b.clientHeight) * 0.8)) * (back ? -1 : 1); observe(t && t.e);
        b.scrollBy({top: x ? 0 : step, left: x ? step : 0, behavior: 'instant'}); await settled(); return {status: 'ok', target: t && info(t.e), text: moved(b, x, from, back), ...changes()} };
      // Gerçek tekerlek olayının gönderileceği nokta; `wheeled` sonrasında kabın yeni konumunu söyler.
      let wheel = null;
      const aimWheel = async (t, dir) => { const x = sideways(dir); if (t && !onScreen(middle(t.at), t.at)) { t.at.scrollIntoView({block: 'center', inline: 'nearest', behavior: 'instant'}); await settled() }
        const p = t ? outer(middle(t.at), t.at) : {x: innerWidth / 2, y: innerHeight / 2}, b = boxOf(t ? t.at : document.elementFromPoint(p.x, p.y), x); if (!b) return {status: 'noscroll', target: t && info(t.e)};
        wheel = {b, x, from: at(b, x), back: backwards(dir), e: t && t.e}; observe(t && t.e); return {status: 'ok', px: p.x, py: p.y, amount: Math.round((x ? b.clientWidth : b.clientHeight) * 0.8)} };
      const wheeled = async () => { const w = wheel; for (let i = 0, last = null; i < 12; i++) { await settled(); const now = at(w.b, w.x); if (now === last) break; last = now }
        return {status: 'ok', target: w.e && info(w.e), text: moved(w.b, w.x, w.from, w.back), ...changes()} };

      // Önce tam ad, yoksa adın içinde geçen; ikisi de tek olmalı.
      const pick = (l, want, label) => { const exact = l.filter(o => label(o).some(s => fold(s) === fold(want))); return exact.length ? exact : l.filter(o => fold(label(o)[0]).includes(fold(want))) };
      const choose = async (t, want) => { const e = t.e; if (disabled(e)) return {status: 'disabled', target: info(e)};
        if (tag(e) !== 'select') return {status: 'custom', target: info(e), flag: e.getAttribute('aria-expanded') === 'true'};
        const l = pick(Array.from(e.options), want, o => [o.label, o.value]), items = (l.length ? l : Array.from(e.options)).slice(0, 40).map(o => ({role: 'option', name: norm(o.label), states: o.disabled ? ['disabled'] : []}));
        if (l.length !== 1) return {status: l.length ? 'many' : 'nooption', count: l.length, items, target: info(e)}; if (l[0].disabled) return {status: 'disabled', target: items[0]};
        observe(e); e.focus(); l[0].selected = true; say(e, 'input'); say(e, 'change'); await settled(); return {status: 'ok', target: info(e), items, ...changes()} };
      const option = want => { const visible = all().filter(e => OPTION.has(role(e)) && tag(e) !== 'option' && shown(e)), l = pick(visible, want, e => [name(e)]);
        return l.length === 1 ? {status: 'ok', target: info(l[0])} : l.length ? many(l) : {status: 'nooption', count: visible.length, items: visible.slice(0, 40).map(info)} };

      const inView = e => { const r = e.getBoundingClientRect(), w = view(e); return r.bottom > 0 && r.right > 0 && r.top < w.innerHeight && r.left < w.innerWidth };
      // Rolü olmayan ama tıklanabilen öğe. React dinleyicileri öznitelikte görünmez; imleç ve sekme sırası ele verir.
      const isClickable = e => { if (tag(e) === 'label' && e.control) return false; const p = e.parentElement; return e.hasAttribute('onclick') || /\bclick:/.test(e.getAttribute('jsaction') || '') || (e.hasAttribute('tabindex') && e.tabIndex >= 0) || (getComputedStyle(e).cursor === 'pointer' && !(p && getComputedStyle(p).cursor === 'pointer')) };
      const snapshot = (filter, limit, offscreen) => { const out = []; let count = 0;
        for (const e of all()) { const r = role(e), hidden = e.closest('[aria-hidden="true"],[inert]'), face = r === 'checkbox' || r === 'radio' ? proxy(e) : e; if (r === 'file' ? false : hidden || !shown(face)) continue;
          let kind = ACTIVE.has(r) || r === 'heading' || r === 'dialog' || r === 'alertdialog' || r === 'alert' || (r === 'iframe' && !frame(e));
          if (!kind && !(up(e) && ACTIVE.has(role(owner(up(e)))))) kind = isClickable(e);
          if (!kind || (tag(e) === 'option')) continue; const n = name(e), inner = () => Array.from(e.querySelectorAll('a[href],button,input,select,textarea,[role]')).filter(x => ACTIVE.has(role(x)));
          // Adsız kap yalnızca kendisi denetimse (içinde başka denetim ya da metin yoksa) ve satırı belliyse listelenir.
          if (!n && !ACTIVE.has(r) && r !== 'iframe' && (r === 'heading' || inner().length || !around(e, ''))) continue;
          // Yalnızca tıklama dinleyen kap, içindeki denetimle aynı şeyse ya da bütün bir bölümse listelenmez.
          if (!r && (n.length > 200 || (n && inner().some(x => name(x) === n)))) continue;
          const row = n ? '' : around(e, ''); if (filter && !fold(n + ' ' + value(e) + ' ' + row).includes(fold(filter))) continue;
          const away = r !== 'file' && !inView(face); if (away && !offscreen) continue;
          if (++count > limit) continue; const i = info(e); i.context = row; if (away) i.states.push('görüntü alanı dışında'); if (r === 'dialog' || r === 'alertdialog') i.name = cut(given(e) || i.name, 80); if (r === 'iframe') i.name = i.name || cut(String(e.src).split('?')[0], 120); out.push(i) }
        return {status: 'ok', items: out, count} };

      const present = q => q.text ? roots().some(r => fold(r.body ? r.body.innerText : Array.from(r.children).map(c => c.innerText ?? '').join(' ')).includes(fold(q.text))) : roots().some(r => Array.from(r.querySelectorAll(q.selector)).some(shown));
      // Salt okunur teşhis: sayfanın işlevlerini çağırmaz, çerezleri ve saklanan verileri okumaz, gizli değerleri göstermez.
      const box = e => { const r = e.getBoundingClientRect(); return [r.left, r.top, r.width, r.height].map(Math.round) };
      const spot = e => ({alan: boxName(e), konum: [Math.round(e.scrollLeft), Math.round(e.scrollTop)], gorunen: [e.clientWidth, e.clientHeight], icerik: [e.scrollWidth, e.scrollHeight]});
      const markup = e => { const c = e.cloneNode(true); for (const x of [c, ...c.querySelectorAll('*')]) { if (SKIP.has(tag(x)) && x !== c) { x.remove(); continue }
          if (tag(x) === 'input' && (x.type === 'hidden' || isSecret(x))) x.setAttribute('value', '••••');
          for (const a of Array.from(x.attributes)) if (/nonce|token|csrf|secret|srcdoc/i.test(a.name) || /^data:/i.test(a.value) || (/^(href|src|action)$/i.test(a.name) && a.value.includes('?'))) x.setAttribute(a.name, a.value.startsWith('data:') || !/^(href|src|action)$/i.test(a.name) ? '…' : a.value.split('?')[0] + '?…') } return c.outerHTML.replace(/\s+/g, ' ') };
      const inspect = (t, html) => { if (!t) { const frames = all().filter(e => tag(e) === 'iframe'), o = {gorunurluk: document.visibilityState, odakta: document.hasFocus(), durum: document.readyState, goruntuAlani: [innerWidth, innerHeight], pikselOrani: devicePixelRatio, ogeSayisi: all().length,
            sayfa: spot(page()), kaydirilanlar: all().filter(e => e !== page() && e !== document.body && shown(e) && (flows(e, false) || flows(e, true))).slice(0, 15).map(spot), cerceveler: frames.length, erisilemeyenCerceveler: frames.filter(e => !frame(e)).map(e => String(e.src).split('?')[0]).slice(0, 10)}; return {status: 'ok', text: JSON.stringify(o, null, 1)} }
        const e = t.e, c = getComputedStyle(e), css = {}; for (const k of ['display', 'visibility', 'opacity', 'position', 'zIndex', 'overflowX', 'overflowY', 'cursor', 'pointerEvents', 'backgroundColor']) css[k] = c[k];
        const p = middle(e), top = onScreen(p, e) ? e.getRootNode().elementFromPoint(p.x, p.y) : null;
        const o = {etiket: tag(e), kutu: box(e), gorunur: shown(e), devreDisi: disabled(e), ...spot(e), stil: css, ortasindaki: top ? (top === e ? 'kendisi' : boxName(top).replace('iç kap ', '')) : 'görüntü alanı dışında', kaydiranKap: (b => b ? boxName(b) : null)(boxOf(up(e), false)), cocuk: e.children.length};
        if (html) o.html = cut(markup(e), 6000); return {status: 'ok', target: info(e), text: JSON.stringify(o, null, 1)} };

      let last = 0, watchers = null;
      const watch = () => { last = performance.now(); if (watchers) return; const touch = () => { last = performance.now() };
        watchers = [new PerformanceObserver(touch), new MutationObserver(touch)]; watchers[0].observe({type: 'resource'}); watchers[1].observe(document, {subtree: true, childList: true, characterData: true}) };
      const unwatch = () => { (watchers || []).forEach(w => w.disconnect()); watchers = null };
      const quiet = () => { if (!watchers) watch(); return document.readyState === 'complete' ? performance.now() - last : 0 };
      return {find, info, aim, clicked, hover, set, prepare, reselect, submitField, typed, finish, count, arrived, press, submit, scroll, aimWheel, wheeled, observe, changes, settled, choose, option, snapshot, inspect, present, quiet, unwatch};
    })();
    const reply = async x => { const {e, at, ...rest} = await x; return JSON.stringify(rest) };

    """#

    /// `target` ile öğeyi bulur, `action` ile kullanır. Bulunamayan ya da birden çok eşleşen öğede hiçbir şey yapılmaz.
    static func onTarget(_ action: String) -> String { "const t = K.find(target); if (t.status !== 'ok') return reply(t); " + action }
}

/// Betiğin bir öğe için döndürdükleri.
struct PageElement: Decodable, Equatable {
    var ref: String?
    var role: String
    var name: String
    var value: String?
    var states: [String]
    /// Öğeyi saran, biraz daha geniş metin: hangi satırda olduğunu gösterir.
    var context: String?

    var line: String {
        var text = "\(role) \"\(name)\""
        if let ref { text += " [ref=\(ref)]" }
        if let value, !value.isEmpty { text += " değer=\"\(value)\"" }
        if !states.isEmpty { text += " (\(states.joined(separator: ", ")))" }
        if let context, !context.isEmpty { text += " — içinde: \"\(context)\"" }
        return text
    }
}

struct PageReply: Decodable {
    var status: String
    var target: PageElement?
    var items: [PageElement]?
    var count: Int?
    var flag: Bool?
    var text: String?
    var shift: Bool?
    var x: Int?
    var y: Int?
    /// Gerçek olayın gönderileceği nokta (CSS pikseli).
    var px: Double?
    var py: Double?
    var amount: Double?
    var mutations: Int?
    var added: Int?
    var removed: Int?
    /// Eylemden sonra odağın geçtiği öğe.
    var focus: PageElement?
    var blurred: Bool?
    /// Hedef eylemden sonra sayfadan kalktı ya da gizlendi.
    var gone: Bool?
    /// Hedefin değeri ya da durumu değişti.
    var altered: Bool?
    var after: PageElement?

    static let loaded = "Değişiklik: yeni sayfa yüklendi"

    var isReaction: Bool { (mutations ?? 0) > 0 || gone == true || altered == true || focus != nil || blurred == true }

    /// Sayfanın eyleme tepkisi: "tıklandı ama hiçbir şey olmadı" ayırt edilsin diye her eylemin sonucuna eklenir.
    /// `showsState` kapalıyken hedefin yeni hali sonuçta zaten yazılıdır.
    func reaction(sameAddress: Bool = true, showsState: Bool = true) -> String {
        var parts: [String] = []
        if let mutations, mutations > 0 { parts.append("\(mutations) DOM değişikliği (+\(added ?? 0) / −\(removed ?? 0) düğüm)") }
        if gone == true { parts.append("öğe artık görünmüyor") }
        if altered == true, let after { parts.append(showsState ? "öğenin yeni durumu: \(after.line)" : "öğenin değeri ya da durumu değişti") }
        if let focus { parts.append("odak: \(focus.line)") } else if blurred == true { parts.append("odak sayfaya döndü") }
        if parts.isEmpty { parts.append(sameAddress ? "yok (DOM, odak, değer ve adres aynı)" : "adres değişti") }
        return "Değişiklik: " + parts.joined(separator: "; ")
    }
}
