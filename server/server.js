// Tâches d'équipe — serveur HTTP + SQLite. Seule dépendance : nodemailer.
import http from 'node:http';
import fs from 'node:fs';
import path from 'node:path';
import crypto from 'node:crypto';
import { pipeline } from 'node:stream/promises';
import { Transform } from 'node:stream';
import { DatabaseSync } from 'node:sqlite';
import nodemailer from 'nodemailer';

const env = process.env;
const PORT = Number(env.PORT || 3000);
const DATA = path.resolve(env.DATA_DIR || './data');
const APP_URL = (env.APP_URL || `http://localhost:${PORT}`).replace(/\/$/, '');
const MAX_FILE = Number(env.MAX_FILE_MB || 25) * 1024 * 1024;
const CORS = (env.CORS_ORIGINS || '').split(',').map((s) => s.trim().replace(/\/$/, '')).filter(Boolean);
const PUBLIC = path.join(import.meta.dirname, 'public');
const UPLOADS = path.join(DATA, 'uploads');
const BACKUPS = path.join(DATA, 'backups');
for (const d of [UPLOADS, BACKUPS]) fs.mkdirSync(d, { recursive: true });

// ---------- Base de données ----------
const db = new DatabaseSync(path.join(DATA, 'taches.db'));
db.exec(`
PRAGMA journal_mode=WAL; PRAGMA foreign_keys=ON; PRAGMA busy_timeout=5000;
CREATE TABLE IF NOT EXISTS users(
  id INTEGER PRIMARY KEY, name TEXT NOT NULL, email TEXT NOT NULL UNIQUE COLLATE NOCASE,
  role TEXT NOT NULL DEFAULT 'member', pass TEXT NOT NULL, must_change INTEGER NOT NULL DEFAULT 1,
  mail_on INTEGER NOT NULL DEFAULT 1, active INTEGER NOT NULL DEFAULT 1, created_at TEXT NOT NULL);
CREATE TABLE IF NOT EXISTS sessions(
  token TEXT PRIMARY KEY, user_id INTEGER NOT NULL REFERENCES users(id) ON DELETE CASCADE, expires INTEGER NOT NULL);
CREATE TABLE IF NOT EXISTS projects(
  id INTEGER PRIMARY KEY, name TEXT NOT NULL, description TEXT NOT NULL DEFAULT '', due TEXT,
  creator_id INTEGER NOT NULL REFERENCES users(id), archived INTEGER NOT NULL DEFAULT 0, created_at TEXT NOT NULL);
CREATE TABLE IF NOT EXISTS routines(
  id INTEGER PRIMARY KEY, title TEXT NOT NULL, description TEXT NOT NULL DEFAULT '', days TEXT NOT NULL,
  assignee_id INTEGER NOT NULL REFERENCES users(id), creator_id INTEGER NOT NULL REFERENCES users(id),
  priority INTEGER NOT NULL, minutes INTEGER NOT NULL, active INTEGER NOT NULL DEFAULT 1);
CREATE TABLE IF NOT EXISTS tasks(
  id INTEGER PRIMARY KEY, title TEXT NOT NULL, description TEXT NOT NULL DEFAULT '',
  project_id INTEGER REFERENCES projects(id), routine_id INTEGER REFERENCES routines(id) ON DELETE SET NULL,
  assignee_id INTEGER NOT NULL REFERENCES users(id), creator_id INTEGER NOT NULL REFERENCES users(id),
  priority INTEGER NOT NULL DEFAULT 2, status TEXT NOT NULL DEFAULT 'todo', progress INTEGER NOT NULL DEFAULT 0,
  minutes INTEGER NOT NULL DEFAULT 0, due TEXT, created_at TEXT NOT NULL, updated_at TEXT NOT NULL, done_at TEXT,
  UNIQUE(routine_id, due));
CREATE INDEX IF NOT EXISTS tasks_status ON tasks(status);
CREATE TABLE IF NOT EXISTS comments(
  id INTEGER PRIMARY KEY, task_id INTEGER NOT NULL REFERENCES tasks(id) ON DELETE CASCADE,
  user_id INTEGER NOT NULL REFERENCES users(id), body TEXT NOT NULL, created_at TEXT NOT NULL);
CREATE TABLE IF NOT EXISTS files(
  id TEXT PRIMARY KEY, task_id INTEGER NOT NULL REFERENCES tasks(id) ON DELETE CASCADE,
  user_id INTEGER NOT NULL REFERENCES users(id), name TEXT NOT NULL, size INTEGER NOT NULL, created_at TEXT NOT NULL);
CREATE TABLE IF NOT EXISTS help(
  id INTEGER PRIMARY KEY, task_id INTEGER NOT NULL REFERENCES tasks(id) ON DELETE CASCADE,
  from_id INTEGER NOT NULL REFERENCES users(id), to_id INTEGER NOT NULL REFERENCES users(id),
  message TEXT NOT NULL, status TEXT NOT NULL DEFAULT 'open', created_at TEXT NOT NULL);
CREATE TABLE IF NOT EXISTS history(
  id INTEGER PRIMARY KEY, task_id INTEGER NOT NULL REFERENCES tasks(id) ON DELETE CASCADE,
  user_id INTEGER REFERENCES users(id), text TEXT NOT NULL, created_at TEXT NOT NULL);
CREATE TABLE IF NOT EXISTS notifs(
  id INTEGER PRIMARY KEY, user_id INTEGER NOT NULL REFERENCES users(id),
  task_id INTEGER REFERENCES tasks(id) ON DELETE CASCADE, text TEXT NOT NULL,
  read INTEGER NOT NULL DEFAULT 0, created_at TEXT NOT NULL);
CREATE TABLE IF NOT EXISTS steps(
  id INTEGER PRIMARY KEY, task_id INTEGER NOT NULL REFERENCES tasks(id) ON DELETE CASCADE,
  title TEXT NOT NULL, done INTEGER NOT NULL DEFAULT 0, position INTEGER NOT NULL, created_at TEXT NOT NULL);
CREATE INDEX IF NOT EXISTS steps_task ON steps(task_id);
CREATE TABLE IF NOT EXISTS times(
  id INTEGER PRIMARY KEY, task_id INTEGER NOT NULL REFERENCES tasks(id) ON DELETE CASCADE,
  user_id INTEGER NOT NULL REFERENCES users(id), started_at TEXT NOT NULL, ended_at TEXT, seconds INTEGER NOT NULL DEFAULT 0);
CREATE INDEX IF NOT EXISTS times_task ON times(task_id);
CREATE INDEX IF NOT EXISTS times_start ON times(started_at);
CREATE TABLE IF NOT EXISTS devices(
  token TEXT PRIMARY KEY, user_id INTEGER NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  platform TEXT NOT NULL, created_at TEXT NOT NULL);
`);
const cache = new Map();
const q = (sql) => cache.get(sql) || (cache.set(sql, db.prepare(sql)), cache.get(sql));
const get = (sql, ...p) => q(sql).get(...p);
const all = (sql, ...p) => q(sql).all(...p);
const run = (sql, ...p) => q(sql).run(...p);
function tx(fn) {
  db.exec('BEGIN IMMEDIATE');
  try { const r = fn(); db.exec('COMMIT'); return r; } catch (e) { db.exec('ROLLBACK'); throw e; }
}

// ---------- Utilitaires ----------
const now = () => new Date().toISOString();
const pad = (n) => String(n).padStart(2, '0');
const today = (d = new Date()) => `${d.getFullYear()}-${pad(d.getMonth() + 1)}-${pad(d.getDate())}`;
class Err extends Error { constructor(code, msg) { super(msg); this.code = code; } }
const deny = (msg = "Vous n'avez pas le droit de faire cette action.") => { throw new Err(403, msg); };
const STATUS = { todo: 'À faire', doing: 'En cours', blocked: 'Bloquée', done: 'Terminée' };
const PRIO = { 1: 'Basse', 2: 'Normale', 3: 'Haute', 4: 'Urgente' };

const text = (v, label, max, required = false) => {
  const s = typeof v === 'string' ? v.trim() : '';
  if (required && !s) throw new Err(400, `${label} : champ obligatoire.`);
  if (s.length > max) throw new Err(400, `${label} : ${max} caractères maximum.`);
  return s;
};
const int = (v, label, min, max) => {
  const n = Number(v);
  if (!Number.isInteger(n) || n < min || n > max) throw new Err(400, `${label} : valeur non valide.`);
  return n;
};
const date = (v) => {
  if (v === null || v === undefined || v === '') return null;
  if (!/^\d{4}-\d{2}-\d{2}$/.test(v) || Number.isNaN(Date.parse(v))) throw new Err(400, 'Échéance : date non valide.');
  return v;
};
const email = (v) => {
  const s = text(v, 'E-mail', 200, true).toLowerCase();
  if (!/^[^\s@<>,;"]+@[^\s@<>,;"]+\.[^\s@<>,;"]+$/.test(s)) throw new Err(400, 'Adresse e-mail non valide.');
  return s;
};
const activeUser = (id) => get('SELECT * FROM users WHERE id=? AND active=1', int(id, 'Membre', 1, 1e9))
  || (() => { throw new Err(400, 'Ce membre est introuvable ou désactivé.'); })();

const scrypt = (pw, salt) => new Promise((ok, no) => crypto.scrypt(pw, salt, 64, (e, k) => (e ? no(e) : ok(k))));
async function hash(pw) {
  const salt = crypto.randomBytes(16).toString('hex');
  return `${salt}:${(await scrypt(pw, salt)).toString('hex')}`;
}
async function verify(pw, stored) {
  const [salt, h] = stored.split(':');
  return crypto.timingSafeEqual(Buffer.from(h, 'hex'), await scrypt(pw, salt));
}
const FAKE = await hash('x');
const sha = (s) => crypto.createHash('sha256').update(s).digest('hex');
const tempPassword = () => crypto.randomBytes(9).toString('base64url');
const newPassword = (v) => {
  if (typeof v !== 'string' || v.length < 10 || v.length > 200) throw new Err(400, 'Le mot de passe doit contenir au moins 10 caractères.');
  return v;
};

// ---------- Alertes : temps réel, cloche, e-mail ----------
const streams = new Map(); // réponse SSE -> user_id
const broadcast = (taskId = null) => { for (const r of streams.keys()) r.write(`data: ${JSON.stringify({ task: taskId })}\n\n`); };

const mailer = env.SMTP_HOST ? nodemailer.createTransport({
  host: env.SMTP_HOST, port: Number(env.SMTP_PORT || 587), secure: env.SMTP_SECURE === 'true',
  auth: env.SMTP_USER ? { user: env.SMTP_USER, pass: env.SMTP_PASS } : undefined,
}) : null;
const sendMail = (to, subject, body) => mailer.sendMail({ from: env.MAIL_FROM || env.SMTP_USER, to, subject, text: body });

// Notifications push (Firebase Cloud Messaging, API HTTP v1). Désactivées sans FCM_SERVICE_ACCOUNT.
const FCM = env.FCM_SERVICE_ACCOUNT ? JSON.parse(fs.readFileSync(env.FCM_SERVICE_ACCOUNT, 'utf8')) : null;
const FCM_API = (env.FCM_API_URL || 'https://fcm.googleapis.com').replace(/\/$/, '');
let fcmAuth = null;
async function fcmAccess() {
  if (fcmAuth && fcmAuth.exp > Date.now() + 60e3) return fcmAuth.value;
  const iat = Math.floor(Date.now() / 1000);
  const b64 = (o) => Buffer.from(JSON.stringify(o)).toString('base64url');
  const aud = FCM.token_uri || 'https://oauth2.googleapis.com/token';
  const unsigned = `${b64({ alg: 'RS256', typ: 'JWT' })}.${b64({ iss: FCM.client_email, scope: 'https://www.googleapis.com/auth/firebase.messaging', aud, iat, exp: iat + 3600 })}`;
  const sig = crypto.createSign('RSA-SHA256').update(unsigned).sign(FCM.private_key, 'base64url');
  const r = await fetch(aud, { method: 'POST', headers: { 'Content-Type': 'application/x-www-form-urlencoded' },
    body: new URLSearchParams({ grant_type: 'urn:ietf:params:oauth:grant-type:jwt-bearer', assertion: `${unsigned}.${sig}` }) });
  const j = await r.json().catch(() => ({}));
  if (!r.ok || !j.access_token) throw new Error(`jeton Google refusé (${j.error_description || j.error || r.status})`);
  fcmAuth = { value: j.access_token, exp: Date.now() + (j.expires_in || 3600) * 1000 };
  return fcmAuth.value;
}
async function push(userId, body, taskId) {
  const list = all('SELECT token FROM devices WHERE user_id=?', userId);
  if (!FCM || !list.length) return;
  const access = await fcmAccess();
  for (const d of list) {
    const r = await fetch(`${FCM_API}/v1/projects/${FCM.project_id}/messages:send`, {
      method: 'POST', headers: { Authorization: `Bearer ${access}`, 'Content-Type': 'application/json' },
      body: JSON.stringify({ message: {
        token: d.token, notification: { title: 'Cadence', body: body.slice(0, 240) },
        data: taskId ? { task: String(taskId) } : {}, android: { priority: 'high' }, apns: { payload: { aps: { sound: 'default' } } },
      } }),
    });
    if (r.ok) continue;
    const t = await r.text().catch(() => '');
    // Appareil désinstallé ou jeton périmé : on l'oublie.
    if (r.status === 404 || /UNREGISTERED|registration token/i.test(t)) run('DELETE FROM devices WHERE token=?', d.token);
    else console.error('Push non envoyé :', r.status, t.slice(0, 200));
  }
}

function notify(ids, actor, taskId, message, extra = '') {
  for (const id of new Set(ids)) {
    if (!id || id === actor?.id) continue;
    const u = get('SELECT * FROM users WHERE id=? AND active=1', id);
    if (!u) continue;
    run('INSERT INTO notifs(user_id,task_id,text,created_at) VALUES(?,?,?,?)', id, taskId, message, now());
    if (FCM) push(id, message, taskId).catch((e) => console.error('Push non envoyé à', u.email, ':', e.message));
    if (mailer && u.mail_on) {
      sendMail(u.email, message.replace(/\s+/g, ' ').slice(0, 150),
        `Bonjour ${u.name},\n\n${message}${extra ? `\n\n${extra}` : ''}\n\nOuvrir : ${APP_URL}/${taskId ? `#tache-${taskId}` : ''}\n`)
        .catch((e) => console.error('E-mail non envoyé à', u.email, ':', e.message));
    }
  }
}
const log = (taskId, user, t) => run('INSERT INTO history(task_id,user_id,text,created_at) VALUES(?,?,?,?)', taskId, user?.id ?? null, t, now());

// ---------- Droits ----------
const isAdmin = (u) => u.role === 'admin';
const owns = (u, t) => isAdmin(u) || t.creator_id === u.id;
const works = (u, t) => owns(u, t) || t.assignee_id === u.id
  || !!get("SELECT 1 FROM help WHERE task_id=? AND to_id=? AND status='accepted'", t.id, u.id);
const task = (id) => get('SELECT * FROM tasks WHERE id=?', Number(id)) || (() => { throw new Err(404, 'Cette tâche n’existe plus.'); })();
const assigneeFor = (u, id) => {
  const a = activeUser(id ?? u.id);
  if (!isAdmin(u) && a.id !== u.id) deny('Seul le responsable peut assigner une tâche à un autre membre.');
  return a;
};
const project = (id) => {
  if (id === null || id === undefined || id === '') return null;
  const p = get('SELECT * FROM projects WHERE id=? AND archived=0', Number(id));
  if (!p) throw new Err(400, 'Ce projet est introuvable ou archivé.');
  return p.id;
};

// ---------- Tâches quotidiennes ----------
function spawnRoutines() {
  const d = today(), dow = String(new Date().getDay());
  let made = 0;
  for (const r of all('SELECT r.* FROM routines r JOIN users u ON u.id=r.assignee_id WHERE r.active=1 AND u.active=1')) {
    if (!r.days.includes(dow)) continue;
    const res = run(`INSERT OR IGNORE INTO tasks(title,description,routine_id,assignee_id,creator_id,priority,minutes,due,created_at,updated_at)
      VALUES(?,?,?,?,?,?,?,?,?,?)`, r.title, r.description, r.id, r.assignee_id, r.creator_id, r.priority, r.minutes, d, now(), now());
    if (res.changes) { made++; log(Number(res.lastInsertRowid), null, 'Créée automatiquement (tâche quotidienne)'); }
  }
  return made;
}
function backup() {
  const f = path.join(BACKUPS, `taches-${today()}.db`);
  if (fs.existsSync(f)) return;
  db.prepare('VACUUM INTO ?').run(f);
  for (const old of fs.readdirSync(BACKUPS).filter((n) => /^taches-.*\.db$/.test(n)).sort().slice(0, -14)) fs.rmSync(path.join(BACKUPS, old));
}
function tick() {
  try {
    if (spawnRoutines()) broadcast();
    run('DELETE FROM sessions WHERE expires<?', Date.now());
    backup();
  } catch (e) { console.error('Tâche périodique :', e); }
}

// ---------- API ----------
const pubUser = (u) => ({ id: u.id, name: u.name, email: u.email, role: u.role, active: u.active });
const fails = new Map();
const routes = [];
const on = (method, pattern, fn, opts = {}) => routes.push({ method, re: new RegExp(`^${pattern}$`), fn, ...opts });

on('POST', '/api/login', async ({ req, res, body }) => {
  const mail = String(body.email || '').trim().toLowerCase();
  const ip = env.TRUST_PROXY === 'true' ? String(req.headers['x-forwarded-for'] || '').split(',').pop().trim() : req.socket.remoteAddress;
  const key = `${ip}|${mail}`;
  const f = fails.get(key);
  if (f && f.n >= 8 && Date.now() - f.t < 15 * 60e3) throw new Err(429, 'Trop de tentatives. Réessayez dans 15 minutes.');
  const u = get('SELECT * FROM users WHERE email=? AND active=1', mail);
  const ok = await verify(String(body.password || '').slice(0, 200), u ? u.pass : FAKE);
  if (!u || !ok) {
    if (fails.size > 5000) fails.clear();
    fails.set(key, { n: f && Date.now() - f.t < 15 * 60e3 ? f.n + 1 : 1, t: Date.now() });
    throw new Err(401, 'E-mail ou mot de passe incorrect.');
  }
  fails.delete(key);
  const token = crypto.randomBytes(32).toString('base64url');
  run('INSERT INTO sessions VALUES(?,?,?)', sha(token), u.id, Date.now() + 30 * 864e5);
  setCookie(res, token, 30 * 86400);
  // Le jeton est aussi renvoyé pour l'application mobile/bureau (en-tête Authorization: Bearer).
  return { ok: true, token };
}, { open: true });

on('POST', '/api/logout', ({ res, session }) => {
  run('DELETE FROM sessions WHERE token=?', session);
  setCookie(res, '', 0);
  return { ok: true };
}, { early: true });

on('POST', '/api/password', async ({ user, body, session }) => {
  if (!(await verify(String(body.current || ''), user.pass))) throw new Err(400, 'Le mot de passe actuel est incorrect.');
  const p = await hash(newPassword(body.password));
  run('UPDATE users SET pass=?, must_change=0 WHERE id=?', p, user.id);
  run('DELETE FROM sessions WHERE user_id=? AND token<>?', user.id, session);
  return { ok: true };
}, { early: true });

on('PATCH', '/api/me', ({ user, body }) => {
  run('UPDATE users SET mail_on=? WHERE id=?', body.mail_on ? 1 : 0, user.id);
  return { ok: true };
});

on('GET', '/api/boot', ({ user }) => {
  const me = { ...pubUser(user), mail_on: user.mail_on, must_change: user.must_change };
  if (user.must_change) return { me };
  const since = new Date(Date.now() - 30 * 864e5).toISOString();
  me.timer = get('SELECT task_id, started_at FROM times WHERE user_id=? AND ended_at IS NULL', user.id) || null;
  return {
    me, mail: !!mailer, push: !!FCM, maxFile: MAX_FILE, today: today(),
    users: all('SELECT * FROM users ORDER BY active DESC, name').map(pubUser),
    projects: all(`SELECT p.*, COUNT(t.id) total, COALESCE(SUM(t.status='done'),0) done, COALESCE(ROUND(AVG(t.progress)),0) progress
      FROM projects p LEFT JOIN tasks t ON t.project_id=p.id GROUP BY p.id ORDER BY p.archived, p.due IS NULL, p.due, p.name`),
    routines: all('SELECT * FROM routines WHERE active=1 ORDER BY title'),
    tasks: all(`SELECT t.*, (SELECT COUNT(*) FROM comments c WHERE c.task_id=t.id) comments,
        (SELECT COUNT(*) FROM files f WHERE f.task_id=t.id) files,
        (SELECT COUNT(*) FROM help h WHERE h.task_id=t.id AND h.status IN('open','accepted')) help,
        (SELECT COUNT(*) FROM steps s WHERE s.task_id=t.id) steps,
        (SELECT COALESCE(SUM(s.done),0) FROM steps s WHERE s.task_id=t.id) steps_done,
        (SELECT COALESCE(SUM(x.seconds),0) FROM times x WHERE x.task_id=t.id AND x.ended_at IS NOT NULL) spent
      FROM tasks t WHERE t.status<>'done' OR t.done_at>? ORDER BY t.priority DESC, t.due IS NULL, t.due, t.id`, since),
    help: all("SELECT h.* FROM help h WHERE h.status IN('open','accepted') ORDER BY h.id DESC"),
    notifs: all('SELECT * FROM notifs WHERE user_id=? ORDER BY id DESC LIMIT 40', user.id),
    unread: get('SELECT COUNT(*) n FROM notifs WHERE user_id=? AND read=0', user.id).n,
  };
}, { early: true });

on('GET', '/api/tasks/(\\d+)', ({ user, p }) => {
  const t = task(p[0]);
  return {
    task: t, can: { own: owns(user, t), work: works(user, t), help: isAdmin(user) || t.assignee_id === user.id },
    comments: all('SELECT * FROM comments WHERE task_id=? ORDER BY id', t.id),
    files: all('SELECT * FROM files WHERE task_id=? ORDER BY created_at', t.id),
    help: all('SELECT * FROM help WHERE task_id=? ORDER BY id DESC', t.id),
    history: all('SELECT * FROM history WHERE task_id=? ORDER BY id DESC LIMIT 200', t.id),
    steps: all('SELECT * FROM steps WHERE task_id=? ORDER BY position, id', t.id),
    times: all('SELECT * FROM times WHERE task_id=? ORDER BY id DESC LIMIT 100', t.id),
    spent: get('SELECT COALESCE(SUM(seconds),0) n FROM times WHERE task_id=? AND ended_at IS NOT NULL', t.id).n,
  };
});

// ---------- Étapes (sous-tâches) : l'avancement suit les étapes cochées ----------
function syncSteps(t, user) {
  const s = get('SELECT COUNT(*) n, COALESCE(SUM(done),0) d FROM steps WHERE task_id=?', t.id);
  if (!s.n) return;
  const progress = Math.round((s.d * 100) / s.n);
  let status = t.status;
  if (progress === 100) status = 'done';
  else if (t.status === 'done' || (t.status === 'todo' && progress > 0)) status = 'doing';
  if (progress === t.progress && status === t.status) return;
  if (status !== t.status) log(t.id, user, `a changé le statut : ${STATUS[t.status]} → ${STATUS[status]}`);
  run('UPDATE tasks SET progress=?, status=?, done_at=?, updated_at=? WHERE id=?',
    progress, status, status === 'done' ? (t.done_at || now()) : null, now(), t.id);
  if (status !== t.status && status === 'done' && !t.routine_id) {
    notify([t.creator_id, t.assignee_id], user, t.id, `${user.name} a marqué « ${t.title} » comme terminée`);
  }
}
const step = (id) => get('SELECT * FROM steps WHERE id=?', Number(id)) || (() => { throw new Err(404, 'Cette étape n’existe plus.'); })();
const canWork = (user, t) => { if (!works(user, t)) deny('Seuls la personne assignée, ses aides et le responsable peuvent modifier cette tâche.'); };

on('POST', '/api/tasks/(\\d+)/steps', ({ user, p, body }) => tx(() => {
  const t = task(p[0]);
  canWork(user, t);
  const title = text(body.title, 'Étape', 200, true);
  if (get('SELECT COUNT(*) n FROM steps WHERE task_id=?', t.id).n >= 100) throw new Err(400, '100 étapes maximum par tâche.');
  const pos = get('SELECT COALESCE(MAX(position),0)+1 n FROM steps WHERE task_id=?', t.id).n;
  run('INSERT INTO steps(task_id,title,position,created_at) VALUES(?,?,?,?)', t.id, title, pos, now());
  syncSteps(t, user);
  return { ok: true, task: t.id };
}));
on('PATCH', '/api/steps/(\\d+)', ({ user, p, body }) => tx(() => {
  const s = step(p[0]), t = task(s.task_id);
  canWork(user, t);
  const title = 'title' in body ? text(body.title, 'Étape', 200, true) : s.title;
  const done = 'done' in body ? (body.done ? 1 : 0) : s.done;
  run('UPDATE steps SET title=?, done=? WHERE id=?', title, done, s.id);
  if (done && !s.done) log(t.id, user, `a terminé l’étape « ${title} »`);
  syncSteps(t, user);
  return { ok: true, task: t.id };
}));
on('DELETE', '/api/steps/(\\d+)', ({ user, p }) => tx(() => {
  const s = step(p[0]), t = task(s.task_id);
  canWork(user, t);
  run('DELETE FROM steps WHERE id=?', s.id);
  syncSteps(t, user);
  return { ok: true, task: t.id };
}));

// ---------- Temps passé : chronomètre et saisie manuelle ----------
const MAX_RUN = 12 * 3600; // un chronomètre oublié compte au plus 12 h
function stopTimer(userId) {
  const r = get('SELECT * FROM times WHERE user_id=? AND ended_at IS NULL', userId);
  if (!r) return null;
  const sec = Math.min(MAX_RUN, Math.max(0, Math.round((Date.now() - Date.parse(r.started_at)) / 1000)));
  run('UPDATE times SET ended_at=?, seconds=? WHERE id=?', now(), sec, r.id);
  return { ...r, seconds: sec };
}
const hm = (sec) => { const m = Math.round(sec / 60), h = Math.floor(m / 60); return h ? `${h} h ${String(m % 60).padStart(2, '0')}` : `${m} min`; };

on('POST', '/api/tasks/(\\d+)/timer', ({ user, p, body }) => tx(() => {
  const t = task(p[0]);
  canWork(user, t);
  if (body.action === 'start') {
    const prev = stopTimer(user.id);
    if (prev && prev.task_id !== t.id) log(prev.task_id, user, `a arrêté le chronomètre (${hm(prev.seconds)})`);
    run('INSERT INTO times(task_id,user_id,started_at) VALUES(?,?,?)', t.id, user.id, now());
    if (t.status === 'todo') {
      run("UPDATE tasks SET status='doing', updated_at=? WHERE id=?", now(), t.id);
      log(t.id, user, `a changé le statut : ${STATUS.todo} → ${STATUS.doing}`);
    }
    return { ok: true, task: t.id };
  }
  if (body.action === 'stop') {
    const r = get('SELECT 1 FROM times WHERE user_id=? AND task_id=? AND ended_at IS NULL', user.id, t.id);
    if (!r) throw new Err(400, 'Aucun chronomètre en cours sur cette tâche.');
    log(t.id, user, `a travaillé ${hm(stopTimer(user.id).seconds)}`);
    return { ok: true, task: t.id };
  }
  throw new Err(400, 'Action non valide.');
}));
on('POST', '/api/tasks/(\\d+)/time', ({ user, p, body }) => tx(() => {
  const t = task(p[0]);
  canWork(user, t);
  const min = int(body.minutes, 'Temps passé', 1, 24 * 60);
  const at = now();
  run('INSERT INTO times(task_id,user_id,started_at,ended_at,seconds) VALUES(?,?,?,?,?)', t.id, user.id, at, at, min * 60);
  log(t.id, user, `a ajouté ${hm(min * 60)} de temps passé`);
  return { ok: true, task: t.id };
}));
on('DELETE', '/api/times/(\\d+)', ({ user, p }) => {
  const r = get('SELECT * FROM times WHERE id=?', Number(p[0]));
  if (!r) throw new Err(404, 'Saisie introuvable.');
  if (r.user_id !== user.id && !isAdmin(user)) deny('Seule la personne qui a saisi ce temps ou le responsable peut le supprimer.');
  run('DELETE FROM times WHERE id=?', r.id);
  log(r.task_id, user, 'a supprimé une saisie de temps');
  return { ok: true, task: r.task_id };
});

// ---------- Rapport hebdomadaire KPI Run / Build ----------
// Run : tâches ponctuelles et quotidiennes (exploitation). Build : tâches rattachées à un projet.
function report(url) {
  const d0 = new Date(); d0.setHours(0, 0, 0, 0); d0.setDate(d0.getDate() - ((d0.getDay() + 6) % 7));
  const from = date(url.searchParams.get('from')) || today(d0);
  const d1 = new Date(`${from}T00:00`); d1.setDate(d1.getDate() + 6);
  const to = date(url.searchParams.get('to')) || today(d1);
  const start = new Date(`${from}T00:00`), end = new Date(`${to}T00:00`); end.setDate(end.getDate() + 1);
  if (end <= start || end - start > 370 * 864e5) throw new Err(400, 'Période non valide (un an maximum).');
  const a = start.toISOString(), b = end.toISOString();
  const rows = all(`SELECT t.*, p.name project,
      (SELECT COALESCE(SUM(x.seconds),0) FROM times x WHERE x.task_id=t.id AND x.ended_at IS NOT NULL AND x.started_at>=? AND x.started_at<?) spent
    FROM tasks t LEFT JOIN projects p ON p.id=t.project_id
    WHERE (t.done_at>=? AND t.done_at<?) OR EXISTS(SELECT 1 FROM times x WHERE x.task_id=t.id AND x.started_at>=? AND x.started_at<?)
    ORDER BY t.assignee_id, t.project_id IS NULL, t.done_at`, a, b, a, b, a, b);
  const tasks = rows.map((t) => ({
    id: t.id, title: t.title, kind: t.project_id ? 'build' : 'run', project: t.project, assignee_id: t.assignee_id,
    status: t.status, done_at: t.done_at && t.done_at >= a && t.done_at < b ? t.done_at : null,
    planned: t.minutes, spent: Math.round(t.spent / 60), late: !!(t.due && t.done_at && t.done_at.slice(0, 10) > t.due),
  }));
  const sum = (l) => ({
    done: l.filter((t) => t.done_at).length,
    run_done: l.filter((t) => t.done_at && t.kind === 'run').length,
    build_done: l.filter((t) => t.done_at && t.kind === 'build').length,
    planned: l.filter((t) => t.done_at).reduce((n, t) => n + t.planned, 0),
    spent: l.reduce((n, t) => n + t.spent, 0),
    run_spent: l.filter((t) => t.kind === 'run').reduce((n, t) => n + t.spent, 0),
    build_spent: l.filter((t) => t.kind === 'build').reduce((n, t) => n + t.spent, 0),
    late: l.filter((t) => t.late).length,
  });
  const members = all('SELECT * FROM users WHERE active=1 OR id IN (SELECT DISTINCT assignee_id FROM tasks) ORDER BY name')
    .map((u) => ({ id: u.id, name: u.name, ...sum(tasks.filter((t) => t.assignee_id === u.id)) }))
    .filter((m) => m.done || m.spent || get('SELECT active FROM users WHERE id=?', m.id).active);
  return { from, to, totals: sum(tasks), members, tasks };
}
on('GET', '/api/report', ({ url }) => report(url));
on('GET', '/api/report\\.csv', ({ url, res }) => {
  const r = report(url);
  const name = (id) => get('SELECT name FROM users WHERE id=?', id)?.name || '';
  const h = (m) => (m / 60).toFixed(2).replace('.', ',');
  const cell = (v) => { const s = String(v ?? ''); return /[;"\n\r]/.test(s) || /^[=+\-@]/.test(s) ? `"${s.replace(/^([=+\-@])/, "'$1").replace(/"/g, '""')}"` : s; };
  const lines = [['Tâche', 'Type', 'Projet', 'Assignée à', 'Statut', 'Terminée le', 'Prévu (h)', 'Passé (h)', 'En retard']];
  for (const t of r.tasks) {
    lines.push([t.title, t.kind === 'build' ? 'Build' : 'Run', t.project || '', name(t.assignee_id), STATUS[t.status],
      t.done_at ? new Date(t.done_at).toLocaleDateString('fr-FR') : '', h(t.planned), h(t.spent), t.late ? 'Oui' : '']);
  }
  lines.push([], ['Membre', 'Terminées', 'dont Run', 'dont Build', 'Prévu (h)', 'Passé (h)', 'Passé Run (h)', 'Passé Build (h)', 'En retard']);
  for (const m of [...r.members, { name: 'Total', ...r.totals }]) {
    lines.push([m.name, m.done, m.run_done, m.build_done, h(m.planned), h(m.spent), h(m.run_spent), h(m.build_spent), m.late]);
  }
  const csv = `\ufeff${lines.map((l) => l.map(cell).join(';')).join('\r\n')}\r\n`;
  res.writeHead(200, { 'Content-Type': 'text/csv; charset=utf-8', 'Cache-Control': 'no-store',
    'Content-Disposition': `attachment; filename="rapport-${r.from}-au-${r.to}.csv"` });
  res.end(csv);
});

// ---------- Appareils (notifications push) ----------
on('POST', '/api/devices', ({ user, body }) => {
  const token = text(body.token, 'Jeton', 4096, true);
  const platform = ['android', 'ios', 'web', 'macos'].includes(body.platform) ? body.platform : 'android';
  run('INSERT INTO devices(token,user_id,platform,created_at) VALUES(?,?,?,?) ON CONFLICT(token) DO UPDATE SET user_id=excluded.user_id, platform=excluded.platform',
    token, user.id, platform, now());
  return { ok: true };
}, { quiet: true });
on('DELETE', '/api/devices', ({ user, body }) => {
  run('DELETE FROM devices WHERE token=? AND user_id=?', String(body.token || ''), user.id);
  return { ok: true };
}, { quiet: true });

on('POST', '/api/tasks', ({ user, body }) => tx(() => {
  const a = assigneeFor(user, body.assignee_id);
  const title = text(body.title, 'Titre', 200, true), desc = text(body.description, 'Description', 10000);
  const prio = int(body.priority ?? 2, 'Priorité', 1, 4), min = int(body.minutes ?? 0, 'Durée', 0, 600000);
  if (body.days !== undefined) { // tâche quotidienne
    const days = [...new Set(String(body.days))].filter((c) => '0123456'.includes(c)).sort().join('');
    if (!days) throw new Err(400, 'Choisissez au moins un jour de la semaine.');
    run('INSERT INTO routines(title,description,days,assignee_id,creator_id,priority,minutes) VALUES(?,?,?,?,?,?,?)', title, desc, days, a.id, user.id, prio, min);
    spawnRoutines();
    notify([a.id], user, null, `${user.name} vous a confié une tâche quotidienne : ${title}`);
    return { ok: true };
  }
  const id = Number(run(`INSERT INTO tasks(title,description,project_id,assignee_id,creator_id,priority,minutes,due,created_at,updated_at)
    VALUES(?,?,?,?,?,?,?,?,?,?)`, title, desc, project(body.project_id), a.id, user.id, prio, min, date(body.due), now(), now()).lastInsertRowid);
  log(id, user, 'a créé la tâche');
  notify([a.id], user, id, `${user.name} vous a assigné : ${title}`, desc);
  return { id, task: id };
}));

on('PATCH', '/api/tasks/(\\d+)', ({ user, p, body }) => tx(() => {
  const t = task(p[0]);
  if (!works(user, t)) deny('Seuls la personne assignée, ses aides et le responsable peuvent modifier cette tâche.');
  const n = { ...t };
  if (['title', 'description', 'project_id', 'priority', 'minutes', 'due', 'assignee_id'].some((k) => k in body)) {
    if (!owns(user, t)) deny('Seul le créateur de la tâche ou le responsable peut changer ces informations.');
    if ('title' in body) n.title = text(body.title, 'Titre', 200, true);
    if ('description' in body) n.description = text(body.description, 'Description', 10000);
    if ('project_id' in body && (body.project_id || null) !== t.project_id) n.project_id = project(body.project_id);
    if ('priority' in body) n.priority = int(body.priority, 'Priorité', 1, 4);
    if ('minutes' in body) n.minutes = int(body.minutes, 'Durée', 0, 600000);
    if ('due' in body && !t.routine_id) n.due = date(body.due);
    if ('assignee_id' in body && Number(body.assignee_id) !== t.assignee_id) n.assignee_id = assigneeFor(user, body.assignee_id).id;
  }
  if ('progress' in body) {
    n.progress = int(body.progress, 'Avancement', 0, 100);
    if (n.progress === 100) n.status = 'done';
    else if (t.status === 'done' || (t.status === 'todo' && n.progress > 0)) n.status = 'doing';
  }
  if ('status' in body) {
    if (!Object.hasOwn(STATUS, body.status)) throw new Err(400, 'Statut non valide.');
    n.status = body.status;
    if (n.status === 'done') n.progress = 100;
    else if (n.status === 'todo') n.progress = 0;
    else if (n.progress === 100) n.progress = 90;
  }
  n.done_at = n.status === 'done' ? (t.done_at || now()) : null;
  const who = (id) => get('SELECT name FROM users WHERE id=?', id).name;
  if (n.status !== t.status) log(t.id, user, `a changé le statut : ${STATUS[t.status]} → ${STATUS[n.status]}`);
  if (n.progress !== t.progress) log(t.id, user, `a changé l’avancement : ${t.progress} % → ${n.progress} %`);
  if (n.assignee_id !== t.assignee_id) log(t.id, user, `a réassigné la tâche : ${who(t.assignee_id)} → ${who(n.assignee_id)}`);
  if (n.priority !== t.priority) log(t.id, user, `a changé la priorité : ${PRIO[t.priority]} → ${PRIO[n.priority]}`);
  if (n.due !== t.due) log(t.id, user, n.due ? `a fixé l’échéance au ${n.due.split('-').reverse().join('/')}` : 'a retiré l’échéance');
  if (n.minutes !== t.minutes) log(t.id, user, 'a changé la durée prévue');
  if (n.title !== t.title || n.description !== t.description) log(t.id, user, 'a modifié le titre ou la description');
  if (n.project_id !== t.project_id) log(t.id, user, 'a changé le projet');
  run(`UPDATE tasks SET title=?,description=?,project_id=?,assignee_id=?,priority=?,status=?,progress=?,minutes=?,due=?,updated_at=?,done_at=? WHERE id=?`,
    n.title, n.description, n.project_id, n.assignee_id, n.priority, n.status, n.progress, n.minutes, n.due, now(), n.done_at, t.id);
  if (n.assignee_id !== t.assignee_id) notify([n.assignee_id], user, t.id, `${user.name} vous a assigné : ${n.title}`, n.description);
  if (n.status !== t.status && (n.status === 'done' || n.status === 'blocked') && !t.routine_id) {
    notify([t.creator_id, n.assignee_id], user, t.id, `${user.name} a marqué « ${n.title} » comme ${STATUS[n.status].toLowerCase()}`);
  }
  return { ok: true, task: t.id };
}));

on('DELETE', '/api/tasks/(\\d+)', ({ user, p }) => {
  const t = task(p[0]);
  if (!owns(user, t)) deny('Seul le créateur de la tâche ou le responsable peut la supprimer.');
  if (t.routine_id && get('SELECT 1 FROM routines WHERE id=? AND active=1', t.routine_id) && t.due === today()) {
    throw new Err(400, 'Cette tâche se répète. Arrêtez d’abord la répétition dans « Projets et routines ».');
  }
  const files = all('SELECT id FROM files WHERE task_id=?', t.id);
  run('DELETE FROM tasks WHERE id=?', t.id);
  for (const f of files) fs.rmSync(path.join(UPLOADS, f.id), { force: true });
  return { ok: true };
});

on('POST', '/api/tasks/(\\d+)/comments', ({ user, p, body }) => tx(() => {
  const t = task(p[0]), msg = text(body.body, 'Message', 5000, true);
  run('INSERT INTO comments(task_id,user_id,body,created_at) VALUES(?,?,?,?)', t.id, user.id, msg, now());
  const people = all(`SELECT user_id id FROM comments WHERE task_id=? UNION SELECT to_id FROM help WHERE task_id=? AND status IN('open','accepted')`, t.id, t.id);
  notify([t.assignee_id, t.creator_id, ...people.map((x) => x.id)], user, t.id, `${user.name} a écrit sur « ${t.title} »`, msg);
  return { ok: true, task: t.id };
}));

on('POST', '/api/tasks/(\\d+)/help', ({ user, p, body }) => tx(() => {
  const t = task(p[0]);
  if (!isAdmin(user) && t.assignee_id !== user.id) deny('Seule la personne assignée peut demander de l’aide sur cette tâche.');
  const msg = text(body.message, 'Votre difficulté', 2000, true);
  const to = [...new Set(Array.isArray(body.to) ? body.to.map(Number) : [])].filter((i) => i !== user.id);
  if (!to.length) throw new Err(400, 'Choisissez au moins un membre à qui demander de l’aide.');
  for (const id of to) {
    const u = activeUser(id);
    if (get("SELECT 1 FROM help WHERE task_id=? AND to_id=? AND status IN('open','accepted')", t.id, id)) throw new Err(400, `Une demande d’aide à ${u.name} est déjà en cours.`);
    run('INSERT INTO help(task_id,from_id,to_id,message,created_at) VALUES(?,?,?,?,?)', t.id, user.id, id, msg, now());
    log(t.id, user, `a demandé de l’aide à ${u.name}`);
  }
  notify(to, user, t.id, `${user.name} a besoin de votre aide sur « ${t.title} »`, msg);
  return { ok: true, task: t.id };
}));

on('PATCH', '/api/help/(\\d+)', ({ user, p, body }) => tx(() => {
  const h = get('SELECT * FROM help WHERE id=?', Number(p[0]));
  if (!h) throw new Err(404, 'Demande introuvable.');
  const t = task(h.task_id), s = body.status;
  const helper = get('SELECT name FROM users WHERE id=?', h.to_id).name;
  if (s === 'accepted' || s === 'declined') {
    if (user.id !== h.to_id) deny();
    if (h.status !== 'open') throw new Err(400, 'Cette demande a déjà reçu une réponse.');
  } else if (s === 'resolved') {
    if (![h.from_id, h.to_id].includes(user.id) && !isAdmin(user)) deny();
    if (!['open', 'accepted'].includes(h.status)) throw new Err(400, 'Cette demande est déjà close.');
  } else throw new Err(400, 'Réponse non valide.');
  run('UPDATE help SET status=? WHERE id=?', s, h.id);
  log(t.id, user, { accepted: 'a accepté d’aider', declined: 'ne peut pas aider', resolved: `a clos la demande d’aide à ${helper}` }[s]);
  notify([h.from_id, h.to_id], user, t.id, { accepted: `${user.name} va vous aider sur « ${t.title} »`, declined: `${user.name} ne peut pas vous aider sur « ${t.title} »`, resolved: `Demande d’aide close sur « ${t.title} »` }[s]);
  return { ok: true, task: t.id };
}));

on('POST', '/api/tasks/(\\d+)/files', async ({ user, p, req, url }) => {
  const t = task(p[0]);
  const name = text(url.searchParams.get('name'), 'Nom du fichier', 200, true).replace(/[\x00-\x1f\/\\]/g, '_');
  if (Number(req.headers['content-length'] || 0) > MAX_FILE) throw new Err(413, `Fichier trop lourd (${MAX_FILE / 1048576} Mo maximum).`);
  const id = crypto.randomUUID(), dest = path.join(UPLOADS, id);
  let size = 0;
  const cap = new Transform({ transform(c, _, cb) { size += c.length; cb(size > MAX_FILE ? new Err(413, 'Fichier trop lourd.') : null, c); } });
  try {
    await pipeline(req, cap, fs.createWriteStream(dest));
    if (!size) throw new Err(400, 'Ce fichier est vide.');
    run('INSERT INTO files VALUES(?,?,?,?,?,?)', id, t.id, user.id, name, size, now());
  } catch (e) { fs.rmSync(dest, { force: true }); throw e; }
  log(t.id, user, `a ajouté le fichier ${name}`);
  notify([t.assignee_id, t.creator_id], user, t.id, `${user.name} a ajouté un fichier à « ${t.title} » : ${name}`);
  return { ok: true, task: t.id };
}, { raw: true });

const INLINE = { png: 'image/png', jpg: 'image/jpeg', jpeg: 'image/jpeg', gif: 'image/gif', webp: 'image/webp' };
on('GET', '/api/files/([0-9a-f-]{36})', ({ p, res, url }) => {
  const f = get('SELECT * FROM files WHERE id=?', p[0]);
  if (!f) throw new Err(404, 'Fichier introuvable.');
  const type = url.searchParams.has('voir') ? INLINE[f.name.split('.').pop().toLowerCase()] : null;
  res.writeHead(200, {
    'Content-Type': type || 'application/octet-stream', 'Content-Length': f.size, 'Cache-Control': 'private, max-age=86400',
    'Content-Disposition': `${type ? 'inline' : 'attachment'}; filename*=UTF-8''${encodeURIComponent(f.name).replace(/['()*]/g, (c) => `%${c.charCodeAt(0).toString(16)}`)}`,
  });
  fs.createReadStream(path.join(UPLOADS, f.id)).on('error', () => res.destroy()).pipe(res);
});
on('DELETE', '/api/files/([0-9a-f-]{36})', ({ user, p }) => {
  const f = get('SELECT * FROM files WHERE id=?', p[0]);
  if (!f) throw new Err(404, 'Fichier introuvable.');
  if (f.user_id !== user.id && !isAdmin(user)) deny('Seule la personne qui a ajouté le fichier ou le responsable peut le supprimer.');
  run('DELETE FROM files WHERE id=?', f.id);
  fs.rmSync(path.join(UPLOADS, f.id), { force: true });
  log(f.task_id, user, `a supprimé le fichier ${f.name}`);
  return { ok: true, task: f.task_id };
});

on('POST', '/api/projects', ({ user, body }) => {
  const id = run('INSERT INTO projects(name,description,due,creator_id,created_at) VALUES(?,?,?,?,?)',
    text(body.name, 'Nom du projet', 120, true), text(body.description, 'Description', 5000), date(body.due), user.id, now()).lastInsertRowid;
  return { id: Number(id) };
});
on('PATCH', '/api/projects/(\\d+)', ({ user, p, body }) => {
  const x = get('SELECT * FROM projects WHERE id=?', Number(p[0]));
  if (!x) throw new Err(404, 'Projet introuvable.');
  if (!isAdmin(user) && x.creator_id !== user.id) deny('Seul le créateur du projet ou le responsable peut le modifier.');
  run('UPDATE projects SET name=?,description=?,due=?,archived=? WHERE id=?',
    'name' in body ? text(body.name, 'Nom du projet', 120, true) : x.name,
    'description' in body ? text(body.description, 'Description', 5000) : x.description,
    'due' in body ? date(body.due) : x.due, 'archived' in body ? (body.archived ? 1 : 0) : x.archived, x.id);
  return { ok: true };
});
on('DELETE', '/api/routines/(\\d+)', ({ user, p }) => {
  const r = get('SELECT * FROM routines WHERE id=?', Number(p[0]));
  if (!r) throw new Err(404, 'Routine introuvable.');
  if (!owns(user, r)) deny('Seul le créateur ou le responsable peut arrêter cette répétition.');
  run('UPDATE routines SET active=0 WHERE id=?', r.id);
  return { ok: true };
});
on('POST', '/api/notifs/read', ({ user, body }) => {
  if (body.task) run('UPDATE notifs SET read=1 WHERE user_id=? AND task_id=?', user.id, Number(body.task));
  else run('UPDATE notifs SET read=1 WHERE user_id=?', user.id);
  return { ok: true };
}, { quiet: true });

// Gestion des membres (responsable)
on('POST', '/api/users', async ({ user, body }) => {
  if (!isAdmin(user)) deny();
  const name = text(body.name, 'Nom', 80, true), mail = email(body.email);
  if (get('SELECT 1 FROM users WHERE email=?', mail)) throw new Err(400, 'Un compte existe déjà avec cette adresse.');
  const pw = tempPassword();
  run('INSERT INTO users(name,email,role,pass,created_at) VALUES(?,?,?,?,?)', name, mail, body.role === 'admin' ? 'admin' : 'member', await hash(pw), now());
  return { password: pw };
});
on('PATCH', '/api/users/(\\d+)', async ({ user, p, body }) => {
  if (!isAdmin(user)) deny();
  const u = get('SELECT * FROM users WHERE id=?', Number(p[0]));
  if (!u) throw new Err(404, 'Membre introuvable.');
  if (u.id === user.id) throw new Err(400, 'Vous ne pouvez pas modifier votre propre rôle ou accès.');
  if (body.reset) {
    const pw = tempPassword();
    run('UPDATE users SET pass=?, must_change=1 WHERE id=?', await hash(pw), u.id);
    run('DELETE FROM sessions WHERE user_id=?', u.id);
    return { password: pw };
  }
  if ('role' in body) run('UPDATE users SET role=? WHERE id=?', body.role === 'admin' ? 'admin' : 'member', u.id);
  if ('active' in body) {
    run('UPDATE users SET active=? WHERE id=?', body.active ? 1 : 0, u.id);
    if (!body.active) {
      run('DELETE FROM sessions WHERE user_id=?', u.id);
      run('DELETE FROM devices WHERE user_id=?', u.id);
      stopTimer(u.id);
      for (const [r, id] of streams) if (id === u.id) r.end();
    }
  }
  return { ok: true };
});
on('POST', '/api/mailtest', async ({ user }) => {
  if (!isAdmin(user)) deny();
  if (!mailer) throw new Err(400, 'L’envoi d’e-mails n’est pas configuré sur le serveur (variables SMTP).');
  try { await sendMail(user.email, 'Test des alertes', 'Les alertes par e-mail fonctionnent.'); }
  catch (e) { throw new Err(502, `Le serveur SMTP a refusé l’envoi : ${e.message}`); }
  return { ok: true };
}, { quiet: true });

// ---------- Serveur HTTP ----------
function setCookie(res, v, age) {
  res.setHeader('Set-Cookie', `sid=${v}; Path=/; HttpOnly; SameSite=Lax; Max-Age=${age}${APP_URL.startsWith('https:') ? '; Secure' : ''}`);
}
async function readJson(req) {
  let s = '', n = 0;
  req.setEncoding('utf8');
  for await (const c of req) { n += c.length; if (n > 200000) throw new Err(413, 'Requête trop lourde.'); s += c; }
  try { const v = s ? JSON.parse(s) : {}; if (v && typeof v === 'object') return v; } catch { /* ci-dessous */ }
  throw new Err(400, 'Requête non valide.');
}
const MIME = { '.html': 'text/html; charset=utf-8', '.css': 'text/css; charset=utf-8', '.js': 'text/javascript; charset=utf-8', '.svg': 'image/svg+xml' };

const server = http.createServer(async (req, res) => {
  res.setHeader('X-Content-Type-Options', 'nosniff');
  res.setHeader('X-Frame-Options', 'DENY');
  res.setHeader('Referrer-Policy', 'same-origin');
  res.setHeader('Content-Security-Policy', "default-src 'self'; style-src 'self' 'unsafe-inline'; img-src 'self' data:; object-src 'none'; base-uri 'none'; frame-ancestors 'none'; form-action 'self'");
  // Application Flutter Web servie depuis une autre adresse : origines autorisées dans CORS_ORIGINS.
  const origin = req.headers.origin;
  if (origin && CORS.includes(origin)) {
    res.setHeader('Access-Control-Allow-Origin', origin);
    res.setHeader('Vary', 'Origin');
    res.setHeader('Access-Control-Allow-Headers', 'Authorization, Content-Type, X-App');
    res.setHeader('Access-Control-Allow-Methods', 'GET, POST, PATCH, DELETE, OPTIONS');
    res.setHeader('Access-Control-Expose-Headers', 'Content-Disposition');
    res.setHeader('Access-Control-Max-Age', '86400');
    if (req.method === 'OPTIONS') { res.writeHead(204); res.end(); return; }
  }
  try {
    const url = new URL(req.url, 'http://x');
    const pathName = url.pathname;
    if (pathName === '/healthz') { get('SELECT 1'); res.end('ok'); return; }
    if (!pathName.startsWith('/api/')) {
      const f = pathName === '/' ? 'index.html' : pathName.slice(1);
      if (!['index.html', 'style.css', 'app.js', 'icon.svg'].includes(f)) throw new Err(404, 'Page introuvable.');
      res.writeHead(200, { 'Content-Type': MIME[path.extname(f)], 'Cache-Control': 'no-cache' });
      res.end(fs.readFileSync(path.join(PUBLIC, f)));
      return;
    }
    // Un en-tête propre à l'application bloque les requêtes forgées depuis un autre site.
    if (req.method !== 'GET' && req.headers['x-app'] !== '1') throw new Err(403, 'Requête refusée.');
    const sid = /(?:^|;\s*)sid=([\w-]+)/.exec(req.headers.cookie || '')?.[1]
      || /^Bearer ([\w-]+)$/.exec(req.headers.authorization || '')?.[1];
    const session = sid ? sha(sid) : '';
    const user = session && get('SELECT u.* FROM sessions s JOIN users u ON u.id=s.user_id WHERE s.token=? AND s.expires>? AND u.active=1', session, Date.now());

    if (pathName === '/api/events') {
      if (!user || user.must_change) throw new Err(401, 'Connexion requise.');
      res.writeHead(200, { 'Content-Type': 'text/event-stream', 'Cache-Control': 'no-cache, no-transform', 'X-Accel-Buffering': 'no' });
      res.write('retry: 5000\n\n');
      streams.set(res, user.id);
      res.on('close', () => streams.delete(res));
      return;
    }
    let m;
    const r = routes.find((x) => x.method === req.method && (m = x.re.exec(pathName)));
    if (!r) throw new Err(404, 'Action inconnue.');
    if (!user && !r.open) throw new Err(401, 'Connexion requise.');
    if (user?.must_change && !r.open && !r.early) throw new Err(403, 'Changez d’abord votre mot de passe.');
    const body = req.method === 'GET' || r.raw ? {} : await readJson(req);
    const out = await r.fn({ req, res, url, user, session, body, p: m.slice(1) });
    if (out !== undefined && !res.headersSent) {
      res.writeHead(200, { 'Content-Type': 'application/json; charset=utf-8', 'Cache-Control': 'no-store' });
      res.end(JSON.stringify(out));
    }
    if (req.method !== 'GET' && !r.quiet && !r.open && !r.early) broadcast(out?.task);
  } catch (e) {
    if (!(e instanceof Err)) console.error(e);
    if (res.headersSent) { res.destroy(); return; }
    // Corps non lu (fichier refusé) : on ferme la connexion après la réponse.
    if (!req.complete) res.setHeader('Connection', 'close');
    res.writeHead(e instanceof Err ? e.code : 500, { 'Content-Type': 'application/json; charset=utf-8' });
    res.end(JSON.stringify({ error: e instanceof Err ? e.message : 'Erreur du serveur. Réessayez.' }));
  }
});

if (!get('SELECT 1 FROM users')) {
  if (!env.ADMIN_EMAIL || !env.ADMIN_PASSWORD) { console.error('Premier démarrage : définissez ADMIN_EMAIL et ADMIN_PASSWORD.'); process.exit(1); }
  run('INSERT INTO users(name,email,role,pass,must_change,created_at) VALUES(?,?,?,?,1,?)',
    env.ADMIN_NAME || 'Responsable', email(env.ADMIN_EMAIL), 'admin', await hash(newPassword(env.ADMIN_PASSWORD)), now());
  console.log('Compte responsable créé :', env.ADMIN_EMAIL);
}
tick();
setInterval(tick, 5 * 60e3);
setInterval(() => { for (const r of streams.keys()) r.write(': ok\n\n'); }, 25e3);
server.requestTimeout = 15 * 60e3; // connexions lentes : laisser le temps d'envoyer un fichier
server.listen(PORT, () => console.log(`Tâches d’équipe : ${APP_URL} (port ${PORT}), e-mail ${mailer ? 'activé' : 'non configuré'}`));
for (const s of ['SIGTERM', 'SIGINT']) process.on(s, () => { db.close(); process.exit(0); });
