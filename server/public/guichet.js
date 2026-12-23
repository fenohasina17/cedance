// Guichet : faire une demande au service informatique et suivre sa résolution, sans compte.
// Chaque demande a un lien secret, retenu dans ce navigateur. Un lien reçu par e-mail ouvre
// toutes les demandes d'une adresse (valable 30 jours).
'use strict';

const $ = (s, root = document) => root.querySelector(s);
const NS = 'http://www.w3.org/2000/svg';
const PLACEHOLDERS = {
  ordinateur: 'Ex. : mon ordinateur ne démarre plus',
  imprimante: 'Ex. : l’imprimante du 2e étage n’imprime plus',
  reseau: 'Ex. : pas d’Internet dans mon bureau',
  logiciel: 'Ex. : Excel se ferme tout seul',
  compte: 'Ex. : j’ai oublié mon mot de passe',
  telephone: 'Ex. : mon poste ne sonne plus',
  materiel: 'Ex. : j’ai besoin d’un second écran',
  autre: 'Votre problème en une phrase',
};
const FACES = [['😞', 'Très mauvais'], ['😕', 'Mauvais'], ['😐', 'Correct'], ['🙂', 'Bien'], ['😄', 'Excellent']];
const STEPS = ['Reçue', 'Prise en charge', 'En cours', 'Réglée'];
const OK_EXT = /\.(png|jpe?g|gif|webp|heic|heif|pdf|txt|log)$/i;

let cfg = { name: 'Service informatique', mail: false, domains: [], maxFile: 10 * 1048576, categories: [] };
let list = [];
let lienEmail = null;
let files = [];
let highlight = null;
let timer = null;
const shown = new Map(); // id → signature de la carte affichée
const said = new Map(); // id → dernier état annoncé

// ---------- Petits outils ----------
const store = {
  get(k, d) { try { return JSON.parse(localStorage.getItem(`guichet.${k}`)) ?? d; } catch { return d; } },
  set(k, v) { try { if (v == null) localStorage.removeItem(`guichet.${k}`); else localStorage.setItem(`guichet.${k}`, JSON.stringify(v)); } catch { /* navigation privée */ } },
};
let mine = store.get('demandes', []).filter((m) => m && m.token);

function h(tag, props, ...kids) {
  const e = document.createElement(tag);
  for (const [k, v] of Object.entries(props || {})) {
    if (v == null || v === false) continue;
    if (k === 'class') e.className = v;
    else if (k.startsWith('on')) e.addEventListener(k.slice(2), v);
    else e.setAttribute(k, v === true ? '' : v);
  }
  e.append(...kids.flat(9).filter((x) => x != null && x !== false));
  return e;
}
function icon(id, cls = 'ic') {
  const s = document.createElementNS(NS, 'svg');
  s.setAttribute('class', cls);
  s.setAttribute('aria-hidden', 'true');
  const u = document.createElementNS(NS, 'use');
  u.setAttribute('href', `#i-${id}`);
  s.append(u);
  return s;
}
async function api(path, body, headers = {}) {
  let res;
  try {
    res = await fetch(path, body === undefined ? { headers: { Accept: 'application/json' } } : {
      method: 'POST', headers: { 'Content-Type': 'application/json', 'X-App': '1', ...headers }, body: JSON.stringify(body),
    });
  } catch {
    throw new Error('Pas de connexion au serveur. Vérifiez votre réseau et réessayez.');
  }
  const data = await res.json().catch(() => ({}));
  if (!res.ok) throw new Error(data.error || 'Le serveur ne répond pas. Réessayez dans un instant.');
  return data;
}
let toastTimer;
function toast(msg) {
  const t = $('#toast');
  t.textContent = msg;
  t.classList.add('on');
  clearTimeout(toastTimer);
  toastTimer = setTimeout(() => { t.classList.remove('on'); }, 5000);
}
function announce(msg) {
  const a = $('#announcer');
  a.textContent = '';
  setTimeout(() => { a.textContent = msg; }, 100);
}
const plural = (n, one, many) => `${n} ${n > 1 ? many : one}`;
const initials = (name) => name.split(/\s+/).filter(Boolean).slice(0, 2).map((w) => w[0].toUpperCase()).join('');
const firstName = (name) => name.split(/\s+/)[0];
const sizeTxt = (b) => (b < 1024 * 1024 ? `${Math.max(1, Math.round(b / 1024))} Ko` : `${(b / 1048576).toFixed(1).replace(/\.0$/, '').replace('.', ',')} Mo`);
const startOfDay = (d) => new Date(d.getFullYear(), d.getMonth(), d.getDate()).getTime();
function dayWord(d) {
  const diff = Math.round((startOfDay(d) - startOfDay(new Date())) / 864e5);
  if (diff === 0) return 'aujourd’hui';
  if (diff === 1) return 'demain';
  if (diff === -1) return 'hier';
  const opts = { weekday: 'long', day: 'numeric', month: 'long' };
  return `le ${d.toLocaleDateString('fr-FR', Math.abs(diff) < 7 ? { weekday: 'long' } : opts)}`;
}
const hour = (d) => `${d.getHours()} h ${String(d.getMinutes()).padStart(2, '0')}`.replace(/ h 00$/, ' h');
const at = (iso) => { const d = new Date(iso); return `${dayWord(d)} à ${hour(d)}`; };
const cap = (t) => t.charAt(0).toUpperCase() + t.slice(1);
// Heure prévue arrondie au quart d'heure suivant : « aujourd'hui », « vers 15 h 30 ».
function eta(iso) {
  const q = 15 * 6e4, d = new Date(Math.ceil(new Date(iso).getTime() / q) * q);
  return { day: dayWord(d), hour: `vers ${hour(d)}` };
}

// ---------- Validation accessible (aria-invalid suit :user-invalid) ----------
const linkError = (el, on) => {
  const id = el.dataset.error;
  if (!id) return;
  const ids = (el.getAttribute('aria-describedby') || '').split(/\s+/).filter((x) => x && x !== id);
  if (on) ids.push(id);
  if (ids.length) el.setAttribute('aria-describedby', ids.join(' '));
  else el.removeAttribute('aria-describedby');
};
const flagged = new WeakSet();
function syncAria(el) {
  if (!el.matches?.('input, textarea') || el.type === 'file' || el.closest('.hp')) return;
  if (el.matches(':user-invalid')) {
    el.setAttribute('aria-invalid', 'true');
    linkError(el, true);
    flagged.add(el);
  } else if (flagged.has(el) || el.getAttribute('aria-invalid') !== 'true') {
    el.setAttribute('aria-invalid', 'false');
    linkError(el, false);
    flagged.delete(el);
  }
}
// La bulle du navigateur reprend notre message en français ; on l'efface dès que la personne corrige.
const clearCustom = (el) => {
  if (!el.setCustomValidity) return;
  if (el.type === 'radio') el.form?.querySelectorAll(`input[name="${el.name}"]`).forEach((x) => x.setCustomValidity(''));
  else el.setCustomValidity('');
};
function watchValidity(root) {
  root.querySelectorAll('input, textarea').forEach((el) => syncAria(el));
  root.addEventListener('blur', (e) => syncAria(e.target), true);
  root.addEventListener('input', (e) => { clearCustom(e.target); if (e.target.hasAttribute('aria-invalid')) syncAria(e.target); });
  root.addEventListener('change', (e) => { clearCustom(e.target); syncAria(e.target); }, true);
  root.addEventListener('invalid', (e) => {
    const el = e.target, msg = el.dataset.error && document.getElementById(el.dataset.error)?.textContent;
    if (msg && !el.validity.customError) el.setCustomValidity(msg);
    syncAria(el);
  }, true);
}

// ---------- Navigation ----------
function route() {
  const hash = location.hash;
  let m = /^#lien=([\w-]{20,})/.exec(hash);
  if (m) {
    store.set('lien', m[1]);
    history.replaceState(null, '', '#suivi');
  }
  m = /^#demande=([\w-]{20,})/.exec(hash);
  if (m) {
    if (!mine.some((x) => x.token === m[1])) mine.unshift({ id: null, token: m[1] });
    store.set('demandes', mine);
    history.replaceState(null, '', '#suivi');
  }
  const known = mine.length || store.get('lien');
  const view = location.hash === '#nouvelle' || (location.hash !== '#suivi' && !known) ? 'new' : 'track';
  $('#view-new').hidden = view !== 'new';
  $('#view-track').hidden = view !== 'track';
  for (const [sel, v] of [['#tab-new', 'new'], ['#tab-track', 'track']]) {
    if (view === v) $(sel).setAttribute('aria-current', 'page');
    else $(sel).removeAttribute('aria-current');
  }
  document.title = `${view === 'new' ? 'Nouvelle demande' : 'Mes demandes'} — ${cfg.name}`;
  // Même sur le formulaire, on garde le compteur « Mes demandes » à jour.
  if (view === 'track' || known) refresh();
}

// ---------- Nouvelle demande ----------
function buildCategories() {
  const box = $('#cats');
  box.replaceChildren(...cfg.categories.map((c) => h('div', {},
    h('input', { class: 'vh', type: 'radio', name: 'category', id: `c-${c.id}`, value: c.id, required: true, 'data-error': 'e-cat' }),
    h('label', { for: `c-${c.id}`, class: 'tile' }, icon(c.id), c.label))));
  box.addEventListener('change', (e) => {
    $('#title').placeholder = PLACEHOLDERS[e.target.value] || PLACEHOLDERS.autre;
  });
}
function addFiles(list) {
  for (const f of list) {
    let file = f;
    if (files.length >= 5) { toast('5 fichiers au plus par demande.'); break; }
    if (/^image\.\w+$/.test(file.name) || !file.name) {
      const ext = (file.type.split('/')[1] || 'png').replace('jpeg', 'jpg');
      file = new File([file], `capture-${files.length + 1}.${ext}`, { type: file.type });
    }
    if (!OK_EXT.test(file.name)) { toast(`« ${file.name} » : joignez une image, un PDF ou un fichier texte.`); continue; }
    if (file.size > cfg.maxFile) { toast(`« ${file.name} » est trop lourd (${sizeTxt(cfg.maxFile)} au plus).`); continue; }
    if (!file.size) continue;
    files.push(file);
  }
  renderThumbs();
}
function renderThumbs() {
  const ul = $('#thumbs');
  ul.replaceChildren(...files.map((f, i) => {
    const pic = h('span', { class: 'doc' }, icon('file'));
    if (f.type.startsWith('image/') && !/heic|heif/i.test(f.type)) {
      const r = new FileReader();
      r.onload = () => { pic.replaceWith(h('img', { src: r.result, alt: '' })); };
      r.readAsDataURL(f);
    }
    return h('li', {}, pic,
      h('span', { class: 'name' }, f.name, h('br'), h('span', { class: 'size' }, sizeTxt(f.size))),
      h('button', { type: 'button', class: 'link danger', onclick: () => { files.splice(i, 1); renderThumbs(); $('#files').focus(); } },
        'Retirer', h('span', { class: 'vh' }, ` ${f.name}`)));
  }));
  $('#drop-hint').textContent = files.length ? ` — ${plural(files.length, 'fichier joint', 'fichiers joints')}` : ' — ou glissez-le ici, ou collez une capture (Ctrl+V)';
}
function setupFiles() {
  const input = $('#files'), drop = $('#drop');
  input.addEventListener('change', () => { addFiles([...input.files]); input.value = ''; });
  for (const t of ['dragenter', 'dragover']) drop.addEventListener(t, (e) => { e.preventDefault(); drop.classList.add('over'); });
  for (const t of ['dragleave', 'drop']) drop.addEventListener(t, () => drop.classList.remove('over'));
  drop.addEventListener('drop', (e) => { e.preventDefault(); addFiles([...e.dataTransfer.files]); });
  document.addEventListener('paste', (e) => {
    if ($('#view-new').hidden) return;
    const got = [...(e.clipboardData?.files || [])];
    if (!got.length) return;
    e.preventDefault();
    addFiles(got);
    toast(got.length > 1 ? 'Captures ajoutées.' : 'Capture ajoutée.');
  });
}
async function upload(token, f) {
  const res = await fetch(`/api/guichet/fichiers?name=${encodeURIComponent(f.name)}`, {
    method: 'POST', headers: { 'X-App': '1', 'X-Suivi': token, 'Content-Type': 'application/octet-stream' }, body: f,
  });
  if (!res.ok) throw new Error((await res.json().catch(() => ({}))).error || 'Envoi impossible');
}
function setupForm() {
  const f = $('#f-new'), btn = $('#send'), err = $('#form-error');
  const me = store.get('moi', {});
  for (const k of ['name', 'email', 'place']) if (me[k]) f.elements[k].value = me[k];
  watchValidity(f);
  f.addEventListener('submit', async (e) => {
    e.preventDefault();
    err.hidden = true;
    const d = Object.fromEntries(new FormData(f));
    const body = {
      name: d.name.trim(), email: d.email.trim(), place: d.place.trim(), category: d.category,
      title: d.title.trim(), details: d.details.trim(), urgency: Number(d.urgency || 2), site_web: d.site_web,
    };
    btn.disabled = true;
    btn.textContent = files.length ? 'Envoi de la demande et des fichiers…' : 'Envoi…';
    try {
      const r = await api('/api/guichet/demandes', body);
      store.set('moi', { name: body.name, email: body.email, place: body.place });
      if (r.id) {
        mine = [{ id: r.id, token: r.token }, ...mine.filter((m) => m.token !== r.token)].slice(0, 50);
        store.set('demandes', mine);
      }
      let failed = 0;
      for (const file of files) await upload(r.token, file).catch(() => { failed += 1; });
      files = [];
      renderThumbs();
      for (const k of ['title', 'details']) f.elements[k].value = '';
      f.querySelectorAll('input[name=category]').forEach((x) => { x.checked = false; });
      f.elements.urgency.value = '2';
      f.querySelectorAll('[aria-invalid]').forEach((x) => x.setAttribute('aria-invalid', 'false'));
      highlight = r.id;
      location.hash = '#suivi';
      toast(failed ? `Demande envoyée, mais ${plural(failed, 'fichier n’a', 'fichiers n’ont')} pas pu être joint(s).`
        : r.masked ? 'Demande envoyée ✓ Nous avons masqué ce qui ressemblait à un mot de passe : nous ne vous le demanderons jamais.'
          : 'Demande envoyée ✓ Voici son suivi.');
    } catch (x) {
      err.textContent = x.message;
      err.hidden = false;
      const field = /e-mail|adresse/i.test(x.message) ? f.elements.email : /nom/i.test(x.message) ? f.elements.name : null;
      if (field) { field.setAttribute('aria-invalid', 'true'); field.focus(); } else err.scrollIntoView({ block: 'center' });
    } finally {
      btn.disabled = false;
      btn.textContent = 'Envoyer ma demande';
    }
  });
}

// ---------- Suivi ----------
const tokenOf = (id) => mine.find((m) => m.id === id)?.token;
const accessOf = (d) => (tokenOf(d.id) ? { token: tokenOf(d.id) } : { lien: store.get('lien'), id: d.id });
const isOpen = (d) => d.state === 'new' || (d.state === 'taken' && (d.step < 3 || d.can_review));

function statusText(d) {
  if (d.state === 'cancelled') return 'annulée';
  if (d.state === 'closed') return 'close par l’équipe';
  if (d.state === 'new') return 'en attente d’un technicien';
  if (d.step === 3) return d.solved ? 'résolue' : `réglée par ${d.assignee}, donnez votre avis`;
  if (d.status === 'blocked') return `en pause chez ${d.assignee}`;
  if (d.ahead === 0 && d.status === 'doing') return `${d.assignee} y travaille en ce moment`;
  const e = d.eta ? eta(d.eta) : null;
  return `prise en charge par ${d.assignee}${e ? `, prévue ${e.day} ${e.hour}` : ''}`;
}

async function refresh() {
  clearTimeout(timer);
  const lien = store.get('lien');
  // Liens de suivi ouverts depuis un autre appareil : on retrouve le numéro de la demande.
  for (const m of mine.filter((x) => !x.id)) {
    const r = await api('/api/guichet/suivi', { tokens: [m.token] }).catch(() => null);
    if (r?.demandes[0]) m.id = r.demandes[0].id;
    else if (r) mine = mine.filter((x) => x !== m);
  }
  store.set('demandes', mine);
  if (!mine.length && !lien) { list = []; render(); return; }
  try {
    const r = await api('/api/guichet/suivi', { tokens: mine.map((m) => m.token), lien: lien || undefined });
    if (lien && r.lien === null) {
      store.set('lien', null);
      notice('Le lien reçu par e-mail a expiré. Vous pouvez en demander un nouveau en bas de la page.');
    }
    lienEmail = r.lien?.email || null;
    const before = new Map(list.map((d) => [d.id, statusText(d)]));
    list = r.demandes;
    for (const d of list) {
      const now = statusText(d);
      if (before.has(d.id) && before.get(d.id) !== now && said.get(d.id) !== now) announce(`Demande n° ${d.id} : ${now}.`);
      said.set(d.id, now);
    }
    render();
  } catch (x) {
    notice(x.message);
  } finally {
    if (!document.hidden) timer = setTimeout(refresh, 20000);
  }
}
function notice(msg) {
  const n = $('#track-notice');
  n.textContent = msg || '';
  n.hidden = !msg;
}

function render() {
  const open = list.filter(isOpen), rest = list.filter((d) => !isOpen(d));
  const toReview = list.filter((d) => d.can_review).length;
  const c = $('#count');
  c.hidden = !open.length;
  c.textContent = open.length;
  document.title = `${toReview ? `(${toReview}) ` : ''}${$('#view-new').hidden ? 'Mes demandes' : 'Nouvelle demande'} — ${cfg.name}`;
  const box = $('#list');
  if (!list.length) {
    shown.clear();
    box.replaceChildren(h('div', { class: 'card empty' },
      h('p', { class: 'avatar soft' }, icon('check', 'ic lg')),
      h('h2', {}, 'Aucune demande pour l’instant'),
      h('p', { class: 'mute' }, 'Quand vous signalez un problème, son suivi apparaît ici : qui s’en occupe et l’heure prévue.'),
      h('a', { class: 'btn pri', href: '#nouvelle' }, icon('plus'), 'Faire une demande')));
  } else {
    // On garde une carte telle quelle si rien n'a changé, ou si la personne est en train de donner son avis.
    const old = new Map([...box.querySelectorAll('article.card')].map((a) => [Number(a.dataset.id), a]));
    const node = (d) => {
      const sig = JSON.stringify(d) + (tokenOf(d.id) ? 't' : '');
      const prev = old.get(d.id);
      if (prev && (shown.get(d.id) === sig || prev.querySelector('form.review[data-dirty]'))) return prev;
      shown.set(d.id, sig);
      return card(d);
    };
    box.replaceChildren(...[
      open.length ? h('h2', { class: 'group-title' }, 'En cours') : null, open.map(node),
      rest.length ? h('h2', { class: 'group-title' }, 'Terminées') : null, rest.map(node),
    ].flat().filter(Boolean));
  }
  const rec = $('#recover');
  $('#recover-text').textContent = cfg.mail
    ? `Vos demandes sont retenues sur cet appareil${lienEmail ? ` et celles de ${lienEmail} sont affichées` : ''}. Sur un autre appareil, recevez par e-mail un lien vers toutes vos demandes.`
    : 'Vos demandes sont retenues sur cet appareil. Pour en suivre une ailleurs (sur votre téléphone par exemple), utilisez « Copier le lien de suivi » sur sa carte.';
  $('#f-recover').hidden = !cfg.mail;
  if (cfg.mail && !$('#r-email').value) $('#r-email').value = store.get('moi', {}).email || '';
  rec.hidden = false;
  if (highlight) {
    const a = $(`#d-${highlight}`);
    highlight = null;
    if (a) { a.classList.add('fresh'); a.scrollIntoView({ block: 'start', behavior: matchMedia('(prefers-reduced-motion: reduce)').matches ? 'auto' : 'smooth' }); }
  }
}

function card(d) {
  const tok = tokenOf(d.id);
  const a = h('article', { class: `card${isOpen(d) ? '' : ' done-card'}`, id: `d-${d.id}`, 'data-id': d.id, 'aria-labelledby': `dt-${d.id}` },
    h('p', { class: 'meta' }, icon(d.category, 'ic sm'), `${d.category_label} · n° ${d.id} · envoyée ${at(d.created_at)}`),
    h('h2', { id: `dt-${d.id}` }, d.title));
  if (d.state === 'new' || d.state === 'taken') a.append(stepper(d.solved ? STEPS.length : d.step));
  a.append(status(d));
  if (d.can_review) a.append(reviewForm(d));
  else if (d.review && d.solved) a.append(reviewShown(d.review));
  if (d.details || d.place || d.files) {
    a.append(h('details', { class: 'mine' }, h('summary', {}, 'Ce que vous avez écrit'),
      d.details ? h('p', {}, d.details) : null,
      h('p', { class: 'mute' }, [d.place, d.files ? plural(d.files, 'fichier joint', 'fichiers joints') : null].filter(Boolean).join(' · '))));
  }
  const acts = h('div', { class: 'actions' });
  if (tok && isOpen(d)) acts.append(h('button', { type: 'button', class: 'link', onclick: () => copyLink(tok) }, icon('link'), 'Copier le lien de suivi'));
  if (d.can_cancel) acts.append(h('button', { type: 'button', class: 'link danger', onclick: () => askCancel(d) }, 'Annuler la demande'));
  if (acts.childElementCount) a.append(acts);
  return a;
}
function stepper(step) {
  return h('ol', { class: 'steps', 'aria-label': 'Avancement' }, STEPS.map((s, i) =>
    h('li', { class: i < step ? 'done' : null, 'aria-current': i === step ? 'step' : null }, s,
      i < step ? h('span', { class: 'vh' }, ' (fait)') : null)));
}
function status(d) {
  const who = d.assignee;
  if (d.state === 'cancelled') return h('div', { class: 'who' }, h('span', { class: 'avatar stop' }, icon('pause')), h('p', { class: 'headline' }, 'Vous avez annulé cette demande.'));
  if (d.state === 'closed') {
    return h('div', { class: 'status' }, h('div', { class: 'who' }, h('span', { class: 'avatar stop' }, icon('check')),
      h('p', { class: 'headline' }, 'Demande close par l’équipe')), d.note ? h('blockquote', {}, d.note) : null);
  }
  if (d.state === 'new') {
    return h('div', { class: 'who' }, h('span', { class: 'avatar soft' }, icon('clock', 'ic lg')),
      h('div', {}, h('p', { class: 'headline' }, 'Bien reçue, un technicien va la prendre en charge'),
        h('p', { class: 'mute' }, d.waiting > 0 ? `${plural(d.waiting, 'demande', 'demandes')} à examiner avant la vôtre.` : 'Votre demande est la prochaine à être examinée.')));
  }
  if (d.step === 3) {
    if (d.solved) {
      return h('div', { class: 'who' }, h('span', { class: 'avatar ok' }, icon('check', 'ic lg')),
        h('div', {}, h('p', { class: 'headline' }, 'Problème résolu'), h('p', { class: 'mute' }, `Réglée par ${who} ${at(d.done_at)}.`)));
    }
    return h('div', { class: 'who' }, h('span', { class: 'avatar ok' }, icon('check', 'ic lg')),
      h('div', {}, h('p', { class: 'headline' }, `${who} a réglé votre demande`), h('p', { class: 'mute' }, `${cap(at(d.done_at))}. Tout fonctionne ? Dites-le-nous ci-dessous.`)));
  }
  // Prise en charge : qui, combien avant la sienne, à quelle heure.
  const box = h('div', { class: 'status' });
  const doing = d.status === 'doing' && d.ahead === 0;
  box.append(h('div', { class: 'who' }, h('span', { class: 'avatar', 'aria-hidden': 'true' }, initials(who)),
    h('div', {}, h('p', { class: 'headline' }, `${who} s’occupe de votre demande`),
      h('p', { class: 'mute' }, doing ? 'En cours de traitement en ce moment.' : d.status === 'blocked' ? 'En pause pour le moment.' : 'Votre demande est dans sa file.'))));
  let aheadDd, aheadSub, etaDd, etaSub;
  if (d.status === 'blocked') {
    aheadDd = h('dd', { class: 'paused' }, 'En pause');
    aheadSub = `${firstName(who)} attend quelque chose (pièce, accès…) et vous tiendra au courant.`;
    etaDd = h('dd', {}, 'À confirmer');
    etaSub = '';
  } else {
    if (doing) { aheadDd = h('dd', { class: 'now' }, 'C’est la vôtre'); aheadSub = `${firstName(who)} y travaille maintenant.`; }
    else if (d.ahead === 0) { aheadDd = h('dd', {}, 'Aucune'); aheadSub = 'Votre demande est la prochaine.'; }
    else { aheadDd = h('dd', {}, String(d.ahead)); aheadSub = `${d.ahead > 1 ? 'demandes' : 'demande'} à régler par ${firstName(who)} avant la vôtre.`; }
    const e = d.eta ? eta(d.eta) : null;
    etaDd = h('dd', {}, e ? e.hour : 'À confirmer');
    const day = e ? `${e.day[0].toUpperCase()}${e.day.slice(1)}` : '';
    // Heure annoncée par le technicien : on dit quand il passe, l'heure prévue est la fin estimée.
    etaSub = !e ? '' : d.manual && d.planned_at ? `${day}, ${firstName(who)} passe à ${hour(new Date(d.planned_at))}` : `${day}, estimation`;
  }
  box.append(h('dl', { class: 'facts' },
    h('div', {}, h('dt', {}, 'Avant la vôtre'), aheadDd, h('dd', { class: 'sub' }, aheadSub)),
    h('div', {}, h('dt', {}, 'Heure prévue'), etaDd, etaSub ? h('dd', { class: 'sub' }, etaSub) : null)));
  if (d.reopened) box.append(h('p', { class: 'note' }, icon('redo', 'ic sm'), ' Rouverte : vous nous avez signalé que le problème continuait.'));
  return box;
}

function reviewForm(d) {
  const id = d.id, who = firstName(d.assignee || 'l’équipe');
  const more = h('div', { class: 'more', hidden: true });
  const label = h('label', { for: `rc-${id}` }, `Un mot pour ${who} `, h('span', { class: 'opt' }, '(facultatif)'));
  const text = h('textarea', { id: `rc-${id}`, name: 'comment', maxlength: '2000', rows: '3', 'data-error': `rce-${id}` });
  const send = h('button', { type: 'submit', class: 'pri' }, 'Envoyer mon avis');
  const msg = h('p', { class: 'banner err-banner', role: 'alert', hidden: true });
  more.append(
    h('fieldset', { class: 'faces' }, h('legend', {}, 'Comment s’est passée l’intervention ?'),
      h('div', { class: 'opts' }, FACES.map(([emo, txt], i) => h('div', {},
        h('input', { class: 'vh', type: 'radio', name: 'rating', id: `rf-${id}-${i + 1}`, value: i + 1, required: true, 'data-error': `rfe-${id}` }),
        h('label', { for: `rf-${id}-${i + 1}`, class: 'face' }, h('span', { class: 'emo', 'aria-hidden': 'true' }, emo), txt)))),
      h('p', { class: 'err', id: `rfe-${id}` }, 'Choisissez un visage.')),
    h('div', { class: 'field' }, label, text, h('p', { class: 'err', id: `rce-${id}` }, 'Dites-nous ce qui ne fonctionne pas encore.')),
    msg, send);
  const form = h('form', { class: 'review', method: 'post', action: '/api/guichet/avis' },
    h('fieldset', { class: 'yesno' }, h('legend', {}, 'Le problème est-il résolu ?'),
      h('div', { class: 'opts' },
        h('div', {}, h('input', { class: 'vh', type: 'radio', name: 'solved', id: `ry-${id}`, value: 'oui', required: true }),
          h('label', { for: `ry-${id}`, class: 'choice yes' }, icon('check'), 'Oui, c’est résolu')),
        h('div', {}, h('input', { class: 'vh', type: 'radio', name: 'solved', id: `rn-${id}`, value: 'non', required: true }),
          h('label', { for: `rn-${id}`, class: 'choice no' }, 'Non, pas encore')))),
    more);
  form.addEventListener('input', () => { form.dataset.dirty = '1'; });
  form.addEventListener('change', (e) => {
    form.dataset.dirty = '1';
    if (e.target.name !== 'solved') return;
    const no = e.target.value === 'non';
    more.hidden = false;
    label.replaceChildren(no ? 'Qu’est-ce qui ne fonctionne pas encore ? ' : `Un mot pour ${who} `,
      no ? h('span', { class: 'req', 'aria-hidden': 'true' }, '*') : h('span', { class: 'opt' }, '(facultatif)'));
    text.required = no;
    if (!no) { text.setAttribute('aria-invalid', 'false'); linkError(text, false); }
    send.textContent = no ? 'Rouvrir ma demande' : 'Envoyer mon avis';
  });
  watchValidity(form);
  form.addEventListener('submit', async (e) => {
    e.preventDefault();
    const v = Object.fromEntries(new FormData(form));
    send.disabled = true;
    msg.hidden = true;
    try {
      await api('/api/guichet/avis', { ...accessOf(d), solved: v.solved === 'oui', rating: Number(v.rating), comment: v.comment.trim() });
      const solved = v.solved === 'oui';
      form.replaceWith(h('div', { class: `note${solved ? ' ok' : ''} thanks`, role: 'status', tabindex: '-1' },
        h('span', { class: 'emo', 'aria-hidden': 'true', style: 'font-size:28px' }, FACES[Number(v.rating) - 1][0]),
        h('p', {}, solved
          ? h('strong', {}, 'Merci pour votre avis ! ', h('span', { style: 'font-weight:400' }, `${who} en sera informé(e).`))
          : h('strong', {}, 'Votre demande est rouverte. ', h('span', { style: 'font-weight:400' }, `${who} a été prévenu(e) et va reprendre le problème.`)))));
      shown.delete(id);
      setTimeout(refresh, 3500);
    } catch (x) {
      msg.textContent = x.message;
      msg.hidden = false;
      send.disabled = false;
    }
  });
  return form;
}
function reviewShown(r) {
  return h('p', { class: 'note ok' }, h('span', { 'aria-hidden': 'true' }, `${FACES[r.rating - 1][0]} `),
    `Votre avis : ${FACES[r.rating - 1][1].toLowerCase()}`, r.comment ? ` — « ${r.comment} »` : '');
}

async function copyLink(tok) {
  const url = `${location.origin}/guichet#demande=${tok}`;
  try {
    await navigator.clipboard.writeText(url);
    toast('Lien copié. Ouvrez-le sur un autre appareil pour suivre la demande.');
  } catch {
    window.prompt('Copiez ce lien de suivi :', url);
  }
}
let toCancel = null;
function askCancel(d) {
  toCancel = d;
  $('#dlg-p').textContent = d.state === 'taken'
    ? `${d.assignee} ne s’en occupera plus. Faites-le si le problème s’est réglé tout seul.`
    : 'L’équipe ne la traitera pas. Faites-le si le problème s’est réglé tout seul.';
  $('#dlg-cancel').showModal();
}
function setupDialog() {
  const dlg = $('#dlg-cancel');
  dlg.addEventListener('close', async () => {
    const choice = dlg.returnValue;
    dlg.returnValue = '';
    const d = toCancel;
    toCancel = null;
    if (choice !== 'cancel' || !d) return;
    try {
      await api('/api/guichet/annuler', accessOf(d));
      toast(`Demande n° ${d.id} annulée.`);
      refresh();
    } catch (x) {
      toast(x.message);
    }
  });
}
function setupRecover() {
  const f = $('#f-recover'), done = $('#recover-done');
  watchValidity(f);
  f.addEventListener('submit', async (e) => {
    e.preventDefault();
    const btn = f.querySelector('button');
    btn.disabled = true;
    done.textContent = '';
    try {
      await api('/api/guichet/rappel', { email: f.elements.email.value.trim() });
      done.textContent = 'C’est envoyé. Si des demandes existent à cette adresse, un lien vient d’arriver dans votre boîte mail.';
    } catch (x) {
      done.textContent = x.message;
    } finally {
      btn.disabled = false;
    }
  });
}

// ---------- Démarrage ----------
async function start() {
  try {
    cfg = { ...cfg, ...(await api('/api/guichet/config')) };
  } catch (x) {
    toast(x.message);
  }
  $('#g-name').textContent = cfg.name;
  $('#h-email').textContent = cfg.domains.length ? `Votre adresse professionnelle (${cfg.domains.map((x) => `@${x}`).join(', ')}).` : '';
  $('#h-files').textContent = `Images, PDF ou texte, 5 fichiers au plus, ${sizeTxt(cfg.maxFile)} chacun.`;
  buildCategories();
  setupFiles();
  setupForm();
  setupDialog();
  setupRecover();
  addEventListener('hashchange', route);
  document.addEventListener('visibilitychange', () => {
    if (!document.hidden && !$('#view-track').hidden) refresh();
    else clearTimeout(timer);
  });
  route();
}
start();
