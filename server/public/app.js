const $ = (s, r = document) => r.querySelector(s);
const app = $('#app'), panel = $('#panel'), modal = $('#modal');
const esc = (v) => String(v ?? '').replace(/[&<>"']/g, (c) => `&#${c.charCodeAt(0)};`);
const STATUS = { todo: 'À faire', doing: 'En cours', blocked: 'Bloquée', done: 'Terminée' };
const PRIO = { 1: 'Basse', 2: 'Normale', 3: 'Haute', 4: 'Urgente' };
const HELP = { open: 'En attente de réponse', accepted: 'Aide en cours', declined: 'Ne peut pas aider', resolved: 'Close' };
const DAYS = [[1, 'Lun'], [2, 'Mar'], [3, 'Mer'], [4, 'Jeu'], [5, 'Ven'], [6, 'Sam'], [0, 'Dim']];
let drag = null, stale = false;
let S = null, D = null, openId = null, events = null;

// ---------- Réseau ----------
async function api(method, url, body, raw) {
  let r;
  try {
    r = await fetch(url, { method, headers: { 'X-App': '1', ...(body && !raw ? { 'Content-Type': 'application/json' } : {}) }, body: raw ? body : body && JSON.stringify(body) });
  } catch { throw new Error('Connexion au serveur impossible. Vérifiez le réseau puis réessayez.'); }
  const j = await r.json().catch(() => ({}));
  if (r.status === 401 && url !== '/api/login') { S = null; closeAll(); login(); }
  if (!r.ok) throw new Error(j.error || 'Une erreur est survenue. Réessayez.');
  return j;
}
let toastTimer;
function toast(m) {
  const t = $('#toast');
  t.textContent = m; t.popover = 'manual';
  try { t.hidePopover(); t.showPopover(); } catch { /* navigateur ancien */ }
  t.classList.add('on'); clearTimeout(toastTimer);
  toastTimer = setTimeout(() => { t.classList.remove('on'); try { t.hidePopover(); } catch { /* idem */ } }, 4500);
}
async function act(fn, ok) {
  try { const r = await fn(); if (ok) toast(ok); await refresh(); return r; } catch (e) { toast(e.message); return null; }
}
const closeAll = () => { if (panel.open) panel.close(); if (modal.open) modal.close(); };

// ---------- Formats ----------
const user = (id) => S.users.find((u) => u.id === id) || { name: 'Système' };
const first = (n) => n.split(' ')[0];
const initials = (n) => n.split(/\s+/).slice(0, 2).map((x) => x[0]).join('').toUpperCase();
const av = (id) => `<span class="av" title="${esc(user(id).name)}">${esc(initials(user(id).name))}</span>`;
const dur = (m) => { if (!m) return ''; const h = Math.floor(m / 60), r = m % 60; return h ? `${h} h${r ? ` ${String(r).padStart(2, '0')}` : ''}` : `${r} min`; };
const dLocal = (s) => new Date(`${s}T00:00`);
const dayDiff = (s) => Math.round((dLocal(s) - dLocal(S.today)) / 864e5);
const dueText = (t) => {
  if (!t.due) return '';
  const n = dayDiff(t.due), d = dLocal(t.due).toLocaleDateString('fr-FR', { day: 'numeric', month: 'short' });
  if (t.status === 'done') return `<span>${d}</span>`;
  if (n < 0) return `<span class="late">En retard de ${-n} j</span>`;
  return `<span>${n === 0 ? 'Aujourd’hui' : n === 1 ? 'Demain' : d}</span>`;
};
const when = (s) => new Date(s).toLocaleString('fr-FR', { day: 'numeric', month: 'short', hour: '2-digit', minute: '2-digit' });
const size = (n) => (n > 1048576 ? `${(n / 1048576).toFixed(1).replace('.', ',')} Mo` : `${Math.max(1, Math.round(n / 1024))} Ko`);
const sig = (p) => `<span class="sig ${p === 4 ? 'u' : ''}" role="img" aria-label="Priorité ${PRIO[p].toLowerCase()}" title="Priorité ${PRIO[p].toLowerCase()}">${[1, 2, 3, 4].map((i) => `<i class="${i <= p ? 'on' : ''}"></i>`).join('')}</span>`;
const bar = (n, c = '') => `<span class="bar ${n >= 100 ? 'full' : ''} ${c}"><i style="width:${Math.min(100, n)}%"></i></span>`;
const opts = (list, sel) => list.map(([v, l]) => `<option value="${esc(v)}" ${String(v) === String(sel ?? '') ? 'selected' : ''}>${esc(l)}</option>`).join('');
const activeUsers = () => S.users.filter((u) => u.active);
const projName = (id) => S.projects.find((p) => p.id === id)?.name;
const kind = (t) => (t.project_id ? projName(t.project_id) : t.routine_id ? 'Quotidienne' : '');
const admin = () => S.me.role === 'admin';
const left = (t) => Math.round(t.minutes * (100 - t.progress) / 100);
const ico = {
  jour: '<path d="M4 6h16v14H4zM4 10h16M8 3v4M16 3v4M9 15l2 2 4-4"/>', tableau: '<path d="M4 4h4v16H4zM10 4h4v10h-4zM16 4h4v13h-4z"/>',
  projets: '<path d="M3 6h7l2 3h9v11H3z"/>', equipe: '<circle cx="9" cy="8" r="3.5"/><path d="M2.5 20c0-4 3-6 6.500-6s6.500 2 6.500 6M16 5a3.500 3.500 0 010 6.500M18 14.500c2.300.8 3.500 2.700 3.500 5.500"/>',
  compte: '<circle cx="12" cy="8" r="4"/><path d="M4 21c0-4.500 3.500-7 8-7s8 2.500 8 7"/>',
};
const svg = (n) => `<svg viewBox="0 0 24 24" aria-hidden="true">${ico[n]}</svg>`;

// ---------- Connexion ----------
function login() {
  events?.close(); events = null;
  app.innerHTML = `<div class="login"><aside><h1>Tâches d’équipe</h1><svg viewBox="0 0 380 200" aria-hidden="true"><g fill="#ffb8a3"><rect y="140" width="80" height="60" rx="6"/><rect x="100" y="100" width="80" height="100" rx="6"/><rect x="200" y="50" width="80" height="150" rx="6"/></g><rect x="300" width="80" height="200" rx="6" fill="#ff5a36"/></svg></aside>
  <form id="flogin"><h2>Connexion</h2><label>E-mail<input id="lm" name="email" type="email" autocomplete="username" required></label>
  <label>Mot de passe<input id="lp" name="password" type="password" autocomplete="current-password" required></label>
  <button class="pri">Se connecter</button><p class="mute sm">Mot de passe oublié ? Demandez au responsable de le réinitialiser.</p></form></div>`;
}
function forcePassword() {
  app.innerHTML = `<div class="login"><aside><h1>Bienvenue, ${esc(first(S.me.name))}</h1></aside><form id="fpass"><h2>Choisissez votre mot de passe</h2>${passFields()}<button class="pri">Enregistrer</button></form></div>`;
}
const passFields = () => `<input type="text" autocomplete="username" value="${esc(S.me.email)}" hidden><label>Mot de passe actuel<input name="current" type="password" autocomplete="current-password" required></label>
<label>Nouveau mot de passe (10 caractères minimum)<input name="password" type="password" autocomplete="new-password" minlength="10" required></label>`;

// ---------- Données ----------
let loading = null, again = false;
function refresh() {
  if (loading) { again = true; return loading; }
  loading = (async () => {
    do {
      again = false;
      S = await api('GET', '/api/boot');
      if (S.me.must_change) { forcePassword(); return; }
      if (openId) {
        try { D = await api('GET', `/api/tasks/${openId}`); } catch { D = null; if (panel.open) { panel.close(); toast('Cette tâche n’existe plus.'); } }
      }
    } while (again);
    render(); if (D && panel.open) renderPanel();
  })().finally(() => { loading = null; });
  return loading;
}
function listen() {
  if (events) return;
  events = new EventSource('/api/events');
  let t, seen = false;
  const go = () => { clearTimeout(t); t = setTimeout(() => refresh().catch(() => {}), 250); };
  events.onmessage = go;
  events.onopen = () => { if (seen) go(); seen = true; }; // rattrapage après une coupure
}

// ---------- Pages ----------
const VIEWS = { jour: 'Ma journée', tableau: 'Tableau', projets: 'Projets et routines', equipe: 'Équipe', compte: 'Mon compte' };
const SHORT = { jour: 'Journée', tableau: 'Tableau', projets: 'Projets', equipe: 'Équipe', compte: 'Compte' };
let view = 'jour';
let F = { who: '', prio: '', type: '', text: '' };
try { F = { ...F, ...JSON.parse(localStorage.getItem('filtres') || '{}'), text: '' }; } catch { /* stockage indisponible */ }

function render() {
  if (drag) { stale = true; return; } // une carte est en cours de déplacement
  if (!$('.shell')) {
    app.innerHTML = `<div class="shell"><nav aria-label="Navigation principale"><div class="brand"><img src="/icon.svg" alt="">Tâches d’équipe</div><div id="links" style="display:contents"></div></nav>
    <main><header><h1 id="ttl"></h1><div class="row"><button class="bell" data-act="notifs" id="bell"></button><button class="pri" data-act="new">Nouvelle tâche</button></div></header><div class="body" id="body"></div></main></div>`;
  }
  const mineHelp = S.help.filter((h) => h.to_id === S.me.id && h.status === 'open').length;
  $('#links').innerHTML = Object.keys(VIEWS).map((v) => `<a href="#${v}" class="${v === 'compte' ? 'me' : ''}" ${v === view ? 'aria-current="page"' : ''}>${svg(v)}${SHORT[v]}${v === 'jour' && mineHelp ? `<span class="n" title="Demandes d’aide">${mineHelp}</span>` : ''}</a>`).join('');
  $('#ttl').textContent = VIEWS[view];
  $('#bell').innerHTML = `<svg viewBox="0 0 24 24" aria-hidden="true"><path d="M6 17V11a6 6 0 0112 0v6l2 2H4zM10 21h4"/></svg>${S.unread ? `<b>${S.unread}</b>` : ''}`;
  $('#bell').setAttribute('aria-label', `Alertes, ${S.unread} non lue${S.unread > 1 ? 's' : ''}`);
  // Ne pas redessiner sous les doigts : un champ actif de la page garde sa saisie.
  const b = $('#body'), a = document.activeElement;
  if (b.contains(a) && a.id === 'ftext' && $('#board')) { drawBoard(); return; }
  if (b.contains(a) && a.matches('input:not([type=checkbox])')) return;
  const focus = b.contains(a) && a.id;
  const scroll = $('#board')?.scrollLeft;
  b.innerHTML = { jour: vDay, tableau: vBoard, projets: vProjects, equipe: vTeam, compte: vAccount }[view]();
  if (view === 'tableau') { drawBoard(); $('#board').scrollLeft = scroll || 0; }
  if (focus) document.getElementById(focus)?.focus();
}

const line = (t, showWho) => `<div class="t ${t.status === 'done' ? 'done' : ''}">
  <button class="tick" id="k${t.id}" data-act="tick" data-id="${t.id}" aria-pressed="${t.status === 'done'}" aria-label="${t.status === 'done' ? 'Rouvrir' : 'Terminer'} : ${esc(t.title)}"><svg viewBox="0 0 24 24"><path d="M5 13l5 5 9-11"/></svg></button>
  <button class="name" id="o${t.id}" data-act="open" data-id="${t.id}">${esc(t.title)}</button>
  <span class="pct">${bar(t.progress)}${t.progress} %</span>
  <span class="info">${sig(t.priority)}${dueText(t)}${t.minutes ? `<span>${dur(t.minutes)}</span>` : ''}${kind(t) ? `<span>${esc(kind(t))}</span>` : ''}${t.status === 'blocked' ? '<span class="tag hot">Bloquée</span>' : ''}${t.help ? '<span class="tag hot">Aide demandée</span>' : ''}${showWho ? `<span>${esc(user(t.assignee_id).name)}</span>` : ''}</span></div>`;

function vDay() {
  const mine = S.tasks.filter((t) => t.assignee_id === S.me.id);
  const doneToday = mine.filter((t) => t.status === 'done' && new Date(t.done_at).toDateString() === new Date().toDateString());
  const open = mine.filter((t) => t.status !== 'done');
  const now = open.filter((t) => (t.due && dayDiff(t.due) <= 0) || t.status !== 'todo');
  const next = open.filter((t) => !now.includes(t));
  const asks = S.help.filter((h) => h.to_id === S.me.id);
  const m = now.reduce((n, t) => n + left(t), 0);
  const list = (h, l, e) => `<section class="sec"><h2>${h}</h2>${l.length ? `<div class="list">${l.map((t) => line(t)).join('')}</div>` : e}</section>`;
  return `<div class="day"><div>
  ${asks.length ? `<section class="sec"><h2>On vous demande de l’aide</h2>${asks.map((h) => { const t = S.tasks.find((x) => x.id === h.task_id); return `<div class="ask"><div><strong>${esc(user(h.from_id).name)}</strong> sur <button class="bare" data-act="open" data-id="${h.task_id}">${esc(t?.title || 'une tâche')}</button></div><blockquote>${esc(h.message)}</blockquote>${helpButtons(h)}</div>`; }).join('')}</section>` : ''}
  ${list('À traiter aujourd’hui', now, '<div class="empty"><p>Rien de prévu pour aujourd’hui.</p><button data-act="new">Ajouter une tâche</button></div>')}
  ${next.length ? list('Ensuite', next) : ''}${doneToday.length ? list('Terminées aujourd’hui', doneToday) : ''}</div>
  <aside class="load"><h2 style="margin:0">Charge du jour</h2><strong>${dur(m) || '0 h'}</strong>${bar(m / 4.8, m > 480 ? 'over' : '')}
  <p class="sm mute">${m > 480 ? `Soit ${dur(m - 480)} de plus qu’une journée de 8 h. Reportez une tâche ou demandez de l’aide.` : 'Temps restant estimé, sur une journée de 8 h.'}</p></aside></div>`;
}

function filtered() {
  const s = F.text.toLowerCase();
  return S.tasks.filter((t) => (!F.who || t.assignee_id === +F.who) && (!F.prio || t.priority === +F.prio)
    && (!F.type || (F.type === 'q' ? t.routine_id : F.type === 's' ? !t.routine_id && !t.project_id : t.project_id === +F.type))
    && (!s || `${t.title} ${t.description}`.toLowerCase().includes(s)));
}
function vBoard() {
  if (F.type && F.type !== 'q' && F.type !== 's' && !projName(+F.type)) F.type = '';
  if (F.who && !S.users.some((u) => u.id === +F.who)) F.who = '';
  return `<div class="filters"><input id="ftext" type="search" placeholder="Rechercher une tâche" aria-label="Rechercher une tâche" value="${esc(F.text)}">
  <select id="fwho" data-f="who" aria-label="Membre">${opts([['', 'Tous les membres'], ...activeUsers().map((u) => [u.id, u.name])], F.who)}</select>
  <select id="fprio" data-f="prio" aria-label="Priorité">${opts([['', 'Toutes les priorités'], ...[4, 3, 2, 1].map((p) => [p, PRIO[p]])], F.prio)}</select>
  <select id="ftype" data-f="type" aria-label="Type">${opts([['', 'Tous les types'], ['q', 'Quotidiennes'], ['s', 'Ponctuelles'], ...S.projects.filter((p) => !p.archived).map((p) => [p.id, `Projet : ${p.name}`])], F.type)}</select></div><div class="board" id="board"></div>`;
}
function drawBoard() {
  const all = filtered();
  $('#board').innerHTML = Object.keys(STATUS).map((s) => {
    const l = all.filter((t) => t.status === s);
    if (s === 'done') l.sort((a, b) => b.done_at.localeCompare(a.done_at));
    return `<section class="col" data-status="${s}"><h2>${STATUS[s]}<span>${l.length}</span></h2>${l.map((t) => `<button class="card" id="c${t.id}" draggable="${canWork(t)}" data-act="open" data-id="${t.id}"><b>${esc(t.title)}</b>
    ${t.help ? '<span><span class="tag hot">Aide demandée</span></span>' : ''}${t.progress && s !== 'done' ? `<span class="row sm">${bar(t.progress)}${t.progress} %</span>` : ''}
    <span class="foot">${sig(t.priority)}${dueText(t)}${t.minutes ? `<span>${dur(t.minutes)}</span>` : ''}${t.comments ? `<span>${t.comments} msg</span>` : ''}${t.files ? `<span>${t.files} fichier${t.files > 1 ? 's' : ''}</span>` : ''}${av(t.assignee_id)}</span></button>`).join('')}${s === 'done' ? '<p class="mute sm">30 derniers jours</p>' : ''}</section>`;
  }).join('');
}
const canWork = (t) => admin() || t.assignee_id === S.me.id || t.creator_id === S.me.id || S.help.some((h) => h.task_id === t.id && h.to_id === S.me.id && h.status === 'accepted');

function vProjects() {
  const live = S.projects.filter((p) => !p.archived), arch = S.projects.filter((p) => p.archived);
  const mine = (x) => admin() || x.creator_id === S.me.id;
  const row = (p) => `<div class="item"><div><h3>${esc(p.name)}</h3>${p.description ? `<p class="mute sm desc">${esc(p.description)}</p>` : ''}<p class="sm mute">${p.done} terminée${p.done > 1 ? 's' : ''} sur ${p.total}${p.due ? `, échéance le ${dLocal(p.due).toLocaleDateString('fr-FR')}` : ''}</p></div>
    <div class="row sm">${bar(p.progress)}${p.progress} %</div><div class="row">${p.archived ? '' : `<button data-act="showproj" data-id="${p.id}">Voir les tâches</button>`}${mine(p) ? `<button data-act="editproj" data-id="${p.id}">Modifier</button>` : ''}</div></div>`;
  return `<div class="row" style="margin-bottom:12px"><h2 style="margin:0">Projets</h2><button class="push" data-act="newproj">Nouveau projet</button></div>
  ${live.length ? `<div class="items">${live.map(row).join('')}</div>` : '<div class="empty sec"><p>Aucun projet. Créez-en un pour regrouper ses tâches et suivre son avancement.</p></div>'}
  <h2>Tâches quotidiennes</h2>${S.routines.length ? `<div class="items">${S.routines.map((r) => `<div class="item"><div class="row">${sig(r.priority)}<h3>${esc(r.title)}</h3></div><p class="sm mute">${esc(user(r.assignee_id).name)}, ${DAYS.filter(([d]) => r.days.includes(d)).map((d) => d[1].toLowerCase()).join(' ')}${r.minutes ? `, ${dur(r.minutes)}` : ''}</p>${mine(r) ? `<button data-act="stoproutine" data-id="${r.id}">Arrêter</button>` : '<span></span>'}</div>`).join('')}</div>` : '<div class="empty sec"><p>Aucune tâche quotidienne. Une tâche quotidienne se recrée toute seule les jours choisis.</p></div>'}
  ${arch.length ? `<details><summary>Projets archivés (${arch.length})</summary><div class="items">${arch.map(row).join('')}</div></details>` : ''}`;
}

function vTeam() {
  const rows = activeUsers().map((u) => {
    const l = S.tasks.filter((t) => t.assignee_id === u.id && t.status !== 'done');
    return { u, l, m: l.reduce((n, t) => n + left(t), 0), late: l.filter((t) => t.due && dayDiff(t.due) < 0).length, blocked: l.filter((t) => t.status === 'blocked').length, help: S.help.filter((h) => h.from_id === u.id && h.status === 'open').length };
  });
  const max = Math.max(1, ...rows.map((r) => r.m));
  const off = S.users.filter((u) => !u.active);
  return `<div class="row" style="margin-bottom:12px"><h2 style="margin:0">Charge restante par membre</h2>${admin() ? '<button class="push" data-act="newuser">Ajouter un membre</button>' : ''}</div>
  <div class="items">${rows.map(({ u, l, m, late, blocked, help }) => `<div class="item"><div class="row" style="flex-wrap:nowrap">${av(u.id)}<div><h3>${esc(u.name)}</h3><p class="sm mute">${u.role === 'admin' ? 'Responsable, ' : ''}${l.length} tâche${l.length > 1 ? 's' : ''} ouverte${l.length > 1 ? 's' : ''}</p></div></div>
  <div><div class="row sm">${bar(m / max * 99)}${dur(m) || '0 h'}</div><div class="row sm">${late ? `<span class="late">${late} en retard</span>` : ''}${blocked ? `<span class="tag hot">${blocked} bloquée${blocked > 1 ? 's' : ''}</span>` : ''}${help ? '<span class="tag hot">Attend de l’aide</span>' : ''}</div></div>
  <div class="row"><button data-act="showuser" data-id="${u.id}">Voir les tâches</button>${admin() && u.id !== S.me.id ? `<button data-act="edituser" data-id="${u.id}">Gérer</button>` : ''}</div></div>`).join('')}</div>
  ${admin() && off.length ? `<details><summary>Comptes désactivés (${off.length})</summary><div class="items">${off.map((u) => `<div class="item"><h3>${esc(u.name)}</h3><span class="mute sm">${esc(u.email)}</span><button data-act="activate" data-id="${u.id}">Réactiver</button></div>`).join('')}</div></details>` : ''}`;
}

function vAccount() {
  return `<div style="max-width:440px;display:grid;gap:28px"><div><h2>${esc(S.me.name)}</h2><p class="mute">${esc(S.me.email)}</p></div>
  <div><h2>Alertes</h2>${S.mail ? `<label class="chk"><input type="checkbox" id="mailon" ${S.me.mail_on ? 'checked' : ''}>Recevoir aussi mes alertes par e-mail</label>` : '<p class="mute">L’envoi par e-mail n’est pas encore configuré sur le serveur. Les alertes s’affichent dans l’application.</p>'}${admin() && S.mail ? '<button data-act="mailtest" style="margin-top:8px">M’envoyer un e-mail de test</button>' : ''}</div>
  <form id="fpass"><h2 style="margin:0">Mot de passe</h2><div style="display:grid;gap:14px">${passFields()}</div><button style="margin-top:14px">Changer le mot de passe</button></form>
  <div><button data-act="logout">Se déconnecter</button></div></div>`;
}

// ---------- Panneau d'une tâche ----------
const helpButtons = (h) => {
  const b = [];
  if (h.to_id === S.me.id && h.status === 'open') b.push(`<button class="pri" data-act="help" data-s="accepted" data-id="${h.id}">Je t’aide</button><button data-act="help" data-s="declined" data-id="${h.id}">Je ne peux pas</button>`);
  else if (['open', 'accepted'].includes(h.status) && (h.to_id === S.me.id || h.from_id === S.me.id || admin())) b.push(`<button data-act="help" data-s="resolved" data-id="${h.id}">${h.status === 'accepted' ? 'Problème résolu' : 'Annuler la demande'}</button>`);
  return b.length ? `<div class="row">${b.join('')}</div>` : '';
};
const durFields = (m, id) => {
  const u = m && m % 480 === 0 ? 480 : m && m % 60 === 0 ? 60 : m ? 1 : 60;
  return `<fieldset><legend>Durée prévue</legend><div class="dur"><input id="${id}n" name="dn" type="number" min="0" max="1000" step="any" value="${m ? m / u : ''}" aria-label="Durée"><select id="${id}u" name="du" aria-label="Unité">${opts([[1, 'minutes'], [60, 'heures'], [480, 'jours (8 h)']], u)}</select></div></fieldset>`;
};
const readDur = (f) => Math.round((parseFloat(f.dn.value) || 0) * f.du.value);

async function openTask(id) {
  openId = +id;
  try { D = await api('GET', `/api/tasks/${openId}`); } catch (e) { openId = null; toast(e.message); return; }
  panel.innerHTML = `<div class="top"><span class="mute sm" id="ptype"></span><button class="push" data-act="close">Fermer</button></div><div id="pmain"></div><section id="phelp"></section>
  <section><h2>Discussion</h2><div id="pmsg"></div><form id="fmsg"><textarea id="msg" name="body" maxlength="5000" placeholder="Écrire un message à l’équipe" aria-label="Votre message" required></textarea><button class="pri" style="justify-self:start">Envoyer</button></form></section>
  <section><h2>Pièces jointes</h2><div id="pfiles"></div><label class="drop" id="drop"><input type="file" id="finput" multiple>Déposez des fichiers ici ou cliquez pour choisir (${Math.round(S.maxFile / 1048576)} Mo maximum par fichier)</label></section>
  <section><details open><summary>Évolution</summary><ol class="hist" id="phist"></ol></details></section>`;
  renderPanel();
  if (!panel.open) panel.showModal();
  panel.scrollTop = 0;
  if (S.notifs.some((n) => n.task_id === openId && !n.read)) { await api('POST', '/api/notifs/read', { task: openId }).catch(() => {}); refresh().catch(() => {}); }
}
function renderPanel() {
  const { task: t, can } = D, a = document.activeElement;
  $('#ptype').textContent = kind(t) || 'Tâche ponctuelle';
  const main = $('#pmain');
  if (!(main.contains(a) && a.matches('input,textarea,select')) && !main.dataset.dirty) {
    const steps = `<fieldset><legend>Statut</legend><div class="steps">${Object.entries(STATUS).map(([k, l]) => `<button type="button" data-act="status" data-s="${k}" aria-pressed="${t.status === k}" ${can.work ? '' : 'disabled'}>${l}</button>`).join('')}</div></fieldset>
      <label>Avancement : <output id="pout">${t.progress} %</output><input type="range" id="prange" min="0" max="100" step="5" value="${t.progress}" ${can.work ? '' : 'disabled'}></label>`;
    const people = admin() ? activeUsers().map((u) => [u.id, u.name]) : [[S.me.id, S.me.name]];
    if (!people.some(([i]) => i === t.assignee_id)) people.push([t.assignee_id, user(t.assignee_id).name]);
    const projs = S.projects.filter((p) => !p.archived || p.id === t.project_id).map((p) => [p.id, p.name]);
    main.innerHTML = can.own ? `<form id="ftask"><input class="ttl" id="etitle" name="title" value="${esc(t.title)}" maxlength="200" required aria-label="Titre">${steps}
      <div class="grid2"><label>Assignée à<select id="ewho" name="assignee_id" ${admin() ? '' : 'disabled'}>${opts(people, t.assignee_id)}</select></label><label>Priorité<select id="eprio" name="priority">${opts([4, 3, 2, 1].map((p) => [p, PRIO[p]]), t.priority)}</select></label>
      ${durFields(t.minutes, 'e')}<label>Échéance<input id="edue" name="due" type="date" value="${esc(t.due)}" ${t.routine_id ? 'disabled' : ''}></label></div>
      ${t.routine_id ? '' : `<label>Projet<select id="eproj" name="project_id">${opts([['', 'Aucun projet'], ...projs], t.project_id)}</select></label>`}
      <label>Description<textarea id="edesc" name="description" maxlength="10000">${esc(t.description)}</textarea></label>
      <div class="row"><button class="pri" id="esave" hidden>Enregistrer les modifications</button><button type="button" class="bare danger push" data-act="deltask">Supprimer la tâche</button></div></form>`
      : `<div style="display:grid;gap:16px"><h2 class="ttl" style="margin:0">${esc(t.title)}</h2>${steps}<dl class="facts"><dt>Assignée à</dt><dd>${esc(user(t.assignee_id).name)}</dd><dt>Créée par</dt><dd>${esc(user(t.creator_id).name)}</dd><dt>Priorité</dt><dd>${sig(t.priority)} ${PRIO[t.priority]}</dd><dt>Durée prévue</dt><dd>${dur(t.minutes) || 'Non définie'}</dd><dt>Échéance</dt><dd>${dueText(t) || 'Aucune'}</dd></dl>${t.description ? `<p class="desc">${esc(t.description)}</p>` : ''}</div>`;
  }
  const hp = $('#phelp');
  if (!(hp.contains(a) && a.matches('textarea,input')) && !hp.dataset.dirty) {
    const busy = new Set(D.help.filter((h) => ['open', 'accepted'].includes(h.status)).map((h) => h.to_id));
    const free = activeUsers().filter((u) => u.id !== S.me.id && !busy.has(u.id));
    hp.hidden = !D.help.length && !can.help;
    hp.innerHTML = `<h2>Aide</h2>${D.help.map((h) => `<div class="hreq ${['open', 'accepted'].includes(h.status) ? 'live' : ''}"><div class="sm"><strong>${esc(user(h.from_id).name)}</strong> demande à <strong>${esc(user(h.to_id).name)}</strong>. ${HELP[h.status]}.</div><blockquote>${esc(h.message)}</blockquote>${helpButtons(h)}</div>`).join('')}
    ${can.help && t.status !== 'done' && free.length ? `<details id="askd"><summary>Demander de l’aide à un membre</summary><form id="fhelp" style="margin-top:12px"><fieldset><legend>À qui ?</legend><div>${free.map((u) => `<label class="chk"><input type="checkbox" name="to" value="${u.id}">${esc(u.name)}</label>`).join('')}</div></fieldset><label>Quelle est la difficulté ?<textarea id="hmsg" name="message" maxlength="2000" required></textarea></label><button class="pri" style="justify-self:start">Envoyer la demande</button></form></details>` : ''}`;
  }
  $('#pmsg').innerHTML = D.comments.length ? D.comments.map((c) => `<div class="msg">${av(c.user_id)}<div class="sm"><strong>${esc(user(c.user_id).name)}</strong> <span class="mute">${when(c.created_at)}</span></div><p>${esc(c.body)}</p></div>`).join('') : '<p class="mute" style="margin-bottom:12px">Aucun message pour l’instant.</p>';
  $('#pfiles').innerHTML = D.files.map((f) => { const ext = f.name.includes('.') ? f.name.split('.').pop().toLowerCase() : ''; const img = /^(png|jpe?g|gif|webp)$/.test(ext); return `<div class="file">${img ? `<a href="/api/files/${f.id}?voir" target="_blank" rel="noopener"><img src="/api/files/${f.id}?voir" alt="Aperçu de ${esc(f.name)}" loading="lazy"></a>` : `<span class="ext">${esc(ext.slice(0, 5) || '?')}</span>`}<div><a href="/api/files/${f.id}">${esc(f.name)}</a><div class="mute sm">${size(f.size)}, ${esc(user(f.user_id).name)}, ${when(f.created_at)}</div></div>${f.user_id === S.me.id || admin() ? `<button class="bare push" data-act="delfile" data-id="${f.id}" aria-label="Supprimer ${esc(f.name)}">Supprimer</button>` : ''}</div>`; }).join('');
  $('#phist').innerHTML = D.history.map((h) => `<li>${h.user_id ? `${esc(user(h.user_id).name)} ` : ''}${esc(h.text)}<time>${when(h.created_at)}</time></li>`).join('');
}
const patch = (b) => act(() => api('PATCH', `/api/tasks/${openId}`, b));
async function upload(list) {
  const id = openId;
  for (const f of list) {
    if (f.size > S.maxFile) { toast(`${f.name} dépasse la taille maximum.`); continue; }
    toast(`Envoi de ${f.name}…`);
    try { await api('POST', `/api/tasks/${id}/files?name=${encodeURIComponent(f.name)}`, f, true); toast(`${f.name} ajouté.`); } catch (e) { toast(e.message); }
  }
  refresh().catch(() => {});
}

// ---------- Fenêtres ----------
const show = (html) => { modal.innerHTML = html; if (!modal.open) modal.showModal(); };
const foot = (l) => `<div class="row"><button class="pri">${l}</button><button type="button" data-act="cancel">Annuler</button></div>`;
function confirmBox(title, msg, label, fn) {
  show(`<form id="fconfirm"><h2 style="margin:0">${esc(title)}</h2><p>${esc(msg)}</p>${foot(label)}</form>`);
  $('#fconfirm').onsubmit = (e) => { e.preventDefault(); modal.close(); fn(); };
}
function newTask() {
  const projs = S.projects.filter((p) => !p.archived);
  show(`<form id="fnew"><h2 style="margin:0">Nouvelle tâche</h2>
  <div class="kind" role="group" aria-label="Type de tâche">${[['s', 'Ponctuelle'], ['q', 'Quotidienne'], ['p', 'Projet']].map(([k, l]) => `<button type="button" data-act="kind" data-k="${k}" aria-pressed="${k === 's'}">${l}</button>`).join('')}</div>
  <label>Titre<input id="ntitle" name="title" maxlength="200" required autofocus></label>
  <fieldset data-for="q" hidden><legend>Se répète chaque</legend><div class="days">${DAYS.map(([d, l]) => `<label><input type="checkbox" name="days" value="${d}" ${d >= 1 && d <= 5 ? 'checked' : ''}><span>${l}</span></label>`).join('')}</div></fieldset>
  <label data-for="p" hidden>Projet<select id="nproj" name="project_id">${projs.length ? opts(projs.map((p) => [p.id, p.name])) : ''}<option value="new">Nouveau projet…</option></select></label>
  <label data-for="np" hidden>Nom du nouveau projet<input id="npname" name="pname" maxlength="120"></label>
  <div class="grid2"><label>Assignée à<select id="nwho" name="assignee_id" ${admin() ? '' : 'disabled'}>${opts(admin() ? activeUsers().map((u) => [u.id, u.name]) : [[S.me.id, S.me.name]], S.me.id)}</select></label>
  <label>Priorité<select id="nprio" name="priority">${opts([4, 3, 2, 1].map((p) => [p, PRIO[p]]), 2)}</select></label>${durFields(0, 'n')}<label data-for="due">Échéance<input id="ndue" name="due" type="date" value="${S.today}"></label></div>
  <label>Description<textarea id="ndesc" name="description" maxlength="10000"></textarea></label>${foot('Créer la tâche')}</form>`);
  modal.dataset.k = 's';
}
function kindUi() {
  const k = modal.dataset.k, np = k === 'p' && $('#nproj').value === 'new';
  for (const b of modal.querySelectorAll('[data-k]')) b.setAttribute('aria-pressed', b.dataset.k === k);
  for (const e of modal.querySelectorAll('[data-for]')) e.hidden = !{ q: k === 'q', p: k === 'p', np, due: k !== 'q' }[e.dataset.for];
  $('#npname').required = np;
}
function projForm(p) {
  show(`<form id="fproj" data-id="${p?.id || ''}"><h2 style="margin:0">${p ? 'Modifier le projet' : 'Nouveau projet'}</h2><label>Nom<input id="pn" name="name" maxlength="120" required value="${esc(p?.name)}"></label>
  <label>Description<textarea id="pd" name="description" maxlength="5000">${esc(p?.description)}</textarea></label><label>Échéance<input id="pdue" type="date" name="due" value="${esc(p?.due)}"></label>
  ${p ? `<label class="chk"><input type="checkbox" name="archived" ${p.archived ? 'checked' : ''}>Projet archivé</label>` : ''}${foot('Enregistrer')}</form>`);
}
function userForm(u) {
  show(u ? `<div style="display:grid;gap:14px"><h2 style="margin:0">${esc(u.name)}</h2><p class="mute">${esc(u.email)}</p>
    <button data-act="role" data-id="${u.id}">${u.role === 'admin' ? 'Retirer le rôle de responsable' : 'Nommer responsable'}</button><button data-act="resetpw" data-id="${u.id}">Réinitialiser le mot de passe</button>
    <button class="danger" data-act="deactivate" data-id="${u.id}">Désactiver le compte</button><button data-act="cancel">Fermer</button></div>`
    : `<form id="fuser"><h2 style="margin:0">Ajouter un membre</h2><label>Nom<input id="un" name="name" maxlength="80" required></label><label>E-mail<input id="ue" name="email" type="email" required></label>
    <label>Rôle<select id="ur" name="role">${opts([['member', 'Membre'], ['admin', 'Responsable']], 'member')}</select></label>${foot('Créer le compte')}</form>`);
}
const showPw = (name, pw) => show(`<div style="display:grid;gap:14px"><h2 style="margin:0">Mot de passe provisoire</h2><p>Transmettez-le à ${esc(name)}. Il ne sera plus affiché et devra être changé à la première connexion.</p><p class="code">${esc(pw)}</p><button class="pri" data-act="cancel">C’est noté</button></div>`);

// ---------- Événements ----------
const actions = {
  new: newTask, cancel: () => modal.close(), close: () => panel.close(),
  open: (b) => { if (modal.open) modal.close(); openTask(b.dataset.id); },
  kind: (b) => { modal.dataset.k = b.dataset.k; kindUi(); },
  tick: (b) => { const t = S.tasks.find((x) => x.id === +b.dataset.id); act(() => api('PATCH', `/api/tasks/${t.id}`, { status: t.status === 'done' ? 'doing' : 'done' })); },
  status: (b) => patch({ status: b.dataset.s }),
  help: (b) => act(() => api('PATCH', `/api/help/${b.dataset.id}`, { status: b.dataset.s })),
  deltask: () => { const id = openId; confirmBox('Supprimer la tâche ?', 'La discussion et les pièces jointes seront aussi supprimées. Cette action est définitive.', 'Supprimer', () => act(async () => { await api('DELETE', `/api/tasks/${id}`); openId = null; D = null; panel.close(); }, 'Tâche supprimée.')); },
  delfile: (b) => confirmBox('Supprimer le fichier ?', 'Cette action est définitive.', 'Supprimer', () => act(() => api('DELETE', `/api/files/${b.dataset.id}`))),
  notifs: () => {
    const l = S.notifs;
    show(`<div><div class="row"><h2 style="margin:0">Alertes</h2><button class="push" data-act="cancel">Fermer</button></div>${l.length ? l.map((n) => `<button class="nt ${n.read ? '' : 'new'}" ${n.task_id ? `data-act="open" data-id="${n.task_id}"` : 'data-act="cancel"'}>${esc(n.text)}<span class="mute sm">${when(n.created_at)}</span></button>`).join('') : '<p class="mute" style="padding:20px 0">Aucune alerte.</p>'}</div>`);
    if (S.unread) api('POST', '/api/notifs/read', {}).then(refresh).catch(() => {});
  },
  showproj: (b) => { F = { who: '', prio: '', text: '', type: b.dataset.id }; saveF(); location.hash = 'tableau'; },
  showuser: (b) => { F = { who: b.dataset.id, prio: '', text: '', type: '' }; saveF(); location.hash = 'tableau'; },
  newproj: () => projForm(), editproj: (b) => projForm(S.projects.find((p) => p.id === +b.dataset.id)),
  stoproutine: (b) => confirmBox('Arrêter cette tâche quotidienne ?', 'Elle ne sera plus recréée. Les tâches déjà créées sont conservées.', 'Arrêter', () => act(() => api('DELETE', `/api/routines/${b.dataset.id}`))),
  newuser: () => userForm(), edituser: (b) => userForm(S.users.find((u) => u.id === +b.dataset.id)),
  role: (b) => { const u = S.users.find((x) => x.id === +b.dataset.id); modal.close(); act(() => api('PATCH', `/api/users/${u.id}`, { role: u.role === 'admin' ? 'member' : 'admin' }), 'Rôle modifié.'); },
  resetpw: async (b) => { const u = S.users.find((x) => x.id === +b.dataset.id); const r = await act(() => api('PATCH', `/api/users/${u.id}`, { reset: true })); if (r) showPw(u.name, r.password); },
  deactivate: (b) => confirmBox('Désactiver ce compte ?', 'Ce membre ne pourra plus se connecter. Pensez à réassigner ses tâches ouvertes.', 'Désactiver', () => act(() => api('PATCH', `/api/users/${b.dataset.id}`, { active: false }))),
  activate: (b) => act(() => api('PATCH', `/api/users/${b.dataset.id}`, { active: true })),
  mailtest: () => act(() => api('POST', '/api/mailtest', {}), 'E-mail de test envoyé.'),
  logout: async () => { await api('POST', '/api/logout', {}).catch(() => {}); S = null; login(); },
};
document.addEventListener('click', (e) => { const b = e.target.closest('[data-act]'); if (b && !b.disabled) actions[b.dataset.act](b); });

const vals = (f, ...k) => Object.fromEntries(k.map((x) => [x, f.elements[x].value]));
const forms = {
  flogin: async (f) => { await api('POST', '/api/login', vals(f, 'email', 'password')); await start(); },
  fpass: async (f) => { await api('POST', '/api/password', vals(f, 'current', 'password')); f.reset(); document.activeElement.blur(); toast('Mot de passe enregistré.'); await start(); },
  fnew: async (f) => {
    const k = modal.dataset.k, b = { ...vals(f, 'title', 'description', 'due'), assignee_id: +f.assignee_id.value, priority: +f.priority.value, minutes: readDur(f) };
    if (k === 'q') b.days = [...f.querySelectorAll('[name=days]:checked')].map((x) => x.value).join('');
    if (k === 'p') {
      if (f.project_id.value === 'new') {
        const p = await api('POST', '/api/projects', { name: f.pname.value });
        f.project_id.add(new Option(f.pname.value, p.id, true, true), 0); kindUi(); // évite un doublon si l'étape suivante échoue
      }
      b.project_id = +f.project_id.value;
    }
    await api('POST', '/api/tasks', b); modal.close(); toast('Tâche créée.');
  },
  ftask: async (f) => {
    const b = { title: f.title.value, description: f.description.value, priority: +f.priority.value, minutes: readDur(f), assignee_id: +f.assignee_id.value };
    if (f.project_id) { b.project_id = +f.project_id.value || null; b.due = f.due.value; }
    await api('PATCH', `/api/tasks/${openId}`, b); delete $('#pmain').dataset.dirty; document.activeElement.blur(); toast('Modifications enregistrées.');
  },
  fmsg: async (f) => { await api('POST', `/api/tasks/${openId}/comments`, { body: f.body.value }); f.reset(); },
  fhelp: async (f) => { await api('POST', `/api/tasks/${openId}/help`, { to: [...f.querySelectorAll('[name=to]:checked')].map((x) => +x.value), message: f.message.value }); delete $('#phelp').dataset.dirty; document.activeElement.blur(); toast('Demande d’aide envoyée.'); },
  fproj: async (f) => { const b = vals(f, 'name', 'description', 'due'); if (f.archived) b.archived = f.archived.checked; await api(f.dataset.id ? 'PATCH' : 'POST', `/api/projects${f.dataset.id ? `/${f.dataset.id}` : ''}`, b); modal.close(); },
  fuser: async (f) => { const r = await api('POST', '/api/users', vals(f, 'name', 'email', 'role')); showPw(f.elements.name.value, r.password); },
};
document.addEventListener('submit', async (e) => {
  const f = e.target, fn = forms[f.id];
  if (!fn) return;
  e.preventDefault();
  const b = f.querySelector('button:not([type=button])');
  if (b.disabled) return;
  b.disabled = true;
  try { await fn(f); if (S && f.id !== 'flogin') await refresh(); } catch (x) { toast(x.message); } finally { b.disabled = false; }
});
const saveF = () => { try { localStorage.setItem('filtres', JSON.stringify(F)); } catch { /* sans mémoire */ } };
document.addEventListener('input', (e) => {
  const t = e.target;
  if (t.id === 'ftext') { F.text = t.value; drawBoard(); }
  if (t.id === 'prange') $('#pout').textContent = `${t.value} %`;
  else if (t.closest('#ftask')) { $('#pmain').dataset.dirty = 1; $('#esave').hidden = false; }
  if (t.closest('#fhelp')) $('#phelp').dataset.dirty = 1;
});
document.addEventListener('change', (e) => {
  const t = e.target;
  if (t.dataset.f) { F[t.dataset.f] = t.value; saveF(); drawBoard(); }
  if (t.id === 'prange') { t.blur(); patch({ progress: +t.value }); }
  if (t.id === 'nproj') kindUi();
  if (t.id === 'finput') { upload([...t.files]); t.value = ''; }
  if (t.id === 'mailon') act(() => api('PATCH', '/api/me', { mail_on: t.checked }), 'Préférence enregistrée.');
});
panel.addEventListener('close', () => { openId = null; D = null; if (location.hash.startsWith('#tache-')) history.replaceState(null, '', `#${view}`); });
panel.addEventListener('click', (e) => { if (e.target === panel) panel.close(); });
panel.addEventListener('paste', (e) => { const l = [...e.clipboardData.files]; if (l.length) { e.preventDefault(); upload(l); } });

// Glisser-déposer : cartes du tableau et fichiers
document.addEventListener('dragstart', (e) => { const c = e.target.closest?.('.card'); if (c) { drag = c.dataset.id; e.dataTransfer.setData('text/plain', drag); e.dataTransfer.effectAllowed = 'move'; c.classList.add('drag'); } });
document.addEventListener('dragend', () => { drag = null; if (stale) { stale = false; render(); } document.querySelectorAll('.drag,.over').forEach((x) => x.classList.remove('drag', 'over')); });
document.addEventListener('dragover', (e) => {
  const z = drag ? e.target.closest('.col') : openId && e.target.closest('.panel');
  document.querySelectorAll('.col.over').forEach((x) => x !== z && x.classList.remove('over'));
  e.preventDefault();
  if (z) (drag ? z : $('#drop')).classList.add('over');
});
document.addEventListener('drop', (e) => {
  e.preventDefault();
  const col = e.target.closest('.col');
  if (drag && col) { const id = drag; drag = null; act(() => api('PATCH', `/api/tasks/${id}`, { status: col.dataset.status })); } else if (openId && e.target.closest('.panel')) { $('#drop').classList.remove('over'); upload([...e.dataTransfer.files]); }
});

// ---------- Démarrage ----------
function route() {
  if (!S || S.me.must_change) return;
  const h = location.hash.slice(1), m = /^tache-(\d+)$/.exec(h);
  if (m) { render(); openTask(m[1]); return; }
  if (panel.open) panel.close();
  if (VIEWS[h]) view = h;
  document.activeElement?.blur(); render(); $('main').scrollTop = 0;
}
addEventListener('hashchange', route);
async function start() {
  await refresh();
  if (S && !S.me.must_change) { listen(); route(); }
}
start().catch((e) => { if (S === null && !$('#flogin')) app.innerHTML = `<p class="wait">${esc(e.message)}</p>`; });
