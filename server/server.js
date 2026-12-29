// Tâches d'équipe — serveur HTTP + SQLite. Seule dépendance : nodemailer.
import http from 'node:http';
import fs from 'node:fs';
import path from 'node:path';
import crypto from 'node:crypto';
import { pipeline } from 'node:stream/promises';
import { Transform } from 'node:stream';
import { DatabaseSync } from 'node:sqlite';
import nodemailer from 'nodemailer';
import { parseHours, addWork, parseDelays, fmtDelay, delayState } from './agenda.js';
import { parseAlerts, mailAlert, parseMail, startSmtp } from './supervision.js';
import { findMentions } from './mentions.js';
import { repeatsOn, nextRun, remindOn, dueWord } from './repetition.js';
import { findSecrets, maskSecrets, secretPreview, secretFile, textLike, SECRET_LABELS } from './secrets.js';
import { lastWorkday, officeOf, isOffice, officeLabel, onCallAt, onCallUntil, schedule, startFor, rotationBetween, swapRange, timeText } from './astreinte.js';

const env = process.env;
const PORT = Number(env.PORT || 3000);
const DATA = path.resolve(env.DATA_DIR || './data');
const APP_URL = (env.APP_URL || `http://localhost:${PORT}`).replace(/\/$/, '');
const MAX_FILE = Number(env.MAX_FILE_MB || 25) * 1024 * 1024;
// Tâches en cours par personne : au-delà, on prévient (finir avant de commencer). 0 : pas de limite.
// Part du temps à garder pour les projets (Build), en %. 0 : pas d'objectif.
const BUILD_TARGET = env.OBJECTIF_BUILD === undefined || env.OBJECTIF_BUILD === '' ? 30 : Math.min(100, Math.max(0, Math.round(Number(env.OBJECTIF_BUILD)) || 0));
const WIP = env.LIMITE_EN_COURS === undefined || env.LIMITE_EN_COURS === '' ? 3 : Math.max(0, Math.floor(Number(env.LIMITE_EN_COURS)) || 0);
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
-- Parc informatique : un équipement par ligne ; les tâches s'y rattachent (tasks.asset_id).
CREATE TABLE IF NOT EXISTS assets(
  id INTEGER PRIMARY KEY, tag TEXT NOT NULL UNIQUE COLLATE NOCASE, kind TEXT NOT NULL DEFAULT 'poste',
  model TEXT NOT NULL DEFAULT '', serial TEXT NOT NULL DEFAULT '', holder TEXT NOT NULL DEFAULT '',
  site TEXT NOT NULL DEFAULT '', status TEXT NOT NULL DEFAULT 'service', bought TEXT, warranty TEXT,
  notes TEXT NOT NULL DEFAULT '', warranty_alert INTEGER NOT NULL DEFAULT 0,
  created_at TEXT NOT NULL, updated_at TEXT NOT NULL);
-- Modèles de procédures : une tâche type et ses étapes (liste JSON de titres).
CREATE TABLE IF NOT EXISTS templates(
  id INTEGER PRIMARY KEY, title TEXT NOT NULL, description TEXT NOT NULL DEFAULT '',
  priority INTEGER NOT NULL DEFAULT 2, minutes INTEGER NOT NULL DEFAULT 0, steps TEXT NOT NULL DEFAULT '[]',
  creator_id INTEGER REFERENCES users(id), created_at TEXT NOT NULL, updated_at TEXT NOT NULL);
-- Guichet : demandes déposées par les collègues, sans compte.
CREATE TABLE IF NOT EXISTS requests(
  id INTEGER PRIMARY KEY, token TEXT NOT NULL UNIQUE, name TEXT NOT NULL, email TEXT NOT NULL COLLATE NOCASE,
  place TEXT NOT NULL DEFAULT '', category TEXT NOT NULL, title TEXT NOT NULL, details TEXT NOT NULL DEFAULT '',
  urgency INTEGER NOT NULL DEFAULT 2, state TEXT NOT NULL DEFAULT 'new',
  task_id INTEGER REFERENCES tasks(id) ON DELETE SET NULL, planned_at TEXT, note TEXT NOT NULL DEFAULT '',
  solved INTEGER, reopened INTEGER NOT NULL DEFAULT 0, created_at TEXT NOT NULL, updated_at TEXT NOT NULL,
  taken_at TEXT, sla_alert INTEGER NOT NULL DEFAULT 0);
CREATE INDEX IF NOT EXISTS requests_state ON requests(state);
CREATE INDEX IF NOT EXISTS requests_task ON requests(task_id);
CREATE INDEX IF NOT EXISTS requests_email ON requests(email);
CREATE TABLE IF NOT EXISTS request_files(
  id TEXT PRIMARY KEY, request_id INTEGER NOT NULL REFERENCES requests(id) ON DELETE CASCADE,
  name TEXT NOT NULL, size INTEGER NOT NULL, created_at TEXT NOT NULL);
CREATE TABLE IF NOT EXISTS feedback(
  id INTEGER PRIMARY KEY, request_id INTEGER NOT NULL REFERENCES requests(id) ON DELETE CASCADE,
  task_id INTEGER, assignee_id INTEGER, solved INTEGER NOT NULL, rating INTEGER NOT NULL,
  comment TEXT NOT NULL DEFAULT '', created_at TEXT NOT NULL);
CREATE INDEX IF NOT EXISTS feedback_date ON feedback(created_at);
CREATE TABLE IF NOT EXISTS guest_links(token TEXT PRIMARY KEY, email TEXT NOT NULL, expires INTEGER NOT NULL);
-- Supervision : chaque outil (Uptime Kuma, Zabbix, Grafana, e-mails de sauvegarde) a sa source et sa clé secrète ;
-- chaque alerte reçue crée une tâche, ou complète celle déjà ouverte pour la même alerte.
CREATE TABLE IF NOT EXISTS alert_sources(
  id INTEGER PRIMARY KEY, name TEXT NOT NULL, kind TEXT NOT NULL, key TEXT NOT NULL UNIQUE,
  assignee_id INTEGER REFERENCES users(id) ON DELETE SET NULL, creator_id INTEGER NOT NULL REFERENCES users(id),
  active INTEGER NOT NULL DEFAULT 1, created_at TEXT NOT NULL, last_at TEXT, last_text TEXT NOT NULL DEFAULT '');
CREATE TABLE IF NOT EXISTS alerts(
  id INTEGER PRIMARY KEY, source_id INTEGER NOT NULL REFERENCES alert_sources(id) ON DELETE CASCADE,
  ref TEXT NOT NULL, title TEXT NOT NULL, task_id INTEGER REFERENCES tasks(id) ON DELETE SET NULL,
  count INTEGER NOT NULL DEFAULT 1, created_at TEXT NOT NULL, last_at TEXT NOT NULL, resolved_at TEXT);
CREATE INDEX IF NOT EXISTS alerts_ref ON alerts(source_id, ref);
CREATE INDEX IF NOT EXISTS alerts_task ON alerts(task_id);
-- Astreinte : le tour (membres dans l'ordre, une semaine chacun, relève au jour et à l'heure choisis) et les remplacements.
CREATE TABLE IF NOT EXISTS oncall(
  id INTEGER PRIMARY KEY CHECK(id=1), users TEXT NOT NULL DEFAULT '[]', start TEXT, day INTEGER NOT NULL DEFAULT 1,
  time TEXT NOT NULL DEFAULT '08:00', announced TEXT NOT NULL DEFAULT '');
INSERT OR IGNORE INTO oncall(id) VALUES(1);
CREATE TABLE IF NOT EXISTS oncall_swaps(
  id INTEGER PRIMARY KEY, user_id INTEGER NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  from_day TEXT NOT NULL, to_day TEXT NOT NULL, from_at TEXT NOT NULL, to_at TEXT NOT NULL,
  creator_id INTEGER REFERENCES users(id) ON DELETE SET NULL, created_at TEXT NOT NULL);
CREATE INDEX IF NOT EXISTS oncall_swaps_end ON oncall_swaps(to_at);
-- « Bloquée par… » : la tâche task_id attend que blocker_id soit terminée.
CREATE TABLE IF NOT EXISTS deps(
  task_id INTEGER NOT NULL REFERENCES tasks(id) ON DELETE CASCADE, blocker_id INTEGER NOT NULL REFERENCES tasks(id) ON DELETE CASCADE,
  created_at TEXT NOT NULL, PRIMARY KEY(task_id, blocker_id));
CREATE INDEX IF NOT EXISTS deps_blocker ON deps(blocker_id);
`);
// Colonnes ajoutées après coup : on les crée sur une base existante.
function addColumn(table, col, def) {
  if (!db.prepare(`PRAGMA table_info(${table})`).all().some((c) => c.name === col)) db.exec(`ALTER TABLE ${table} ADD COLUMN ${col} ${def}`);
}
addColumn('requests', 'taken_at', 'TEXT');
addColumn('requests', 'sla_alert', 'INTEGER NOT NULL DEFAULT 0');
addColumn('tasks', 'asset_id', 'INTEGER REFERENCES assets(id) ON DELETE SET NULL');
addColumn('tasks', 'solution', "TEXT NOT NULL DEFAULT ''");
// Le rappel de la veille : l'échéance pour laquelle il est parti (changer l'échéance en permet un nouveau).
addColumn('tasks', 'reminded', 'TEXT');
// Tâche répétée chaque mois : le jour du mois (1 à 31) ; vide pour une répétition à la semaine.
addColumn('routines', 'monthday', 'INTEGER');
// Étiquettes d'une tâche (Réseau, ERP…), en JSON : ["Réseau","ERP"].
addColumn('tasks', 'labels', "TEXT NOT NULL DEFAULT '[]'");
// Astreinte : par défaut, une panne réveille la personne de garde ; un échec de sauvegarde par e-mail attend le matin.
if (!db.prepare('PRAGMA table_info(alert_sources)').all().some((c) => c.name === 'oncall')) {
  addColumn('alert_sources', 'oncall', 'INTEGER NOT NULL DEFAULT 1');
  db.exec("UPDATE alert_sources SET oncall=0 WHERE kind='email'");
}
db.exec('CREATE INDEX IF NOT EXISTS tasks_asset ON tasks(asset_id)');
db.exec('UPDATE requests SET taken_at=(SELECT created_at FROM tasks WHERE tasks.id=requests.task_id) WHERE taken_at IS NULL AND task_id IS NOT NULL');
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
class Err extends Error { constructor(code, msg, extra) { super(msg); this.code = code; this.extra = extra; } }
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

// ---------- Garde-fou : pas de mot de passe dans les tâches ----------
// Toute l'équipe lit une tâche et son historique garde tout. Un texte qui semble contenir un mot de passe,
// une clé ou un jeton est donc refusé (422) tant que son auteur n'a pas choisi : le masquer (secrets: 'mask')
// ou l'envoyer quand même (secrets: 'keep'). L'application le lui propose.
const SECRET_TEXT = 'Ce texte semble contenir un mot de passe. Toute l’équipe peut lire la tâche et son historique : '
  + 'rangez-le dans le gestionnaire de mots de passe de l’équipe, ou masquez-le (••••••).';
const kindsOf = (hits) => [...new Set(hits.map((h) => SECRET_LABELS[h.kind]))];
function guardSecrets(body, fields) {
  const found = fields.filter((f) => typeof body[f] === 'string').map((f) => [f, findSecrets(body[f])]).filter(([, h]) => h.length);
  if (!found.length || body.secrets === 'keep') return false;
  if (body.secrets === 'mask') {
    for (const [f, h] of found) body[f] = maskSecrets(body[f], h);
    return true;
  }
  throw new Err(422, SECRET_TEXT, { secret: { kinds: kindsOf(found.flatMap(([, h]) => h)), preview: secretPreview(body[found[0][0]], found[0][1]), maskable: true } });
}
// Le guichet : un demandeur ne doit jamais donner son mot de passe. On le masque sans rien lui demander.
function maskFields(body, fields) {
  let masked = false;
  for (const f of fields) {
    const h = typeof body[f] === 'string' ? findSecrets(body[f]) : [];
    if (h.length) { body[f] = maskSecrets(body[f], h); masked = true; }
  }
  return masked;
}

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

// ---------- Tâches répétées : chaque semaine certains jours, ou chaque mois ----------
function spawnRoutines() {
  const d = today(), now_ = new Date();
  let made = 0;
  for (const r of all('SELECT r.* FROM routines r JOIN users u ON u.id=r.assignee_id WHERE r.active=1 AND u.active=1')) {
    if (!repeatsOn(r, now_)) continue;
    const res = run(`INSERT OR IGNORE INTO tasks(title,description,routine_id,assignee_id,creator_id,priority,minutes,due,created_at,updated_at)
      VALUES(?,?,?,?,?,?,?,?,?,?)`, r.title, r.description, r.id, r.assignee_id, r.creator_id, r.priority, r.minutes, d, now(), now());
    if (res.changes) { made++; log(Number(res.lastInsertRowid), null, `Créée automatiquement (tâche ${r.monthday ? 'mensuelle' : 'quotidienne'})`); }
  }
  return made;
}
function backup() {
  const f = path.join(BACKUPS, `taches-${today()}.db`);
  if (fs.existsSync(f)) return;
  db.prepare('VACUUM INTO ?').run(f);
  for (const old of fs.readdirSync(BACKUPS).filter((n) => /^taches-.*\.db$/.test(n)).sort().slice(0, -14)) fs.rmSync(path.join(BACKUPS, old));
}
// ---------- Rappel la veille de l'échéance ----------
// Pendant les heures de bureau du dernier jour de bureau avant l'échéance (la veille, ou le vendredi pour
// un lundi), la personne assignée reçoit un rappel : un seul par échéance, un seul message pour plusieurs
// tâches. Une tâche créée le jour même n'en a pas : on vient d'en parler. RAPPEL_VEILLE=0 les arrête.
const REMIND = env.RAPPEL_VEILLE !== '0';
function dueReminders(t = new Date()) {
  if (!REMIND || !isOffice(t, OFFICE)) return false;
  const day = today(t), start = new Date(`${day}T00:00:00`).toISOString();
  const l = all(`SELECT t.id, t.title, t.due, t.assignee_id FROM tasks t JOIN users u ON u.id=t.assignee_id
    WHERE t.status<>'done' AND u.active=1 AND t.due>? AND t.due<=? AND t.created_at<? AND (t.reminded IS NULL OR t.reminded<>t.due)
    ORDER BY t.due, t.priority DESC, t.id`, day, today(new Date(t.getTime() + 8 * 864e5)), start)
    .filter((x) => today(remindOn(x.due, OFFICE.days)) === day);
  for (const g of Map.groupBy(l, (x) => `${x.assignee_id}|${x.due}`).values()) {
    const when = dueWord(g[0].due, t), names = g.map((x) => `« ${x.title} »`);
    notify([g[0].assignee_id], null, g.length === 1 ? g[0].id : null, g.length === 1
      ? `Rappel : ${names[0]} est à faire pour ${when}`
      : `Rappel : ${g.length} tâches sont à faire pour ${when} : ${names.slice(0, -1).join(', ')} et ${names.at(-1)}`);
    for (const x of g) run('UPDATE tasks SET reminded=? WHERE id=?', x.due, x.id);
  }
  return l.length > 0;
}

function tick() {
  try {
    if (spawnRoutines()) broadcast();
    if (dueReminders()) broadcast();
    run('DELETE FROM sessions WHERE expires<?', Date.now());
    run('DELETE FROM guest_links WHERE expires<?', Date.now());
    if (slaAlerts()) broadcast();
    if (warrantyAlerts()) broadcast();
    if (announceOnCall()) broadcast();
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
  const key = `${clientIp(req)}|${mail}`;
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
    me, mail: !!mailer, push: !!FCM, maxFile: MAX_FILE, today: today(), wip: WIP,
    users: all('SELECT * FROM users ORDER BY active DESC, name').map(pubUser),
    projects: all(`SELECT p.*, COUNT(t.id) total, COALESCE(SUM(t.status='done'),0) done, COALESCE(ROUND(AVG(t.progress)),0) progress
      FROM projects p LEFT JOIN tasks t ON t.project_id=p.id GROUP BY p.id ORDER BY p.archived, p.due IS NULL, p.due, p.name`),
    routines: all('SELECT * FROM routines WHERE active=1 ORDER BY title'),
    labels: knownLabels().map((x) => x.label),
    templates: all('SELECT * FROM templates ORDER BY title COLLATE NOCASE').map(tplView),
    tasks: all(`SELECT t.*, (SELECT COUNT(*) FROM comments c WHERE c.task_id=t.id) comments,
        (SELECT COUNT(*) FROM files f WHERE f.task_id=t.id) files,
        (SELECT COUNT(*) FROM help h WHERE h.task_id=t.id AND h.status IN('open','accepted')) help,
        (SELECT COUNT(*) FROM steps s WHERE s.task_id=t.id) steps,
        (SELECT COALESCE(SUM(s.done),0) FROM steps s WHERE s.task_id=t.id) steps_done,
        (SELECT COALESCE(SUM(x.seconds),0) FROM times x WHERE x.task_id=t.id AND x.ended_at IS NOT NULL) spent,
        (SELECT COUNT(*) FROM deps d JOIN tasks b ON b.id=d.blocker_id WHERE d.task_id=t.id AND b.status<>'done') waiting
      FROM tasks t WHERE t.status<>'done' OR t.done_at>? ORDER BY t.priority DESC, t.due IS NULL, t.due, t.id`, since),
    help: all("SELECT h.* FROM help h WHERE h.status IN('open','accepted') ORDER BY h.id DESC"),
    notifs: all('SELECT * FROM notifs WHERE user_id=? ORDER BY id DESC LIMIT 40', user.id),
    unread: get('SELECT COUNT(*) n FROM notifs WHERE user_id=? AND read=0', user.id).n,
    // Tâches nées d'une alerte de la supervision, et si l'alerte est rétablie depuis.
    alerts: all(`SELECT a.task_id task, a.resolved_at IS NOT NULL resolved FROM alerts a JOIN tasks t ON t.id=a.task_id
      WHERE a.id IN (SELECT MAX(id) FROM alerts WHERE task_id IS NOT NULL GROUP BY task_id) AND (t.status<>'done' OR t.done_at>?)`, since),
    // La personne de garde maintenant, et si c'est l'heure du bureau.
    oncall: (() => { const c = onCallNow(); return c && { ...c, office: office() }; })(),
    requests: teamRequests(), guichet: {
      name: G.name, url: `${APP_URL}/guichet`,
      delais: [4, 3, 2, 1].map((p) => ({ priority: p, take: fmtDelay(G.delays[p].take, G.hours), fix: fmtDelay(G.delays[p].fix, G.hours) })),
    },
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
    waits_for: all(`SELECT b.id, b.title, b.status, b.assignee_id FROM deps d JOIN tasks b ON b.id=d.blocker_id
      WHERE d.task_id=? ORDER BY b.status='done', d.created_at`, t.id),
    blocks: all(`SELECT w.id, w.title, w.status, w.assignee_id FROM deps d JOIN tasks w ON w.id=d.task_id
      WHERE d.blocker_id=? ORDER BY w.status='done', d.created_at`, t.id),
    times: all('SELECT * FROM times WHERE task_id=? ORDER BY id DESC LIMIT 100', t.id),
    spent: get('SELECT COALESCE(SUM(seconds),0) n FROM times WHERE task_id=? AND ended_at IS NOT NULL', t.id).n,
    request: (() => { const r = get('SELECT * FROM requests WHERE task_id=?', t.id); return r ? teamView(r, queues(), []) : null; })(),
    asset: t.asset_id ? get('SELECT id,tag,kind,model,serial,holder,site,status,warranty FROM assets WHERE id=?', t.asset_id) : null,
    // Une tâche en cours montre les solutions déjà trouvées pour un problème proche.
    similar: t.status === 'done' ? [] : similarTo(t),
    alert: get(`SELECT a.title, a.count, a.created_at, a.last_at, a.resolved_at, s.name source, s.kind FROM alerts a
      JOIN alert_sources s ON s.id=a.source_id WHERE a.task_id=? ORDER BY a.id DESC LIMIT 1`, t.id) || null,
  };
});

// ---------- Étiquettes et « bloquée par… » ----------
// Une étiquette regroupe des tâches (Réseau, ERP, Matériel…) : on filtre le tableau dessus. On reprend
// l'orthographe déjà utilisée (« réseau » devient « Réseau ») pour ne pas avoir deux étiquettes pour un même sujet.
const MAX_LABELS = 6;
const knownLabels = () => all(`SELECT MIN(j.value) label, COUNT(*) n FROM tasks t, json_each(t.labels) j
  GROUP BY lower(j.value) ORDER BY n DESC, label`);
const labelsOf = (t) => { try { return JSON.parse(t.labels || '[]'); } catch { return []; } };
function labelList(v) {
  const raw = Array.isArray(v) ? v : String(v ?? '').split(',');
  const known = new Map(knownLabels().map((x) => [fold(x.label), x.label]));
  const out = new Map();
  for (const x of raw) {
    const l = String(x ?? '').replace(/\s+/g, ' ').trim().replace(/^#+\s*/, '');
    if (!l) continue;
    if (l.length > 30) throw new Err(400, `Étiquette « ${l.slice(0, 30)}… » : 30 caractères au plus.`);
    if (!out.has(fold(l))) out.set(fold(l), known.get(fold(l)) ?? l);
  }
  if (out.size > MAX_LABELS) throw new Err(400, `${MAX_LABELS} étiquettes au plus par tâche.`);
  return JSON.stringify([...out.values()]);
}
// Les tâches que t attend encore (pas terminées).
const openBlockers = (id) => all(`SELECT b.id, b.title FROM deps d JOIN tasks b ON b.id=d.blocker_id
  WHERE d.task_id=? AND b.status<>'done' ORDER BY d.created_at`, id);
// t vient d'être terminée : chaque tâche qui l'attendait et n'attend plus rien peut commencer.
function freed(t, user) {
  for (const w of all(`SELECT w.* FROM deps d JOIN tasks w ON w.id=d.task_id WHERE d.blocker_id=? AND w.status<>'done'`, t.id)) {
    log(w.id, user, `« ${t.title} », qu’elle attendait, est terminée`);
    if (!openBlockers(w.id).length) notify([w.assignee_id], user, w.id, `« ${t.title} » est terminée : « ${w.title} » peut commencer`);
  }
}
// b attend-elle déjà t, directement ou par d'autres tâches ? Alors t ne peut pas attendre b.
function reaches(from, to) {
  const seen = new Set(), stack = [from];
  while (stack.length) {
    const id = stack.pop();
    if (id === to) return true;
    if (seen.has(id)) continue;
    seen.add(id);
    for (const d of all('SELECT blocker_id FROM deps WHERE task_id=?', id)) stack.push(d.blocker_id);
  }
  return false;
}

// ---------- Limite de tâches en cours ----------
// Après un changement : si la tâche vient de passer « En cours » (ou de changer de main) et que la personne
// dépasse la limite, la réponse le dit. Rien n'est bloqué : l'application prévient, le tableau le montre.
function overLimit(before) {
  const t = get('SELECT id, status, assignee_id FROM tasks WHERE id=?', before.id);
  if (!WIP || t?.status !== 'doing' || (before.status === 'doing' && before.assignee_id === t.assignee_id)) return undefined;
  const count = get("SELECT COUNT(*) n FROM tasks WHERE assignee_id=? AND status='doing'", t.assignee_id).n;
  if (count <= WIP) return undefined;
  return { user_id: t.assignee_id, name: get('SELECT name FROM users WHERE id=?', t.assignee_id).name, count, limit: WIP };
}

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
    requestDone(t.id, user);
  }
  if (status !== t.status && status === 'done') freed(t, user);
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
  return { ok: true, task: t.id, wip: overLimit(t) };
}));
on('PATCH', '/api/steps/(\\d+)', ({ user, p, body }) => tx(() => {
  const s = step(p[0]), t = task(s.task_id);
  canWork(user, t);
  const title = 'title' in body ? text(body.title, 'Étape', 200, true) : s.title;
  const done = 'done' in body ? (body.done ? 1 : 0) : s.done;
  run('UPDATE steps SET title=?, done=? WHERE id=?', title, done, s.id);
  if (done && !s.done) log(t.id, user, `a terminé l’étape « ${title} »`);
  syncSteps(t, user);
  return { ok: true, task: t.id, wip: overLimit(t) };
}));
on('DELETE', '/api/steps/(\\d+)', ({ user, p }) => tx(() => {
  const s = step(p[0]), t = task(s.task_id);
  canWork(user, t);
  run('DELETE FROM steps WHERE id=?', s.id);
  syncSteps(t, user);
  return { ok: true, task: t.id, wip: overLimit(t) };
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
    return { ok: true, task: t.id, wip: overLimit(t) };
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
  // Part du temps passé sur les projets, en % (null sans temps saisi).
  const share = (x) => (x.spent ? Math.round((x.build_spent * 100) / x.spent) : null);
  // Guichet : avis donnés pendant la période (une demande rouverte peut en recevoir plusieurs).
  const avis = all('SELECT * FROM feedback WHERE created_at>=? AND created_at<?', a, b);
  const note = (l) => ({ rated: l.length, satisfaction: l.length ? Math.round((l.reduce((n, x) => n + x.rating, 0) / l.length) * 10) / 10 : null });
  const members = all('SELECT * FROM users WHERE active=1 OR id IN (SELECT DISTINCT assignee_id FROM tasks) ORDER BY name')
    .map((u) => ({ id: u.id, name: u.name, ...sum(tasks.filter((t) => t.assignee_id === u.id)), ...note(avis.filter((x) => x.assignee_id === u.id)) }))
    .map((m) => ({ ...m, build_share: share(m) }))
    .filter((m) => m.done || m.spent || m.rated || get('SELECT active FROM users WHERE id=?', m.id).active);
  const guichet = {
    received: get('SELECT COUNT(*) n FROM requests WHERE created_at>=? AND created_at<?', a, b).n,
    resolved: get('SELECT COUNT(*) n FROM requests r JOIN tasks t ON t.id=r.task_id WHERE t.done_at>=? AND t.done_at<?', a, b).n,
    unsolved: avis.filter((x) => !x.solved).length, ...note(avis),
    comments: avis.filter((x) => x.comment).sort((x, y) => y.created_at.localeCompare(x.created_at)).slice(0, 20).map((x) => ({
      rating: x.rating, solved: !!x.solved, comment: x.comment, assignee_id: x.assignee_id, created_at: x.created_at,
      name: get('SELECT name FROM requests WHERE id=?', x.request_id)?.name || '',
    })),
    // Délais : demandes prises en charge, et réglées, pendant la période ; combien l'ont été à temps.
    sla: (() => {
      const l = all(`SELECT r.*, t.priority, t.status, t.done_at FROM requests r LEFT JOIN tasks t ON t.id=r.task_id
        WHERE r.state='taken' AND ((r.taken_at>=? AND r.taken_at<?) OR (t.status='done' AND t.done_at>=? AND t.done_at<?))`, a, b, a, b)
        .map((r) => ({ r, s: sla(r, r) }));
      const taken = l.filter(({ r }) => r.taken_at >= a && r.taken_at < b), fixed = l.filter(({ r }) => r.status === 'done' && r.done_at >= a && r.done_at < b);
      return { taken: taken.length, taken_ok: taken.filter((x) => x.s.take === 'met').length,
        resolved: fixed.length, resolved_ok: fixed.filter((x) => x.s.fix === 'met').length };
    })(),
  };
  const totals = sum(tasks);
  return { from, to, totals: { ...totals, build_share: share(totals) }, build_target: BUILD_TARGET, members, tasks, guichet };
}
on('GET', '/api/report', ({ url }) => report(url));
// Cellule CSV pour Excel (séparateur « ; ») ; une formule en tête de cellule est neutralisée par une apostrophe.
const cell = (v) => { const s = String(v ?? ''); return /[;"\n\r]/.test(s) || /^[=+\-@]/.test(s) ? `"${s.replace(/^([=+\-@])/, "'$1").replace(/"/g, '""')}"` : s; };
const sendCsv = (res, name, lines) => {
  res.writeHead(200, { 'Content-Type': 'text/csv; charset=utf-8', 'Cache-Control': 'no-store', 'Content-Disposition': `attachment; filename="${name}"` });
  res.end(`\ufeff${lines.map((l) => l.map(cell).join(';')).join('\r\n')}\r\n`);
};
on('GET', '/api/report\\.csv', ({ url, res }) => {
  const r = report(url);
  const name = (id) => get('SELECT name FROM users WHERE id=?', id)?.name || '';
  const h = (m) => (m / 60).toFixed(2).replace('.', ',');
  const lines = [['Tâche', 'Type', 'Projet', 'Assignée à', 'Statut', 'Terminée le', 'Prévu (h)', 'Passé (h)', 'En retard']];
  for (const t of r.tasks) {
    lines.push([t.title, t.kind === 'build' ? 'Build' : 'Run', t.project || '', name(t.assignee_id), STATUS[t.status],
      t.done_at ? new Date(t.done_at).toLocaleDateString('fr-FR') : '', h(t.planned), h(t.spent), t.late ? 'Oui' : '']);
  }
  lines.push([], ['Membre', 'Terminées', 'dont Run', 'dont Build', 'Prévu (h)', 'Passé (h)', 'Passé Run (h)', 'Passé Build (h)', 'Part Build (%)', 'En retard']);
  for (const m of [...r.members, { name: 'Total', ...r.totals }]) {
    lines.push([m.name, m.done, m.run_done, m.build_done, h(m.planned), h(m.spent), h(m.run_spent), h(m.build_spent), m.build_share ?? '', m.late]);
  }
  if (r.build_target) {
    const ok = r.totals.build_share === null ? 'Aucun temps saisi' : r.totals.build_share >= r.build_target ? 'Atteint' : 'Non atteint';
    lines.push([], ['Objectif Build (% du temps)', 'Part Build (%)', 'Résultat'], [r.build_target, r.totals.build_share ?? '', ok]);
  }
  const g = r.guichet, sat = (v) => (v === null || v === undefined ? '' : String(v).replace('.', ','));
  lines.push([], ['Guichet', 'Demandes reçues', 'Demandes réglées', 'Avis', 'Satisfaction moyenne (/5)', 'Signalées non résolues',
    'Prises en charge', 'dont dans les délais', 'Réglées (délais suivis)', 'dont dans les délais'],
  ['', g.received, g.resolved, g.rated, sat(g.satisfaction), g.unsolved, g.sla.taken, g.sla.taken_ok, g.sla.resolved, g.sla.resolved_ok]);
  lines.push([], ['Membre', 'Avis reçus', 'Satisfaction moyenne (/5)']);
  for (const m of r.members.filter((x) => x.rated)) lines.push([m.name, m.rated, sat(m.satisfaction)]);
  sendCsv(res, `rapport-${r.from}-au-${r.to}.csv`, lines);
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


// ---------- Guichet : demandes des collègues (sans compte) ----------
// Le demandeur reçoit un lien secret par demande (gardé dans son navigateur) et, si l'e-mail est
// configuré, un lien valable 30 jours vers toutes ses demandes. L'équipe trie, prend en charge et règle.
const G = {
  name: env.GUICHET_NOM || 'Service informatique',
  hours: parseHours(env.GUICHET_HEURES || '08:00-12:00,13:00-17:00'),
  days: (env.GUICHET_JOURS || '12345').replace(/[^0-6]/g, '') || '12345',
  domains: (env.GUICHET_DOMAINES || '').split(',').map((d) => d.trim().toLowerCase().replace(/^@/, '')).filter(Boolean),
  maxFile: Math.min(MAX_FILE, 10 * 1024 * 1024),
};
// Délais de prise en charge et de résolution par priorité, de l'urgente à la basse (heures ouvrées).
G.delays = parseDelays(env.GUICHET_DELAIS || '1h/4h,4h/1j,1j/3j,2j/5j', G.hours);
const CATS = {
  ordinateur: { label: 'Ordinateur', minutes: 45 },
  imprimante: { label: 'Imprimante', minutes: 30 },
  reseau: { label: 'Internet / réseau', minutes: 45 },
  logiciel: { label: 'Logiciel / application', minutes: 30 },
  compte: { label: 'Compte / mot de passe', minutes: 15 },
  telephone: { label: 'Téléphone', minutes: 20 },
  materiel: { label: 'Nouveau matériel', minutes: 60 },
  autre: { label: 'Autre', minutes: 30 },
};
const GUEST_EXT = /\.(png|jpe?g|gif|webp|heic|heif|pdf|txt|log)$/i;
const hits = new Map();
function limit(key, max, ms) {
  const t = Date.now(), l = (hits.get(key) || []).filter((x) => t - x < ms);
  if (l.length >= max) throw new Err(429, 'Trop d’envois en peu de temps. Réessayez un peu plus tard.');
  if (hits.size > 20000) hits.clear();
  l.push(t);
  hits.set(key, l);
}
const clientIp = (req) => (env.TRUST_PROXY === 'true' ? String(req.headers['x-forwarded-for'] || '').split(',').pop().trim() : req.socket.remoteAddress);
const fmtWhen = (iso) => new Date(iso).toLocaleString('fr-FR', { weekday: 'long', day: 'numeric', month: 'long', hour: '2-digit', minute: '2-digit' });
function guestLink(mail) {
  const tok = crypto.randomBytes(24).toString('base64url');
  run('INSERT INTO guest_links VALUES(?,?,?)', sha(tok), mail, Date.now() + 30 * 864e5);
  return `${APP_URL}/guichet#lien=${tok}`;
}
const guestLinkOk = (tok) => (tok ? get('SELECT * FROM guest_links WHERE token=? AND expires>?', sha(String(tok)), Date.now()) : null);
function mailGuest(r, subject, body) {
  if (!mailer) return;
  sendMail(r.email, `${subject} — ${G.name}`, `Bonjour ${r.name},\n\n${body}\n\n${G.name}\n`)
    .catch((e) => console.error('E-mail non envoyé à', r.email, ':', e.message));
}
const request = (id) => get('SELECT * FROM requests WHERE id=?', Number(id)) || (() => { throw new Err(404, 'Cette demande n’existe plus.'); })();
const triageOrder = () => all("SELECT id FROM requests WHERE state='new' ORDER BY urgency DESC, created_at, id").map((r) => r.id);

// File d'attente de chaque technicien : la demande en cours d'abord, puis par priorité et par ancienneté.
// L'heure prévue additionne le temps restant des demandes placées avant, sur les heures ouvrées.
const RANK = { doing: 0, todo: 1, blocked: 2 };
function queues() {
  const rows = all(`SELECT r.id, r.planned_at, r.created_at, t.assignee_id, t.status, t.priority, t.minutes, t.progress
    FROM requests r JOIN tasks t ON t.id=r.task_id WHERE r.state='taken' AND t.status<>'done'`);
  rows.sort((a, b) => RANK[a.status] - RANK[b.status] || b.priority - a.priority || a.created_at.localeCompare(b.created_at) || a.id - b.id);
  const out = new Map(), cursor = new Map();
  for (const x of rows) {
    if (x.status === 'blocked') { out.set(x.id, { ahead: null, eta: null, manual: false }); continue; }
    const c = cursor.get(x.assignee_id) || { at: addWork(new Date(), 0, G.hours, G.days), n: 0 };
    const left = Math.max(5, Math.round(((x.minutes || 30) * (100 - x.progress)) / 100));
    const planned = x.planned_at ? new Date(x.planned_at) : null;
    // Heure fixée par le technicien (« je passe à 14 h ») : elle prime sur l'estimation.
    const manual = !!planned && planned > c.at;
    const eta = manual ? new Date(planned.getTime() + left * 6e4) : addWork(c.at, left, G.hours, G.days);
    out.set(x.id, { ahead: c.n, eta: eta.toISOString(), manual });
    cursor.set(x.assignee_id, { at: eta, n: c.n + 1 });
  }
  return out;
}

// Délais (SLA) d'une demande ouverte, comptés depuis son arrivée selon la priorité de sa tâche
// (ou l'urgence choisie par le demandeur tant qu'elle n'est pas prise en charge).
function sla(r, t, at = new Date()) {
  if (!['new', 'taken'].includes(r.state)) return null;
  const priority = t?.priority ?? r.urgency, d = G.delays[priority] || G.delays[2], from = new Date(r.created_at);
  const takeBy = addWork(from, d.take, G.hours, G.days), fixBy = addWork(from, d.fix, G.hours, G.days);
  const takenAt = r.state === 'taken' && r.taken_at ? new Date(r.taken_at) : null;
  const doneAt = r.state === 'taken' && t?.status === 'done' && t.done_at ? new Date(t.done_at) : null;
  const take = delayState(takeBy, takenAt, at, d.take, G.hours, G.days), fix = delayState(fixBy, doneAt, at, d.fix, G.hours, G.days);
  return { priority, take_by: takeBy.toISOString(), fix_by: fixBy.toISOString(), take, fix, late: take === 'late' || fix === 'late' };
}
// Délai dépassé : le responsable est prévenu une fois par délai (et le technicien pour la résolution).
function slaAlerts() {
  const admins = all("SELECT id FROM users WHERE role='admin' AND active=1").map((u) => u.id);
  let changed = false;
  for (const r of all("SELECT * FROM requests WHERE state IN ('new','taken') AND sla_alert<3")) {
    const t = r.task_id ? get('SELECT * FROM tasks WHERE id=?', r.task_id) : null;
    const s = sla(r, t);
    let bits = r.sla_alert;
    if (s?.take === 'late' && !(bits & 1)) {
      bits |= 1;
      notify(admins, null, null, `Délai dépassé : la demande n° ${r.id} « ${r.title} » devait être prise en charge avant ${fmtWhen(s.take_by)}`,
        `${r.name}${r.place ? ` (${r.place})` : ''}`);
    }
    if (s?.fix === 'late' && !(bits & 2)) {
      bits |= 2;
      notify([...admins, t?.assignee_id], null, t?.id ?? null, `Délai dépassé : « ${r.title} » devait être réglée avant ${fmtWhen(s.fix_by)}`,
        `Demande n° ${r.id} de ${r.name}`);
      if (t) log(t.id, null, `Délai de résolution dépassé (${fmtWhen(s.fix_by)})`);
    }
    if (bits !== r.sla_alert) { run('UPDATE requests SET sla_alert=? WHERE id=?', bits, r.id); changed = true; }
  }
  return changed;
}

// Ce que voit le demandeur : pas les autres demandes, seulement leur nombre.
function guestView(r, q, tri) {
  const t = r.task_id ? get('SELECT * FROM tasks WHERE id=?', r.task_id) : null;
  const who = t ? get('SELECT name FROM users WHERE id=?', t.assignee_id)?.name : null;
  const s = q.get(r.id) || {};
  const done = r.state === 'taken' && t?.status === 'done';
  const step = r.state !== 'taken' || !t ? 0 : done ? 3 : t.status === 'todo' ? 1 : 2;
  return {
    id: r.id, title: r.title, details: r.details, place: r.place, category: r.category, category_label: CATS[r.category]?.label || r.category,
    urgency: r.urgency, created_at: r.created_at, state: r.state, step, status: t?.status || null, assignee: who || null,
    ahead: s.ahead ?? null, eta: s.eta || null, manual: !!s.manual, planned_at: r.planned_at,
    waiting: r.state === 'new' ? tri.indexOf(r.id) : null, done_at: done ? t.done_at : null, note: r.note,
    solved: r.solved, reopened: r.reopened, files: get('SELECT COUNT(*) n FROM request_files WHERE request_id=?', r.id).n,
    review: get('SELECT solved, rating, comment, created_at FROM feedback WHERE request_id=? ORDER BY id DESC LIMIT 1', r.id) || null,
    can_cancel: r.state === 'new' || (r.state === 'taken' && !!t && !done),
    can_review: done && r.solved === null,
  };
}
// Ce que voit l'équipe : tout, sauf le jeton.
function teamView(r, q, tri) {
  const { token: _, ...x } = r;
  const s = q.get(r.id) || {};
  const t = r.task_id ? get('SELECT assignee_id, status, priority, done_at FROM tasks WHERE id=?', r.task_id) : null;
  return {
    ...x, sla: sla(r, t), category_label: CATS[r.category]?.label || r.category, default_minutes: CATS[r.category]?.minutes || 30,
    assignee_id: t?.assignee_id ?? null, task_status: t?.status ?? null, ahead: s.ahead ?? null, eta: s.eta || null, manual: !!s.manual,
    waiting: r.state === 'new' ? tri.indexOf(r.id) : null,
    files: all('SELECT id, name, size FROM request_files WHERE request_id=? ORDER BY created_at', r.id),
    feedback: all('SELECT id, solved, rating, comment, assignee_id, created_at FROM feedback WHERE request_id=? ORDER BY id', r.id),
  };
}
function teamRequests() {
  const q = queues(), tri = triageOrder(), since = new Date(Date.now() - 30 * 864e5).toISOString();
  return all(`SELECT * FROM requests WHERE state='new' OR updated_at>?
      OR (state='taken' AND task_id IN (SELECT id FROM tasks WHERE status<>'done')) ORDER BY id DESC LIMIT 300`, since)
    .map((r) => teamView(r, q, tri));
}
// Demandeur reconnu par le jeton de sa demande, ou par son lien e-mail.
function guestAccess(body) {
  if (body.token) {
    const r = get('SELECT * FROM requests WHERE token=?', sha(String(body.token)));
    if (r) return r;
  }
  const l = guestLinkOk(body.lien);
  const r = l && body.id && get('SELECT * FROM requests WHERE id=? AND email=?', Number(body.id), l.email);
  if (r) return r;
  throw new Err(404, 'Demande introuvable. Le lien a peut-être expiré.');
}
// Tâche liée terminée : accusé au demandeur, qui confirme (ou non) et donne son avis.
function requestDone(taskId, user) {
  const r = get("SELECT * FROM requests WHERE task_id=? AND state='taken'", taskId);
  if (!r) return;
  run('UPDATE requests SET updated_at=? WHERE id=?', now(), r.id);
  mailGuest(r, `Demande n° ${r.id} réglée`, `${user.name} a réglé votre demande « ${r.title} ».\n\n`
    + `Le problème est-il vraiment résolu ? Dites-le-nous en un clic et donnez votre avis :\n${guestLink(r.email)}\n\n`
    + 'Si le problème continue, votre demande sera rouverte aussitôt.');
}

on('GET', '/api/guichet/config', () => ({
  name: G.name, mail: !!mailer, domains: G.domains, maxFile: G.maxFile,
  categories: Object.entries(CATS).map(([id, c]) => ({ id, label: c.label })),
}), { open: true });

on('POST', '/api/guichet/demandes', ({ req, body }) => {
  // Champ invisible rempli : un robot. On fait comme si de rien n'était.
  if (body.site_web) return { id: 0, token: crypto.randomBytes(24).toString('base64url') };
  limit(`g:${clientIp(req)}`, 30, 3600e3);
  const masked = maskFields(body, ['title', 'details']);
  const name = text(body.name, 'Votre nom', 80, true), mail = email(body.email);
  if (G.domains.length && !G.domains.some((d) => mail.endsWith(`@${d}`))) {
    throw new Err(400, `Utilisez votre adresse e-mail professionnelle (${G.domains.map((d) => `@${d}`).join(', ')}).`);
  }
  if (!Object.hasOwn(CATS, body.category)) throw new Err(400, 'Choisissez le type de problème.');
  const title = text(body.title, 'Votre problème en une phrase', 160, true), details = text(body.details, 'Détails', 5000);
  const place = text(body.place, 'Bureau ou service', 120), urgency = int(body.urgency ?? 2, 'Urgence', 1, 4);
  limit(`m:${mail}`, 10, 3600e3);
  const token = crypto.randomBytes(24).toString('base64url');
  const r = tx(() => {
    const id = Number(run(`INSERT INTO requests(token,name,email,place,category,title,details,urgency,created_at,updated_at)
      VALUES(?,?,?,?,?,?,?,?,?,?)`, sha(token), name, mail, place, body.category, title, details, urgency, now(), now()).lastInsertRowid);
    return request(id);
  });
  const admins = all("SELECT id FROM users WHERE role='admin' AND active=1").map((u) => u.id), duty = onDuty();
  // Hors des heures de bureau, seule « Plusieurs personnes bloquées » réveille la personne de garde.
  tell(admins, null, `Nouvelle demande au guichet : ${title} (${name}${place ? `, ${place}` : ''})`, details, duty,
    duty && urgency === 4 ? duty.user_id : null);
  mailGuest(r, `Demande n° ${r.id} bien reçue`, `Nous avons bien reçu votre demande « ${title} ».\n`
    + 'Un technicien va la prendre en charge. Vous verrez qui s’en occupe et l’heure prévue sur la page de suivi :\n'
    + `${guestLink(mail)}`);
  broadcast();
  return { id: r.id, token, masked };
}, { open: true });

on('POST', '/api/guichet/fichiers', async ({ req, url }) => {
  limit(`f:${clientIp(req)}`, 60, 3600e3);
  const r = get('SELECT * FROM requests WHERE token=?', sha(String(req.headers['x-suivi'] || '')));
  if (!r) throw new Err(404, 'Demande introuvable.');
  if (!['new', 'taken'].includes(r.state)) throw new Err(400, 'Cette demande est close.');
  const name = text(url.searchParams.get('name'), 'Nom du fichier', 200, true).replace(/[\x00-\x1f\/\\]/g, '_');
  if (!GUEST_EXT.test(name)) throw new Err(400, 'Joignez une image (capture, photo), un PDF ou un fichier texte.');
  if (get('SELECT COUNT(*) n FROM request_files WHERE request_id=?', r.id).n >= 5) throw new Err(400, '5 fichiers maximum par demande.');
  if (Number(req.headers['content-length'] || 0) > G.maxFile) throw new Err(413, `Fichier trop lourd (${G.maxFile / 1048576} Mo maximum).`);
  const id = crypto.randomUUID(), dest = path.join(UPLOADS, id);
  let size = 0;
  const cap = new Transform({ transform(c, _, cb) { size += c.length; cb(size > G.maxFile ? new Err(413, 'Fichier trop lourd.') : null, c); } });
  try {
    await pipeline(req, cap, fs.createWriteStream(dest));
    if (!size) throw new Err(400, 'Ce fichier est vide.');
    run('INSERT INTO request_files VALUES(?,?,?,?,?)', id, r.id, name, size, now());
  } catch (e) { fs.rmSync(dest, { force: true }); throw e; }
  if (r.task_id) log(r.task_id, null, `${r.name} a joint le fichier ${name}`);
  broadcast(r.task_id);
  return { ok: true };
}, { open: true, raw: true });

on('POST', '/api/guichet/suivi', ({ req, body }) => {
  limit(`s:${clientIp(req)}`, 240, 60e3);
  const rows = new Map();
  for (const tk of (Array.isArray(body.tokens) ? body.tokens : []).slice(0, 50)) {
    const r = get('SELECT * FROM requests WHERE token=?', sha(String(tk)));
    if (r) rows.set(r.id, r);
  }
  const l = guestLinkOk(body.lien);
  if (l) for (const r of all('SELECT * FROM requests WHERE email=? ORDER BY id DESC LIMIT 50', l.email)) rows.set(r.id, r);
  const q = queues(), tri = triageOrder();
  return {
    lien: body.lien ? (l ? { email: l.email } : null) : undefined,
    demandes: [...rows.values()].sort((a, b) => b.id - a.id).map((r) => guestView(r, q, tri)),
  };
}, { open: true });

on('POST', '/api/guichet/annuler', ({ req, body }) => tx(() => {
  limit(`a:${clientIp(req)}`, 60, 3600e3);
  const r = guestAccess(body);
  const t = r.task_id ? get('SELECT * FROM tasks WHERE id=?', r.task_id) : null;
  if (!(r.state === 'new' || (r.state === 'taken' && t && t.status !== 'done'))) throw new Err(400, 'Cette demande ne peut plus être annulée.');
  run("UPDATE requests SET state='cancelled', updated_at=? WHERE id=?", now(), r.id);
  if (t) {
    log(t.id, null, `${r.name} a annulé sa demande`);
    notify([t.assignee_id], null, t.id, `${r.name} a annulé sa demande : ${t.title}`);
  }
  broadcast(t?.id);
  return { ok: true };
}), { open: true });

on('POST', '/api/guichet/avis', ({ req, body }) => tx(() => {
  limit(`v:${clientIp(req)}`, 60, 3600e3);
  const r = guestAccess(body);
  const t = r.task_id ? get('SELECT * FROM tasks WHERE id=?', r.task_id) : null;
  if (!(r.state === 'taken' && t?.status === 'done' && r.solved === null)) throw new Err(400, 'Vous pourrez donner votre avis une fois la demande réglée.');
  if (typeof body.solved !== 'boolean') throw new Err(400, 'Dites-nous si le problème est résolu.');
  const rating = int(body.rating, 'Votre satisfaction', 1, 5);
  const comment = text(body.comment, body.solved ? 'Commentaire' : 'Ce qui ne fonctionne pas', 2000, !body.solved);
  run('INSERT INTO feedback(request_id,task_id,assignee_id,solved,rating,comment,created_at) VALUES(?,?,?,?,?,?,?)',
    r.id, t.id, t.assignee_id, body.solved ? 1 : 0, rating, comment, now());
  if (body.solved) {
    run('UPDATE requests SET solved=1, updated_at=? WHERE id=?', now(), r.id);
    log(t.id, null, `${r.name} confirme que le problème est résolu (satisfaction ${rating}/5)${comment ? ` : « ${comment} »` : ''}`);
    notify([t.assignee_id], null, t.id, `${r.name} confirme que « ${t.title} » est résolu — satisfaction ${rating}/5`, comment);
  } else {
    // Pas résolu : la demande revient dans la file du même technicien.
    run("UPDATE tasks SET status='todo', progress=0, done_at=NULL, due=?, updated_at=? WHERE id=?", today(), now(), t.id);
    run('UPDATE requests SET reopened=reopened+1, planned_at=NULL, updated_at=? WHERE id=?', now(), r.id);
    log(t.id, null, `${r.name} indique que le problème n’est pas résolu : « ${comment} ». Demande rouverte.`);
    notify([t.assignee_id, t.creator_id], null, t.id, `Demande rouverte : ${r.name} indique que « ${t.title} » n’est pas résolu`, comment);
  }
  broadcast(t.id);
  return { ok: true };
}), { open: true });

on('POST', '/api/guichet/rappel', ({ req, body }) => {
  const mail = email(body.email);
  limit(`r:${clientIp(req)}`, 10, 3600e3);
  limit(`r:${mail}`, 3, 3600e3);
  if (!mailer) throw new Err(400, 'L’envoi d’e-mails n’est pas configuré. Ouvrez vos demandes depuis le navigateur où vous les avez créées.');
  const last = get('SELECT * FROM requests WHERE email=? ORDER BY id DESC LIMIT 1', mail);
  // Même réponse que l'adresse soit connue ou non.
  if (last) mailGuest(last, 'Vos demandes', `Voici le lien vers toutes vos demandes (valable 30 jours) :\n${guestLink(mail)}`);
  return { ok: true };
}, { open: true });

// Côté équipe : trier, prendre en charge, fixer une heure, clore sans suite.
on('POST', '/api/requests/(\\d+)/assign', ({ user, p, body }) => tx(() => {
  const r = request(p[0]);
  if (r.state !== 'new') throw new Err(400, 'Cette demande a déjà été prise en charge ou close.');
  const a = assigneeFor(user, body.assignee_id);
  const prio = int(body.priority ?? r.urgency, 'Priorité', 1, 4);
  const min = int(body.minutes ?? CATS[r.category]?.minutes ?? 30, 'Durée', 1, 600000);
  const desc = `${r.details ? `${r.details}\n\n` : ''}Demande n° ${r.id} de ${r.name}${r.place ? ` (${r.place})` : ''} — ${r.email}`;
  const id = Number(run(`INSERT INTO tasks(title,description,assignee_id,creator_id,priority,minutes,due,created_at,updated_at)
    VALUES(?,?,?,?,?,?,?,?,?)`, r.title, desc, a.id, user.id, prio, min, today(), now(), now()).lastInsertRowid);
  run("UPDATE requests SET state='taken', task_id=?, taken_at=?, updated_at=? WHERE id=?", id, now(), now(), r.id);
  log(id, user, a.id === user.id ? `a pris en charge la demande n° ${r.id} de ${r.name}` : `a confié la demande n° ${r.id} de ${r.name} à ${a.name}`);
  const s = queues().get(r.id);
  if (s?.eta) run('UPDATE tasks SET due=? WHERE id=?', today(new Date(s.eta)), id);
  notify([a.id], user, id, `${user.name} vous a confié une demande du guichet : ${r.title}`, desc);
  mailGuest(r, `Demande n° ${r.id} prise en charge`, `${a.name} s’occupe de votre demande « ${r.title} ».\n`
    + `${s?.eta ? `Heure prévue : ${fmtWhen(s.eta)} (estimation).\n` : ''}`
    + `${s?.ahead ? `Demandes à régler avant la vôtre : ${s.ahead}.\n` : 'Votre demande est la prochaine.\n'}`
    + `\nSuivre votre demande : ${guestLink(r.email)}`);
  return { ok: true, id, task: id };
}));

on('POST', '/api/requests/(\\d+)/close', ({ user, p, body }) => {
  if (!isAdmin(user)) deny('Seul le responsable peut clore une demande sans suite.');
  const r = request(p[0]);
  if (r.state !== 'new') throw new Err(400, 'Seule une demande à trier peut être close sans suite.');
  const note = text(body.note, 'Message au demandeur', 1000, true);
  run("UPDATE requests SET state='closed', note=?, updated_at=? WHERE id=?", note, now(), r.id);
  mailGuest(r, `Demande n° ${r.id} close`, `Votre demande « ${r.title} » a été close.\nMessage de l’équipe : ${note}\n\nVos demandes : ${guestLink(r.email)}`);
  return { ok: true };
});

on('PATCH', '/api/requests/(\\d+)', ({ user, p, body }) => {
  const r = request(p[0]);
  if (r.state !== 'taken' || !r.task_id) throw new Err(400, 'Cette demande n’est pas en cours de traitement.');
  canWork(user, task(r.task_id));
  let at = null;
  if (body.planned_at) {
    const d = new Date(String(body.planned_at));
    if (Number.isNaN(d.getTime()) || d < Date.now() - 864e5 || d > Date.now() + 90 * 864e5) throw new Err(400, 'Heure prévue non valide.');
    at = d.toISOString();
  }
  run('UPDATE requests SET planned_at=?, updated_at=? WHERE id=?', at, now(), r.id);
  log(r.task_id, user, at ? `a prévu d’intervenir ${fmtWhen(at)}` : 'a retiré l’heure d’intervention prévue');
  if (at) mailGuest(r, `Demande n° ${r.id} : intervention prévue`, `${user.name} prévoit d’intervenir ${fmtWhen(at)} pour « ${r.title} ».\n\nSuivre votre demande : ${guestLink(r.email)}`);
  return { ok: true, task: r.task_id };
});

on('POST', '/api/tasks', ({ user, body }) => tx(() => {
  guardSecrets(body, ['title', 'description']);
  const a = assigneeFor(user, body.assignee_id);
  const title = text(body.title, 'Titre', 200, true), desc = text(body.description, 'Description', 10000);
  const prio = int(body.priority ?? 2, 'Priorité', 1, 4), min = int(body.minutes ?? 0, 'Durée', 0, 600000);
  const steps = stepList(body.steps);
  const repeat = body.days !== undefined || body.monthday !== undefined;
  if (repeat && steps.length) throw new Err(400, 'Les étapes ne s’appliquent pas aux tâches répétées.');
  if (repeat) { // tâche répétée : chaque semaine certains jours (days), ou chaque mois le même jour (monthday)
    if (body.days !== undefined && body.monthday !== undefined) throw new Err(400, 'Choisissez des jours de la semaine ou un jour du mois, pas les deux.');
    const monthday = body.monthday === undefined ? null : int(body.monthday, 'Jour du mois', 1, 31);
    const days = monthday ? '' : [...new Set(String(body.days))].filter((c) => '0123456'.includes(c)).sort().join('');
    if (!monthday && !days) throw new Err(400, 'Choisissez au moins un jour de la semaine.');
    run('INSERT INTO routines(title,description,days,monthday,assignee_id,creator_id,priority,minutes) VALUES(?,?,?,?,?,?,?,?)',
      title, desc, days, monthday, a.id, user.id, prio, min);
    spawnRoutines();
    notify([a.id], user, null, `${user.name} vous a confié une tâche ${monthday ? 'mensuelle' : 'quotidienne'} : ${title}`);
    return { ok: true, next: today(nextRun({ days, monthday })) };
  }
  const gear = assetRef(body.asset_id);
  const labels = labelList(body.labels);
  const id = Number(run(`INSERT INTO tasks(title,description,project_id,assignee_id,creator_id,priority,minutes,due,asset_id,labels,created_at,updated_at)
    VALUES(?,?,?,?,?,?,?,?,?,?,?,?)`, title, desc, project(body.project_id), a.id, user.id, prio, min, date(body.due), gear?.id ?? null, labels, now(), now()).lastInsertRowid);
  steps.forEach((x, i) => run('INSERT INTO steps(task_id,title,position,created_at) VALUES(?,?,?,?)', id, x, i + 1, now()));
  const model = body.template_id ? get('SELECT title FROM templates WHERE id=?', Number(body.template_id))?.title : null;
  log(id, user, model ? `a créé la tâche à partir du modèle « ${model} »` : 'a créé la tâche');
  if (gear) log(id, user, `a rattaché le matériel ${gear.tag}`);
  notify([a.id], user, id, `${user.name} vous a assigné : ${title}`, desc);
  return { id, task: id };
}));

on('PATCH', '/api/tasks/(\\d+)', ({ user, p, body }) => tx(() => {
  const t = task(p[0]);
  if (!works(user, t)) deny('Seuls la personne assignée, ses aides et le responsable peuvent modifier cette tâche.');
  guardSecrets(body, ['title', 'description', 'solution']);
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
  if ('asset_id' in body) n.asset_id = assetRef(body.asset_id)?.id ?? null;
  if ('labels' in body) n.labels = labelList(body.labels);
  if ('solution' in body) n.solution = text(body.solution, 'Solution', 2000);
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
  if (n.asset_id !== t.asset_id) log(t.id, user, n.asset_id ? `a rattaché le matériel ${asset(n.asset_id).tag}` : 'a retiré le matériel');
  if (n.solution !== t.solution) log(t.id, user, !n.solution ? 'a retiré la solution' : t.solution ? 'a modifié la solution' : 'a noté la solution');
  if (n.labels !== t.labels) log(t.id, user, labelsOf(n).length ? `a changé les étiquettes : ${labelsOf(n).join(', ')}` : 'a retiré les étiquettes');
  run(`UPDATE tasks SET title=?,description=?,project_id=?,assignee_id=?,priority=?,status=?,progress=?,minutes=?,due=?,asset_id=?,solution=?,labels=?,updated_at=?,done_at=? WHERE id=?`,
    n.title, n.description, n.project_id, n.assignee_id, n.priority, n.status, n.progress, n.minutes, n.due, n.asset_id, n.solution, n.labels, now(), n.done_at, t.id);
  if (n.assignee_id !== t.assignee_id) notify([n.assignee_id], user, t.id, `${user.name} vous a assigné : ${n.title}`, n.description);
  if (n.status !== t.status && (n.status === 'done' || n.status === 'blocked') && !t.routine_id) {
    notify([t.creator_id, n.assignee_id], user, t.id, `${user.name} a marqué « ${n.title} » comme ${STATUS[n.status].toLowerCase()}`);
  }
  if (n.status !== t.status && n.status === 'done') { requestDone(t.id, user); freed(t, user); }
  // Commencer une tâche qui attend encore une autre : rien n'est bloqué, la réponse prévient.
  const waiting = n.status === 'doing' && t.status !== 'doing' ? openBlockers(t.id) : [];
  return { ok: true, task: t.id, wip: overLimit(t), ...(waiting.length ? { waiting } : {}) };
}));

on('POST', '/api/tasks/(\\d+)/deps', ({ user, p, body }) => tx(() => {
  const t = task(p[0]);
  if (!works(user, t)) deny('Seuls la personne assignée, ses aides et le responsable peuvent modifier cette tâche.');
  const b = get('SELECT * FROM tasks WHERE id=?', Number(body.blocker_id));
  if (!b) throw new Err(400, 'Cette tâche est introuvable.');
  if (b.id === t.id) throw new Err(400, 'Une tâche ne peut pas s’attendre elle-même.');
  if (reaches(b.id, t.id)) throw new Err(400, `Impossible : « ${b.title} » attend déjà « ${t.title} ».`);
  if (run('INSERT OR IGNORE INTO deps(task_id,blocker_id,created_at) VALUES(?,?,?)', t.id, b.id, now()).changes) {
    log(t.id, user, `attend maintenant « ${b.title} »`);
    log(b.id, user, `« ${t.title} » attend cette tâche`);
    if (b.status !== 'done') notify([b.assignee_id], user, b.id, `« ${t.title} » attend que « ${b.title} » soit terminée`);
  }
  return { ok: true };
}));

on('DELETE', '/api/tasks/(\\d+)/deps/(\\d+)', ({ user, p }) => tx(() => {
  const t = task(p[0]);
  if (!works(user, t)) deny('Seuls la personne assignée, ses aides et le responsable peuvent modifier cette tâche.');
  const b = get('SELECT title FROM tasks WHERE id=?', Number(p[1]));
  if (run('DELETE FROM deps WHERE task_id=? AND blocker_id=?', t.id, Number(p[1])).changes && b) log(t.id, user, `n’attend plus « ${b.title} »`);
  return { ok: true };
}));

on('DELETE', '/api/tasks/(\\d+)', ({ user, p }) => {
  const t = task(p[0]);
  if (!owns(user, t)) deny('Seul le créateur de la tâche ou le responsable peut la supprimer.');
  if (t.routine_id && get('SELECT 1 FROM routines WHERE id=? AND active=1', t.routine_id) && t.due === today()) {
    throw new Err(400, 'Cette tâche se répète. Arrêtez d’abord la répétition dans « Projets et routines ».');
  }
  const files = all('SELECT id FROM files WHERE task_id=?', t.id);
  // Demande du guichet liée : elle revient « à trier », sauf si elle était déjà réglée.
  run(`UPDATE requests SET state=CASE WHEN state='taken' AND ?<>'done' THEN 'new' WHEN state='taken' THEN 'closed' ELSE state END,
    task_id=NULL, planned_at=NULL, taken_at=NULL, updated_at=? WHERE task_id=?`, t.status, now(), t.id);
  run('DELETE FROM tasks WHERE id=?', t.id);
  for (const f of files) fs.rmSync(path.join(UPLOADS, f.id), { force: true });
  return { ok: true };
});

on('POST', '/api/tasks/(\\d+)/comments', ({ user, p, body }) => tx(() => {
  const t = task(p[0]);
  guardSecrets(body, ['body']);
  const msg = text(body.body, 'Message', 5000, true);
  run('INSERT INTO comments(task_id,user_id,body,created_at) VALUES(?,?,?,?)', t.id, user.id, msg, now());
  // @Prénom : la personne mentionnée reçoit sa propre alerte, puis suit la discussion comme si elle y avait écrit.
  const members = all('SELECT id, name FROM users WHERE active=1');
  const named = findMentions(msg, members).filter((u) => u.id !== user.id);
  const earlier = all('SELECT body FROM comments WHERE task_id=?', t.id).flatMap((c) => findMentions(c.body, members).map((u) => u.id));
  const people = all(`SELECT user_id id FROM comments WHERE task_id=? UNION SELECT to_id FROM help WHERE task_id=? AND status IN('open','accepted')`, t.id, t.id);
  notify(named.map((u) => u.id), user, t.id, `${user.name} vous mentionne dans « ${t.title} »`, msg);
  const told = new Set(named.map((u) => u.id));
  notify([t.assignee_id, t.creator_id, ...people.map((x) => x.id), ...earlier].filter((id) => !told.has(id)), user, t.id, `${user.name} a écrit sur « ${t.title} »`, msg);
  return { ok: true, task: t.id, mentioned: named.map((u) => ({ id: u.id, name: u.name })) };
}));

on('POST', '/api/tasks/(\\d+)/help', ({ user, p, body }) => tx(() => {
  const t = task(p[0]);
  if (!isAdmin(user) && t.assignee_id !== user.id) deny('Seule la personne assignée peut demander de l’aide sur cette tâche.');
  guardSecrets(body, ['message']);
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
    // Base de mots de passe, clé privée, ou fichier texte qui en contient : on prévient avant de le joindre.
    const found = url.searchParams.get('secrets') === 'keep' ? null
      : secretFile(name, textLike(name) && size <= 1048576 ? fs.readFileSync(dest) : null);
    if (found) {
      throw new Err(422, `Ce fichier semble contenir ${SECRET_LABELS[found.kind]}. Toute l’équipe peut le télécharger : `
        + 'rangez plutôt les mots de passe dans le gestionnaire de l’équipe.', { secret: { kinds: [SECRET_LABELS[found.kind]], preview: found.preview, maskable: false } });
    }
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
  sendFile(res, url, f);
});
function sendFile(res, url, f) {
  const type = url.searchParams.has('voir') ? INLINE[f.name.split('.').pop().toLowerCase()] : null;
  res.writeHead(200, {
    'Content-Type': type || 'application/octet-stream', 'Content-Length': f.size, 'Cache-Control': 'private, max-age=86400',
    'Content-Disposition': `${type ? 'inline' : 'attachment'}; filename*=UTF-8''${encodeURIComponent(f.name).replace(/['()*]/g, (c) => `%${c.charCodeAt(0).toString(16)}`)}`,
  });
  fs.createReadStream(path.join(UPLOADS, f.id)).on('error', () => res.destroy()).pipe(res);
}
on('GET', '/api/request-files/([0-9a-f-]{36})', ({ p, res, url }) => {
  const f = get('SELECT * FROM request_files WHERE id=?', p[0]);
  if (!f) throw new Err(404, 'Fichier introuvable.');
  sendFile(res, url, f);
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
// ---------- Base de connaissances : la solution notée en fin de tâche ----------
// Recherche sans accents ni pluriels (« imprimantes bloquées » trouve « Imprimante bloquée »), et solutions proches d'une tâche.
const STOP = new Set(('le la les un une des du de au aux et ou en sur sous pour par avec sans dans ne pas plus que qui quoi est sont ce cet ' +
  'cette ces mon ma mes ton ta tes son sa ses notre nos votre vos leur leurs il elle on nous vous ils elles je tu se lui eux tres bien ' +
  'tout tous toute toutes fait faire etre avoir encore deja apres avant depuis comme mais donc car').split(' '));
const fold = (v) => String(v || '').normalize('NFD').replace(/\p{Diacritic}/gu, '').toLowerCase();
const stem = (w) => (w.length > 3 ? w.replace(/[sx]$/, '').replace(/e+$/, '') : w);
const keywords = (v) => [...new Set(fold(v).split(/[^a-z0-9]+/).filter((w) => w.length >= 2 && !STOP.has(w)).map(stem))];
const SOLVED = `SELECT t.id, t.title, t.description, t.solution, t.assignee_id, t.status, t.done_at, t.updated_at, t.asset_id,
  a.tag asset_tag, a.model asset_model FROM tasks t LEFT JOIN assets a ON a.id=t.asset_id WHERE t.solution<>''`;
const solutionView = (t, score = 0) => ({
  id: t.id, title: t.title, solution: t.solution, assignee_id: t.assignee_id, status: t.status, done_at: t.done_at,
  asset: t.asset_id ? { id: t.asset_id, tag: t.asset_tag, model: t.asset_model } : null, score,
});

// Solutions proches d'une tâche : au moins deux mots de son titre en commun (un seul si le titre n'en a qu'un),
// le même matériel comptant pour un mot. Trois au plus, les plus proches d'abord.
function similarTo(t, rows = all(`${SOLVED} ORDER BY COALESCE(t.done_at, t.updated_at) DESC, t.id DESC`)) {
  const key = keywords(t.title);
  if (!key.length) return [];
  const need = Math.min(2, key.length), found = [];
  for (const r of rows) {
    if (r.id === t.id) continue;
    const mine = new Set(keywords(`${r.title} ${r.solution}`));
    const n = key.filter((w) => mine.has(w)).length + (t.asset_id && r.asset_id === t.asset_id ? 1 : 0);
    if (n >= need) found.push([n, r]);
  }
  found.sort((a, b) => b[0] - a[0]);
  return found.slice(0, 3).map(([n, r]) => solutionView(r, n));
}

on('GET', '/api/solutions', ({ url }) => {
  const rows = all(`${SOLVED} ORDER BY COALESCE(t.done_at, t.updated_at) DESC, t.id DESC`);
  if (url.searchParams.has('similar')) return { solutions: similarTo(task(url.searchParams.get('similar')), rows) };
  // Recherche : chaque mot cherché doit se trouver (début de mot) dans le titre, la solution, la description ou le matériel.
  const q = keywords(url.searchParams.get('q'));
  if (!q.length) return { solutions: rows.slice(0, 30).map((r) => solutionView(r)), total: rows.length };
  const found = [];
  for (const r of rows) {
    const title = keywords(r.title), rest = keywords(`${r.solution} ${r.description} ${r.asset_tag || ''} ${r.asset_model || ''}`);
    let score = 0;
    const ok = q.every((w) => {
      const inTitle = title.some((x) => x.startsWith(w));
      if (!inTitle && !rest.some((x) => x.startsWith(w))) return false;
      score += inTitle ? 2 : 1;
      return true;
    });
    if (ok) found.push([score, r]);
  }
  found.sort((a, b) => b[0] - a[0]);
  return { solutions: found.slice(0, 50).map(([n, r]) => solutionView(r, n)), total: rows.length };
});

// ---------- Astreinte : hors des heures de bureau, seule la personne de garde est dérangée ----------
// Heures de bureau : celles du guichet, de la première arrivée au dernier départ, ou BUREAU_HEURES et BUREAU_JOURS.
// En dehors, une alerte urgente de la supervision va à la personne de garde, de même qu'une demande
// « Plusieurs personnes bloquées » ; le reste attend le matin dans la cloche (ni push ni e-mail).
const OFFICE = officeOf(env.BUREAU_HEURES ? parseHours(env.BUREAU_HEURES) : G.hours,
  (env.BUREAU_JOURS || '').replace(/[^0-6]/g, '') || G.days);
const office = () => isOffice(new Date(), OFFICE);
const TIME = /^([01]\d|2[0-3]):[0-5]\d$/;
// Le tour sans les membres désactivés, et les remplacements pas encore finis.
function rota() {
  const r = get('SELECT * FROM oncall WHERE id=1');
  const users = JSON.parse(r.users).filter((id) => get('SELECT 1 FROM users WHERE id=? AND active=1', id));
  return { users: r.start ? users : [], start: r.start, day: r.day, time: r.time };
}
const swapsLive = () => all('SELECT s.* FROM oncall_swaps s JOIN users u ON u.id=s.user_id AND u.active=1 WHERE s.to_at>? ORDER BY s.from_at, s.id', now());
// La personne de garde maintenant : { user_id, until, swap } ou null.
function onCallNow() {
  const t = new Date(), cfg = rota(), sw = swapsLive(), c = onCallAt(t, cfg, sw);
  return c && { user_id: c.user_id, until: onCallUntil(t, cfg, sw)?.toISOString() ?? null, swap: c.swap };
}
// Hors des heures de bureau : la personne de garde. Aux heures de bureau, ou sans astreinte : null, rien ne change.
const onDuty = () => (office() ? null : onCallNow());
// Dans la cloche seulement : ni push ni e-mail, la notification attend le matin.
function bell(ids, taskId, message) {
  for (const id of new Set(ids)) {
    if (id && get('SELECT 1 FROM users WHERE id=? AND active=1', id)) run('INSERT INTO notifs(user_id,task_id,text,created_at) VALUES(?,?,?,?)', id, taskId, message, now());
  }
}
// Prévient `ids` ; hors des heures de bureau (duty), seule la personne réveillée (wake) a push et e-mail.
function tell(ids, taskId, message, extra, duty, wake) {
  if (!duty) return notify(ids, null, taskId, message, extra);
  if (wake) notify([wake], null, taskId, `Astreinte — ${message}`, extra);
  bell(ids.filter((id) => id !== wake), taskId, message);
}
// À chaque relève, la nouvelle personne de garde est prévenue.
function announceOnCall() {
  const c = onCallNow(), key = c ? String(c.user_id) : '';
  if (get('SELECT announced FROM oncall WHERE id=1').announced === key) return false;
  run('UPDATE oncall SET announced=? WHERE id=1', key);
  if (c) {
    notify([c.user_id], null, null, `Astreinte : c’est votre tour${c.until ? `, jusqu’au ${fmtWhen(c.until)}` : ''}. `
      + 'Hors des heures de bureau, les alertes et les demandes urgentes vous seront envoyées.');
  }
  return true;
}
const dayText = (ymd) => new Date(`${ymd}T12:00:00`).toLocaleDateString('fr-FR', { weekday: 'long', day: 'numeric', month: 'long' });
const swapView = (s) => ({ id: s.id, user_id: s.user_id, from_day: s.from_day, to_day: s.to_day, from_at: s.from_at, to_at: s.to_at, creator_id: s.creator_id });
function oncallView() {
  const t = new Date(), cfg = rota(), sw = swapsLive(), r = get('SELECT * FROM oncall WHERE id=1');
  return {
    office: { label: officeLabel(OFFICE), now: office() }, config: { users: cfg.users, day: r.day, time: r.time },
    now: onCallNow(), weeks: schedule(t, cfg, sw, 8), swaps: sw.map(swapView),
  };
}
const organizer = (user) => { if (!isAdmin(user)) deny('Seul le responsable organise l’astreinte.'); };

on('GET', '/api/astreinte', () => oncallView());
on('PATCH', '/api/astreinte', ({ user, body }) => {
  organizer(user);
  if (!Array.isArray(body.users) || body.users.length > 30) throw new Err(400, 'Choisissez les membres du tour.');
  const ids = body.users.map((x) => activeUser(x).id);
  if (new Set(ids).size !== ids.length) throw new Err(400, 'Une personne figure deux fois dans le tour.');
  const day = int(body.day ?? 1, 'Jour de la relève', 0, 6), time = String(body.time ?? '08:00');
  if (!TIME.test(time)) throw new Err(400, 'Heure de la relève non valide.');
  // La personne de garde cette semaine : celle choisie, sinon celle du tour actuel si elle y reste, sinon la première.
  const t = new Date(), cfg = { users: ids, day, time };
  const was = onCallAt(t, rota(), [])?.user_id, pick = body.current ?? null;
  if (pick !== null && !ids.includes(Number(pick))) throw new Err(400, 'La personne de garde cette semaine doit faire partie du tour.');
  const cur = pick !== null ? Number(pick) : ids.includes(was) ? was : ids[0];
  run('UPDATE oncall SET users=?, start=?, day=?, time=? WHERE id=1', JSON.stringify(ids), ids.length ? startFor(t, cfg, cur) : null, day, time);
  announceOnCall();
  return oncallView();
});
on('POST', '/api/astreinte/remplacements', ({ user, body }) => {
  organizer(user);
  const u = activeUser(body.user_id);
  const day = (v) => { try { return date(v); } catch { throw new Err(400, 'Date du remplacement non valide.'); } };
  const from = day(body.from), to = day(body.to);
  if (!from || !to) throw new Err(400, 'Choisissez les dates du remplacement.');
  if (to < from) throw new Err(400, 'La fin du remplacement est avant son début.');
  if (to < today()) throw new Err(400, 'Ce remplacement est déjà passé.');
  if ((Date.parse(to) - Date.parse(from)) / 864e5 > 62) throw new Err(400, 'Un remplacement dure deux mois au plus.');
  const { time } = get('SELECT time FROM oncall WHERE id=1'), r = swapRange(from, to, time);
  const freed = rotationBetween(r.from_at, r.to_at, rota()).filter((x) => x !== u.id);
  const id = Number(run('INSERT INTO oncall_swaps(user_id,from_day,to_day,from_at,to_at,creator_id,created_at) VALUES(?,?,?,?,?,?,?)',
    u.id, from, to, r.from_at.toISOString(), r.to_at.toISOString(), user.id, now()).lastInsertRowid);
  const span = from === to ? `le ${dayText(from)}` : `du ${dayText(from)} au ${dayText(to)}`;
  notify([u.id], user, null, `${user.name} vous met d’astreinte ${span} (relève à ${timeText(time)}).`);
  notify(freed, user, null, `${u.name} vous remplace d’astreinte ${span}.`);
  announceOnCall();
  return { id, ...oncallView() };
});
on('DELETE', '/api/astreinte/remplacements/(\\d+)', ({ user, p }) => {
  organizer(user);
  const s = get('SELECT * FROM oncall_swaps WHERE id=?', Number(p[0])) || (() => { throw new Err(404, 'Ce remplacement n’existe plus.'); })();
  run('DELETE FROM oncall_swaps WHERE id=?', s.id);
  if (s.to_at > now()) {
    notify([s.user_id], user, null, `${user.name} a annulé votre remplacement d’astreinte ${s.from_day === s.to_day ? `du ${dayText(s.from_day)}` : `du ${dayText(s.from_day)} au ${dayText(s.to_day)}`}.`);
  }
  announceOnCall();
  return oncallView();
});

// ---------- Point du matin : hier, aujourd'hui, ce qui bloque ----------
// Pour chaque membre : ce qu'il a terminé depuis le dernier jour de bureau (le vendredi, un lundi), ce qu'il
// fait aujourd'hui (en cours, ou à faire pour aujourd'hui ou en retard), ce qui le bloque (bloquée, aide demandée).
on('GET', '/api/point', () => {
  const since = lastWorkday(new Date(), OFFICE.days), a = since.toISOString(), day = today();
  const tasks = (where, ...p) => all(`SELECT t.id, t.title, t.status, t.priority, t.due, t.progress, t.done_at, p.name project
    FROM tasks t LEFT JOIN projects p ON p.id=t.project_id WHERE ${where}`, ...p);
  const members = all('SELECT id, name FROM users WHERE active=1 ORDER BY name').map((u) => ({
    id: u.id, name: u.name,
    done: tasks("t.assignee_id=? AND t.status='done' AND t.done_at>=? ORDER BY t.done_at", u.id, a),
    spent: Math.round(get('SELECT COALESCE(SUM(seconds),0) n FROM times WHERE user_id=? AND ended_at IS NOT NULL AND started_at>=?', u.id, a).n / 60),
    today: tasks(`t.assignee_id=? AND (t.status='doing' OR (t.status='todo' AND t.due IS NOT NULL AND t.due<=?))
      ORDER BY t.status='doing' DESC, t.priority DESC, t.due, t.id`, u.id, day),
    blocked: tasks("t.assignee_id=? AND t.status='blocked' ORDER BY t.priority DESC, t.id", u.id),
    help: all(`SELECT h.task_id, t.title, h.to_id, x.name to_name, h.status FROM help h JOIN tasks t ON t.id=h.task_id JOIN users x ON x.id=h.to_id
      WHERE h.from_id=? AND h.status IN('open','accepted') AND t.status<>'done' ORDER BY h.id`, u.id),
  }));
  return { date: day, since: today(since), triage: get("SELECT COUNT(*) n FROM requests WHERE state='new'").n, members };
});

// ---------- Supervision : une alerte crée une tâche urgente ----------
const TOOLS = { kuma: 'Uptime Kuma', zabbix: 'Zabbix', grafana: 'Grafana / Prometheus', json: 'Autre outil', email: 'E-mail' };
const SMTP_IN = Number(env.SUPERVISION_SMTP_PORT || 0);
const MAIL_DOMAIN = env.SUPERVISION_DOMAINE || new URL(APP_URL).hostname;
const HOURLY_MAX = 20;
const admin = (user) => { if (!isAdmin(user)) deny('Seul le responsable gère la supervision.'); };
const source = (id) => get('SELECT * FROM alert_sources WHERE id=?', Number(id)) || (() => { throw new Err(404, 'Cette source n’existe plus.'); })();
const seen = (src, text) => run('UPDATE alert_sources SET last_at=?, last_text=? WHERE id=?', now(), text.slice(0, 300), src.id);
const sourceView = (s) => ({
  id: s.id, name: s.name, kind: s.kind, assignee_id: s.assignee_id, active: !!s.active, created_at: s.created_at,
  oncall: !!s.oncall, last_at: s.last_at, last_text: s.last_text, url: `${APP_URL}/api/hooks/${s.key}`, email: `${s.key}@${MAIL_DOMAIN}`,
  open: get("SELECT COUNT(*) n FROM alerts a JOIN tasks t ON t.id=a.task_id WHERE a.source_id=? AND t.status<>'done'", s.id).n,
  total: get('SELECT COUNT(*) n FROM alerts WHERE source_id=?', s.id).n,
});
// Personne qui reçoit les tâches de la source : celle choisie, sinon le responsable.
const alertAssignee = (src) => (src.assignee_id && get('SELECT * FROM users WHERE id=? AND active=1', src.assignee_id))
  || get("SELECT * FROM users WHERE role='admin' AND active=1 ORDER BY id LIMIT 1");

// Une alerte : nouvelle tâche, ou la même alerte qui revient sur la tâche encore ouverte, ou son rétablissement.
function receive(src, a) {
  const last = get(`SELECT al.*, t.status task_status, t.assignee_id, t.priority task_priority FROM alerts al LEFT JOIN tasks t ON t.id=al.task_id
    WHERE al.source_id=? AND al.ref=? ORDER BY al.id DESC LIMIT 1`, src.id, a.ref);
  const live = last?.task_id && last.task_status !== 'done' ? last : null;
  // Hors des heures de bureau, la personne de garde n'est réveillée que pour une tâche urgente qui est la sienne.
  const duty = onDuty(), wake = live && duty && live.assignee_id === duty.user_id && live.task_priority === 4 ? duty.user_id : null;
  if (a.state === 'resolved') {
    if (!last || last.resolved_at) return { text: `Rétabli : ${a.title}` };
    run('UPDATE alerts SET resolved_at=?, last_at=? WHERE id=?', now(), now(), last.id);
    if (!live) return { text: `Rétabli : ${last.title}` };
    log(live.task_id, null, `signale que c’est rétabli (${src.name})`);
    tell([live.assignee_id], live.task_id, `Rétabli : ${live.title}. Vérifiez puis terminez la tâche.`, '', duty, wake);
    return { task: live.task_id, text: `Rétabli : ${live.title}` };
  }
  // Même alerte, tâche pas encore terminée : on la complète, même si l'alerte s'était rétablie entre-temps.
  if (live) {
    const n = live.count + 1, back = !!live.resolved_at;
    run('UPDATE alerts SET count=?, last_at=?, resolved_at=NULL WHERE id=?', n, now(), live.id);
    const detail = a.message ? ` : ${a.message.split('\n')[0].slice(0, 200)}` : '';
    log(live.task_id, null, `${back ? 'signale que l’alerte revient' : 'signale de nouveau l’alerte'} (${n} fois)${detail}`);
    if (back) tell([live.assignee_id], live.task_id, `L’alerte revient : ${live.title}`, '', duty, wake);
    return { task: live.task_id, text: `${back ? 'L’alerte revient' : 'Alerte répétée'} : ${live.title}` };
  }
  // Tâche terminée ou supprimée entre-temps : l'ancienne alerte est close, une nouvelle tâche s'ouvre.
  if (last && !last.resolved_at) run('UPDATE alerts SET resolved_at=? WHERE id=?', now(), last.id);
  if (get('SELECT COUNT(*) n FROM alerts WHERE source_id=? AND created_at>?', src.id, new Date(Date.now() - 36e5).toISOString()).n >= HOURLY_MAX) {
    return { text: `Plus de ${HOURLY_MAX} alertes dans l’heure : « ${a.title} » n’a pas créé de tâche.` };
  }
  // Hors des heures de bureau, une alerte urgente va à la personne de garde (si la source le prévoit).
  const night = duty && a.priority === 4 && src.oncall;
  const to = night ? get('SELECT * FROM users WHERE id=?', duty.user_id) : alertAssignee(src);
  const desc = `${a.message ? `${a.message}\n\n` : ''}Alerte reçue de « ${src.name} » (${TOOLS[src.kind]}), ${fmtWhen(now())}`
    + `${night ? `, hors des heures de bureau : confiée à ${to.name}, d’astreinte` : ''}.`;
  const id = Number(run(`INSERT INTO tasks(title,description,assignee_id,creator_id,priority,minutes,due,created_at,updated_at)
    VALUES(?,?,?,?,?,?,?,?,?)`, a.title, desc, to.id, src.creator_id, a.priority, 30, today(), now(), now()).lastInsertRowid);
  run('INSERT INTO alerts(source_id,ref,title,task_id,created_at,last_at) VALUES(?,?,?,?,?,?)', src.id, a.ref, a.title, id, now(), now());
  log(id, null, `a créé la tâche à partir d’une alerte de « ${src.name} »${night ? ` et l’a confiée à ${to.name}, d’astreinte` : ''}`);
  tell([to.id], id, `Alerte ${src.name} : ${a.title}`, desc, duty, night ? to.id : null);
  return { task: id, text: `Tâche créée : ${a.title}` };
}
function receiveAll(src, list) {
  const out = tx(() => {
    // Un e-mail de sauvegarde peut citer une chaîne de connexion : on masque, personne n'est là pour choisir.
    for (const a of list) maskFields(a, ['title', 'message']);
    const r = list.map((a) => receive(src, a));
    if (r.length) seen(src, r.map((x) => x.text).join(' · '));
    return r;
  });
  if (out.some((x) => x.task)) broadcast(out.find((x) => x.task).task);
  return out;
}

on('POST', '/api/hooks/([0-9a-fA-F]{40})', ({ p, body }) => {
  const src = get('SELECT * FROM alert_sources WHERE key=?', p[0].toLowerCase());
  if (!src) throw new Err(404, 'Adresse de supervision inconnue.');
  if (!src.active) throw new Err(403, 'Cette source est en pause dans Cadence.');
  const r = parseAlerts(body);
  if (r.test) { seen(src, 'Message de test reçu.'); broadcast(); return { ok: true, test: true }; }
  const out = receiveAll(src, r.alerts);
  return { ok: true, tasks: out.filter((x) => x.task).map((x) => x.task), results: out.map((x) => x.text) };
}, { open: true });

// E-mails : SUPERVISION_SMTP_PORT ouvre la réception ; l'adresse <clé>@… désigne la source.
const mailSource = (addr) => get('SELECT * FROM alert_sources WHERE key=? AND active=1', String(addr).split('@')[0].trim().toLowerCase()) || null;
if (SMTP_IN) {
  startSmtp(SMTP_IN, {
    host: MAIL_DOMAIN, accept: mailSource,
    deliver: (sources, raw) => { const a = mailAlert(parseMail(raw)); for (const src of sources) receiveAll(src, [a]); },
  });
}

on('GET', '/api/supervision', ({ user }) => {
  admin(user);
  return { sources: all('SELECT * FROM alert_sources ORDER BY name COLLATE NOCASE, id').map(sourceView), smtp: SMTP_IN ? { port: SMTP_IN, host: MAIL_DOMAIN } : null };
});
const sourceFields = (body, s = {}) => {
  const n = { ...s };
  if ('name' in body || !s.id) n.name = text(body.name, 'Nom', 80, true);
  if ('kind' in body || !s.id) { if (!Object.hasOwn(TOOLS, body.kind)) throw new Err(400, 'Outil non valide.'); n.kind = body.kind; }
  if ('assignee_id' in body) n.assignee_id = body.assignee_id ? activeUser(body.assignee_id).id : null;
  if ('active' in body) n.active = body.active ? 1 : 0;
  if ('oncall' in body) n.oncall = body.oncall ? 1 : 0;
  return n;
};
on('POST', '/api/supervision', ({ user, body }) => {
  admin(user);
  const n = sourceFields(body);
  const id = Number(run('INSERT INTO alert_sources(name,kind,key,assignee_id,creator_id,created_at,oncall) VALUES(?,?,?,?,?,?,?)',
    n.name, n.kind, crypto.randomBytes(20).toString('hex'), n.assignee_id ?? null, user.id, now(), n.oncall ?? (n.kind === 'email' ? 0 : 1)).lastInsertRowid);
  return { ok: true, source: sourceView(source(id)) };
});
on('PATCH', '/api/supervision/(\\d+)', ({ user, p, body }) => {
  admin(user);
  const n = sourceFields(body, source(p[0]));
  // Nouvelle clé : l'ancienne adresse cesse de marcher (à faire si elle a fuité).
  if (body.new_key) n.key = crypto.randomBytes(20).toString('hex');
  run('UPDATE alert_sources SET name=?, kind=?, assignee_id=?, active=?, key=?, oncall=? WHERE id=?', n.name, n.kind, n.assignee_id, n.active, n.key, n.oncall, n.id);
  return { ok: true, source: sourceView(source(n.id)) };
});
on('DELETE', '/api/supervision/(\\d+)', ({ user, p }) => {
  admin(user);
  run('DELETE FROM alert_sources WHERE id=?', source(p[0]).id);
  return { ok: true };
});

// ---------- Parc informatique ----------
// Postes, imprimantes, caisses, switchs, onduleurs… avec le lieu, le numéro de série et la fin de garantie.
// Les tâches s'y rattachent : la fiche d'un matériel montre l'historique de ses pannes.
// Chaque membre ajoute et modifie le matériel ; seul le responsable le supprime.
const KINDS = { poste: 'Poste fixe', portable: 'Portable', ecran: 'Écran', imprimante: 'Imprimante', caisse: 'Caisse',
  reseau: 'Réseau', onduleur: 'Onduleur', serveur: 'Serveur', telephone: 'Téléphone', autre: 'Autre' };
const STATES = { service: 'En service', stock: 'En stock', reparation: 'En réparation', retire: 'Retiré' };
const plain = (v) => String(v ?? '').normalize('NFD').replace(/[\u0300-\u036f]/g, '').toLowerCase().trim();
const frDay = (d) => (d ? d.split('-').reverse().join('/') : '');
// Date « AAAA-MM-JJ » ou « JJ/MM/AAAA » (Excel) ; null si vide.
const day = (v, label) => {
  const s = String(v ?? '').trim();
  if (!s) return null;
  let m = /^(\d{4})-(\d{2})-(\d{2})$/.exec(s), y, mo, d;
  if (m) [, y, mo, d] = m;
  else if ((m = /^(\d{1,2})[/.-](\d{1,2})[/.-](\d{2}|\d{4})$/.exec(s))) [, d, mo, y] = m;
  else throw new Err(400, `${label} : date « ${s} » non comprise (JJ/MM/AAAA).`);
  if (y.length === 2) y = `20${y}`;
  const iso = `${y}-${String(mo).padStart(2, '0')}-${String(d).padStart(2, '0')}`, t = new Date(`${iso}T12:00:00Z`);
  if (Number.isNaN(t.getTime()) || t.toISOString().slice(0, 10) !== iso) throw new Err(400, `${label} : date « ${s} » non valide.`);
  return iso;
};
const choice = (v, list, label, dflt) => {
  const k = v === undefined || v === null || v === '' ? dflt : v;
  if (!Object.hasOwn(list, k)) throw new Err(400, `${label} non valide.`);
  return k;
};
const assetFields = (b) => ({
  tag: text(b.tag, 'Numéro d’inventaire', 40, true), kind: choice(b.kind, KINDS, 'Type de matériel', 'poste'),
  model: text(b.model, 'Modèle', 200), serial: text(b.serial, 'Numéro de série', 100), holder: text(b.holder, 'Utilisateur', 200),
  site: text(b.site, 'Lieu', 200), status: choice(b.status, STATES, 'État', 'service'),
  bought: day(b.bought, 'Date d’achat'), warranty: day(b.warranty, 'Fin de garantie'), notes: text(b.notes, 'Notes', 5000),
});
const asset = (id) => get('SELECT * FROM assets WHERE id=?', Number(id)) || (() => { throw new Err(404, 'Ce matériel n’existe plus.'); })();
const assetRef = (id) => (id === undefined || id === null || id === '' ? null : asset(id));
const tagFree = (tag, id = 0) => {
  const o = get('SELECT tag, model FROM assets WHERE tag=? COLLATE NOCASE AND id<>?', tag, id);
  if (o) throw new Err(400, `Le numéro ${o.tag} est déjà utilisé${o.model ? ` (${o.model})` : ''}.`);
};
const ASSET_COLS = ['tag', 'kind', 'model', 'serial', 'holder', 'site', 'status', 'bought', 'warranty', 'notes'];
function assetSave(f, id = null, old = null) {
  // Garantie changée : l'alerte pourra repartir.
  const alert = old && old.warranty === f.warranty ? old.warranty_alert : 0;
  if (id) {
    run(`UPDATE assets SET ${ASSET_COLS.map((c) => `${c}=?`).join(',')}, warranty_alert=?, updated_at=? WHERE id=?`,
      ...ASSET_COLS.map((c) => f[c]), alert, now(), id);
    return id;
  }
  return Number(run(`INSERT INTO assets(${ASSET_COLS.join(',')},warranty_alert,created_at,updated_at) VALUES(${ASSET_COLS.map(() => '?').join(',')},0,?,?)`,
    ...ASSET_COLS.map((c) => f[c]), now(), now()).lastInsertRowid);
}
const ASSET_LIST = `SELECT a.*, (SELECT COUNT(*) FROM tasks t WHERE t.asset_id=a.id) tasks,
  (SELECT COUNT(*) FROM tasks t WHERE t.asset_id=a.id AND t.status<>'done') open,
  (SELECT MAX(t.created_at) FROM tasks t WHERE t.asset_id=a.id) last_task FROM assets a`;
// PC-2 avant PC-10.
const byTag = (l) => l.sort((a, b) => a.tag.localeCompare(b.tag, 'fr', { numeric: true, sensitivity: 'base' }));

on('GET', '/api/assets', () => ({ assets: byTag(all(ASSET_LIST)) }));
on('GET', '/api/assets/(\\d+)', ({ p }) => {
  const a = asset(p[0]);
  return {
    asset: get(`${ASSET_LIST} WHERE a.id=?`, a.id),
    tasks: all('SELECT id,title,status,priority,assignee_id,created_at,done_at FROM tasks WHERE asset_id=? ORDER BY created_at DESC, id DESC LIMIT 200', a.id),
  };
});
on('POST', '/api/assets', ({ body }) => {
  guardSecrets(body, ['notes']);
  const f = assetFields(body);
  tagFree(f.tag);
  return { ok: true, id: assetSave(f) };
});
on('PATCH', '/api/assets/(\\d+)', ({ p, body }) => {
  guardSecrets(body, ['notes']);
  const a = asset(p[0]), f = assetFields({ ...a, ...body });
  tagFree(f.tag, a.id);
  assetSave(f, a.id, a);
  return { ok: true };
});
on('DELETE', '/api/assets/(\\d+)', ({ user, p }) => tx(() => {
  if (!isAdmin(user)) deny('Seul le responsable peut supprimer un matériel. Vous pouvez le marquer « Retiré ».');
  const a = asset(p[0]);
  run('UPDATE tasks SET asset_id=NULL WHERE asset_id=?', a.id); // les tâches restent
  run('DELETE FROM assets WHERE id=?', a.id);
  return { ok: true };
}));

// Export pour Excel ; le même fichier, modifié, se réimporte.
const CSV_HEAD = ['Numéro', 'Type', 'Modèle', 'N° de série', 'Utilisateur', 'Lieu', 'État', 'Achat', 'Fin de garantie', 'Interventions', 'Notes'];
on('GET', '/api/assets\\.csv', ({ res }) => {
  const lines = [CSV_HEAD];
  for (const a of byTag(all(ASSET_LIST))) {
    lines.push([a.tag, KINDS[a.kind], a.model, a.serial, a.holder, a.site, STATES[a.status], frDay(a.bought), frDay(a.warranty), a.tasks, a.notes]);
  }
  sendCsv(res, `parc-${today()}.csv`, lines);
});

// Lecture d'un CSV (« ; », « , » ou tabulation ; guillemets doublés), sans dépendance.
function parseCsv(src) {
  const str = src.replace(/^\ufeff/, '');
  const first = str.split(/\r?\n/, 1)[0];
  const sep = [';', '\t', ','].map((c) => [c, first.split(c).length]).sort((a, b) => b[1] - a[1])[0][0];
  const rows = [];
  let row = [], f = '', q = false;
  for (let i = 0; i < str.length; i++) {
    const c = str[i];
    if (q) {
      if (c === '"' && str[i + 1] === '"') { f += '"'; i++; } else if (c === '"') q = false; else f += c;
    } else if (c === '"' && f === '') q = true;
    else if (c === sep) { row.push(f); f = ''; } else if (c === '\n' || c === '\r') {
      if (c === '\r' && str[i + 1] === '\n') i++;
      row.push(f); rows.push(row); row = []; f = '';
    } else f += c;
  }
  if (f !== '' || row.length) { row.push(f); rows.push(row); }
  return rows;
}
// En-têtes reconnus, y compris ceux d'un fichier Excel déjà tenu à la main.
const HEADS = [['serial', /serie|serial|^s\/?n$/], ['tag', /inventaire|^numero$|^n°$|^no$|^num$|^tag$|^ref/], ['kind', /^type|categorie|famille/],
  ['model', /modele|^marque|designation|libelle|^materiel/], ['holder', /utilisateur|attribue|affecte|detenteur|proprietaire|employe/],
  ['site', /lieu|site|emplacement|magasin|bureau|localisation/], ['status', /^etat|statut|status/],
  ['bought', /achat|acquisition|mise en service/], ['warranty', /garantie|warranty/], ['notes', /note|remarque|commentaire/]];
const KIND_WORDS = [['portable', /portable|laptop|notebook/], ['ecran', /ecran|moniteur|monitor/], ['imprimante', /imprim|printer|copieur|scanner/],
  ['caisse', /caisse|tpv|point de vente/], ['reseau', /reseau|switch|routeur|router|borne|wifi|pare-feu|firewall/], ['onduleur', /onduleur|^ups/],
  ['serveur', /serveur|server|^nas/], ['telephone', /telephone|phone|mobile|tablette/], ['poste', /poste|^pc|ordinateur|desktop|unite centrale/]];
const kindOf = (v) => {
  const s = plain(v);
  if (!s) return 'poste';
  return Object.keys(KINDS).find((k) => k === s || plain(KINDS[k]) === s) || KIND_WORDS.find(([, re]) => re.test(s))?.[0] || 'autre';
};
const stateOf = (v) => {
  const s = plain(v);
  if (/stock/.test(s)) return 'stock';
  if (/repar|panne|sav/.test(s)) return 'reparation';
  if (/retir|hors service|reform|rebut|vendu|perdu|vole/.test(s)) return 'retire';
  return 'service';
};
on('POST', '/api/assets/import', ({ body }) => tx(() => {
  const src = typeof body.csv === 'string' ? body.csv : '';
  const rows = parseCsv(src).filter((r) => r.some((c) => c.trim()));
  if (rows.length < 2) throw new Err(400, 'Le fichier est vide : il faut une ligne d’en-têtes, puis une ligne par matériel.');
  if (rows.length > 5001) throw new Err(400, '5 000 matériels au plus par import.');
  const cols = rows[0].map((h) => HEADS.find(([, re]) => re.test(plain(h)))?.[0] ?? null);
  if (!cols.includes('tag')) throw new Err(400, 'Colonne « Numéro » (numéro d’inventaire) introuvable dans la première ligne.');
  const out = { ok: true, added: 0, updated: 0, skipped: [] };
  rows.slice(1).forEach((r, k) => {
    const v = {};
    // Une apostrophe ajoutée par l'export devant = + - @ est retirée.
    cols.forEach((c, i) => { if (c && !(c in v)) v[c] = (r[i] ?? '').trim().replace(/^'([=+\-@])/, '$1'); });
    if ('kind' in v) v.kind = kindOf(v.kind);
    if ('status' in v) v.status = stateOf(v.status);
    try {
      if (!v.tag) throw new Err(400, 'numéro manquant');
      const old = get('SELECT * FROM assets WHERE tag=? COLLATE NOCASE', v.tag);
      const f = assetFields(old ? { ...old, ...v, tag: old.tag } : v);
      assetSave(f, old?.id, old);
      out[old ? 'updated' : 'added']++;
    } catch (e) {
      if (!(e instanceof Err)) throw e;
      if (out.skipped.length < 50) out.skipped.push({ line: k + 2, reason: e.message });
      else out.more = (out.more || 0) + 1;
    }
  });
  return out;
}));

// Une seule alerte par garantie, 30 jours avant sa fin, regroupée pour le responsable (sauf matériel retiré).
function warrantyAlerts() {
  const l = all(`SELECT * FROM assets WHERE warranty_alert=0 AND status<>'retire' AND warranty BETWEEN ? AND ?
    ORDER BY warranty`, today(), today(new Date(Date.now() + 30 * 864e5)));
  if (!l.length) return false;
  const admins = all("SELECT id FROM users WHERE role='admin' AND active=1").map((u) => u.id);
  const what = (a) => `${a.tag}${a.model ? ` (${a.model})` : ''} le ${frDay(a.warranty)}`;
  notify(admins, null, null, l.length === 1 ? `Garantie bientôt finie : ${what(l[0])}`
    : `${l.length} garanties finissent dans les 30 jours : ${l.slice(0, 5).map(what).join(', ')}${l.length > 5 ? '…' : ''}`,
  'Pensez à prolonger la garantie ou à prévoir le remplacement. La liste complète est dans le parc informatique de Cadence.');
  for (const a of l) run('UPDATE assets SET warranty_alert=1 WHERE id=?', a.id);
  return true;
}

// ---------- Modèles de procédures ----------
// En un clic, une tâche avec ses étapes déjà prêtes : on n'oublie plus d'étape, et le savoir-faire
// ne repose plus sur une seule personne. Chacun peut créer un modèle ; son auteur ou le responsable le modifie.
const EXAMPLES = [
  { title: 'Arrivée d’un employé', priority: 3, minutes: 120,
    description: 'À faire avant le premier jour : nom, service, poste et date d’arrivée dans la description.',
    steps: ['Créer le compte et l’adresse e-mail', 'Préparer le poste (installation, mises à jour, antivirus)',
      'Créer l’accès Odoo avec les bons droits', 'Ajouter aux groupes et aux dossiers partagés',
      'Configurer l’imprimante et le téléphone', 'Remettre le matériel et faire signer la fiche de remise',
      'Expliquer les bases : mot de passe, sauvegarde, comment demander de l’aide au guichet'] },
  { title: 'Départ d’un employé', priority: 3, minutes: 60,
    description: 'Le jour du départ : nom, service et date dans la description.',
    steps: ['Désactiver le compte et l’adresse e-mail', 'Fermer l’accès Odoo',
      'Transférer les e-mails et les fichiers au responsable', 'Changer les mots de passe partagés qu’il connaissait',
      'Récupérer le matériel (portable, téléphone, badge)', 'Retirer des groupes et des listes de diffusion',
      'Noter le matériel rendu'] },
  { title: 'Installation d’une caisse', priority: 3, minutes: 180, description: 'Magasin et numéro de caisse dans le titre.',
    steps: ['Vérifier le matériel (PC, écran, imprimante tickets, tiroir, lecteur de codes-barres)',
      'Installer et mettre à jour le poste', 'Configurer le point de vente Odoo',
      'Tester l’impression des tickets et l’ouverture du tiroir', 'Faire une vente et un retour de test',
      'Montrer au caissier l’ouverture et la clôture de caisse'] },
  { title: 'Contrôle des sauvegardes', priority: 2, minutes: 30, description: '',
    steps: ['Vérifier que la sauvegarde de la nuit s’est terminée sans erreur', 'Contrôler la date et la taille des fichiers',
      'Restaurer un fichier au hasard pour vérifier qu’il s’ouvre', 'Vérifier la copie hors site',
      'Noter le résultat dans la discussion de la tâche'] },
];
function tplView(t) { return { ...t, steps: JSON.parse(t.steps) }; }
function stepList(v) {
  if (v === undefined || v === null) return [];
  if (!Array.isArray(v)) throw new Err(400, 'Étapes non valides.');
  const l = v.map((x) => text(x, 'Étape', 200)).filter(Boolean);
  if (l.length > 100) throw new Err(400, '100 étapes maximum.');
  return l;
}
const tplFields = (b) => ({
  title: text(b.title, 'Nom du modèle', 200, true), description: text(b.description, 'Description', 10000),
  priority: int(b.priority ?? 2, 'Priorité', 1, 4), minutes: int(b.minutes ?? 0, 'Durée', 0, 600000), steps: stepList(b.steps),
});
const tpl = (id) => get('SELECT * FROM templates WHERE id=?', Number(id)) || (() => { throw new Err(404, 'Ce modèle n’existe plus.'); })();
const tplTaken = (title, id = 0) => {
  if (get('SELECT 1 FROM templates WHERE title=? COLLATE NOCASE AND id<>?', title, id)) throw new Err(400, 'Un modèle porte déjà ce nom.');
};
const tplAdd = (f, user) => Number(run('INSERT INTO templates(title,description,priority,minutes,steps,creator_id,created_at,updated_at) VALUES(?,?,?,?,?,?,?,?)',
  f.title, f.description, f.priority, f.minutes, JSON.stringify(f.steps), user.id, now(), now()).lastInsertRowid);

on('POST', '/api/templates', ({ user, body }) => {
  const f = tplFields(body);
  tplTaken(f.title);
  return { ok: true, id: tplAdd(f, user) };
});
// Les modèles proposés (arrivée, départ, caisse, sauvegardes), sans doublon.
on('POST', '/api/templates/exemples', ({ user }) => tx(() => {
  let added = 0;
  for (const e of EXAMPLES) {
    if (get('SELECT 1 FROM templates WHERE title=? COLLATE NOCASE', e.title)) continue;
    tplAdd(e, user);
    added++;
  }
  return { ok: true, added };
}));
on('PATCH', '/api/templates/(\\d+)', ({ user, p, body }) => {
  const t = tpl(p[0]);
  if (!owns(user, t)) deny('Seul l’auteur du modèle ou le responsable peut le modifier.');
  const f = tplFields({ ...tplView(t), ...body });
  tplTaken(f.title, t.id);
  run('UPDATE templates SET title=?, description=?, priority=?, minutes=?, steps=?, updated_at=? WHERE id=?',
    f.title, f.description, f.priority, f.minutes, JSON.stringify(f.steps), now(), t.id);
  return { ok: true };
});
on('DELETE', '/api/templates/(\\d+)', ({ user, p }) => {
  const t = tpl(p[0]);
  if (!owns(user, t)) deny('Seul l’auteur du modèle ou le responsable peut le supprimer.');
  run('DELETE FROM templates WHERE id=?', t.id);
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
      const f = pathName === '/' ? 'index.html' : /^\/guichet\/?$/.test(pathName) ? 'guichet.html' : pathName.slice(1);
      if (!['index.html', 'style.css', 'app.js', 'icon.svg', 'guichet.html', 'guichet.css', 'guichet.js'].includes(f)) throw new Err(404, 'Page introuvable.');
      res.writeHead(200, { 'Content-Type': MIME[path.extname(f)], 'Cache-Control': 'no-cache' });
      res.end(fs.readFileSync(path.join(PUBLIC, f)));
      return;
    }
    // Un en-tête propre à l'application bloque les requêtes forgées depuis un autre site.
    // Les outils de supervision (/api/hooks/<clé>) ne l'envoient pas : leur clé secrète en tient lieu.
    if (req.method !== 'GET' && req.headers['x-app'] !== '1' && !pathName.startsWith('/api/hooks/')) throw new Err(403, 'Requête refusée.');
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
    res.end(JSON.stringify({ error: e instanceof Err ? e.message : 'Erreur du serveur. Réessayez.', ...(e instanceof Err ? e.extra : null) }));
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
// kill -USR2 <pid> lance les tâches périodiques tout de suite (exploitation et tests).
if (process.platform !== 'win32') process.on('SIGUSR2', tick);
setInterval(() => { for (const r of streams.keys()) r.write(': ok\n\n'); }, 25e3);
server.requestTimeout = 15 * 60e3; // connexions lentes : laisser le temps d'envoyer un fichier
server.listen(PORT, () => console.log(`Tâches d’équipe : ${APP_URL} (port ${PORT}), e-mail ${mailer ? 'activé' : 'non configuré'}`
  + `${SMTP_IN ? `, e-mails de supervision reçus sur le port ${SMTP_IN}` : ''}`));
for (const s of ['SIGTERM', 'SIGINT']) process.on(s, () => { db.close(); process.exit(0); });
