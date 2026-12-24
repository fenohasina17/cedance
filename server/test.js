// Tests de bout en bout de l'API : node --test test.js
import { test, after } from 'node:test';
import assert from 'node:assert/strict';
import { spawn } from 'node:child_process';
import fs from 'node:fs'; import os from 'node:os'; import path from 'node:path'; import net from 'node:net';
import http from 'node:http'; import crypto from 'node:crypto';
import { parseHours, addWork, workBetween, parseDelay, parseDelays, fmtDelay, delayState } from './agenda.js';
import { parseAlerts, mailAlert, parseMail, priorityOf } from './supervision.js';
import { findMentions } from './mentions.js';
import { repeatsOn, nextRun, remindOn, dueWord } from './repetition.js';
import { DatabaseSync } from 'node:sqlite';
import { findSecrets, maskSecrets, secretPreview, secretFile } from './secrets.js';
import { lastWorkday, officeOf, isOffice, officeLabel, shiftStart, startFor, onCallAt, onCallUntil, schedule, rotationBetween, swapRange, timeText } from './astreinte.js';
import nodemailer from 'nodemailer';

// Heures de bureau du serveur de test : un seul jour, dans trois jours (heure de Madagascar, UTC+3).
// Pendant les tests, on est donc toujours hors des heures de bureau : l'astreinte joue.
const OFF_DAY = String((new Date(Date.now() + 3 * 36e5).getUTCDay() + 3) % 7);
const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'taches-')), PORT = 3917, base = `http://127.0.0.1:${PORT}`;
const mails = [];
const smtp = net.createServer((s) => {
  // Un tampon par connexion : deux e-mails envoyés en même temps ne se mélangent pas.
  let data = null, buf = ''; s.write('220 t\r\n');
  s.on('data', (d) => { buf += d; let i;
    while ((i = buf.indexOf('\r\n')) >= 0) { const l = buf.slice(0, i); buf = buf.slice(i + 2);
      if (data !== null) { if (l === '.') { mails.push(data); data = null; s.write('250 ok\r\n'); } else data += `${l}\n`; }
      else if (/^DATA/i.test(l)) { data = ''; s.write('354 go\r\n'); }
      else if (/^QUIT/i.test(l)) s.end('221 bye\r\n'); else s.write('250 ok\r\n'); } });
  s.on('error', () => {});
}).listen(3918);
// Faux Firebase : jeton OAuth (signature vérifiée) et envoi des messages push.
const keys = crypto.generateKeyPairSync('rsa', { modulusLength: 2048 });
const pushes = [];
const fcm = http.createServer((req, res) => {
  let b = ''; req.on('data', (c) => { b += c; }); req.on('end', () => {
    if (req.url === '/token') {
      const [h, p, sig] = new URLSearchParams(b).get('assertion').split('.');
      const ok = crypto.createVerify('RSA-SHA256').update(`${h}.${p}`).verify(keys.publicKey, sig, 'base64url');
      res.writeHead(ok ? 200 : 401, { 'Content-Type': 'application/json' });
      res.end(JSON.stringify(ok ? { access_token: 'acces', expires_in: 3600 } : { error: 'signature' })); return;
    }
    const m = JSON.parse(b).message;
    if (req.headers.authorization !== 'Bearer acces') { res.writeHead(401); res.end(); return; }
    if (m.token === 'perime') { res.writeHead(404); res.end('{"error":{"status":"NOT_FOUND","details":[{"errorCode":"UNREGISTERED"}]}}'); return; }
    pushes.push(m); res.writeHead(200); res.end('{}');
  });
}).listen(3919);
fs.writeFileSync(path.join(dir, 'fcm.json'), JSON.stringify({ project_id: 'demo', client_email: 'svc@demo.iam', token_uri: 'http://127.0.0.1:3919/token',
  private_key: keys.privateKey.export({ type: 'pkcs8', format: 'pem' }) }));
const srv = spawn(process.execPath, ['server.js'], { env: { ...process.env, PORT, DATA_DIR: dir, TZ: 'Indian/Antananarivo', ADMIN_NAME: 'Chef', ADMIN_EMAIL: 'chef@t.mg', ADMIN_PASSWORD: 'motdepasse1', SMTP_HOST: '127.0.0.1', SMTP_PORT: 3918, MAIL_FROM: 'app@t.mg', MAX_FILE_MB: 1, SUPERVISION_SMTP_PORT: 3920, BUREAU_JOURS: OFF_DAY, CORS_ORIGINS: 'http://localhost:5555', FCM_SERVICE_ACCOUNT: path.join(dir, 'fcm.json'), FCM_API_URL: 'http://127.0.0.1:3919', GUICHET_HEURES: '00:00-24:00', GUICHET_JOURS: '0123456', GUICHET_DOMAINES: 't.mg' }, stdio: ['ignore', 'inherit', 'inherit'] });
after(() => { srv.kill(); smtp.close(); fcm.close(); fs.rmSync(dir, { recursive: true, force: true }); });

const clientAt = (url) => () => { let cookie = ''; return async (m, u, b, raw, h = { 'X-App': '1' }) => {
  const r = await fetch(url + u, { method: m, headers: { ...h, cookie }, body: raw ? b : b && JSON.stringify(b) });
  if (r.headers.get('set-cookie')) cookie = r.headers.get('set-cookie').split(';')[0];
  const t = await r.text(); let j; try { j = JSON.parse(t); } catch { j = t; }
  return { s: r.status, j, h: r.headers }; }; };
const client = clientAt(base);
async function member(chef, name, mail) {
  const r = await chef('POST', '/api/users', { name, email: mail }); const c = client();
  assert.equal((await c('POST', '/api/login', { email: mail, password: r.j.password })).s, 200);
  assert.equal((await c('POST', '/api/tasks', { title: 'x' })).s, 403, 'mot de passe provisoire à changer');
  assert.equal((await c('POST', '/api/password', { current: r.j.password, password: 'nouveaumdp1' })).s, 200);
  return c;
}
const wait = async (fn) => { for (let i = 0; i < 60; i++) { if (await fn()) return; await new Promise((r) => setTimeout(r, 100)); } assert.fail('délai dépassé'); };

test('parcours complet', async () => {
  await wait(() => fetch(`${base}/healthz`).then((r) => r.ok).catch(() => false));
  const chef = client(), anon = client();
  assert.equal((await anon('GET', '/api/boot')).s, 401);
  assert.equal((await chef('POST', '/api/login', { email: 'chef@t.mg', password: 'non' })).s, 401);
  assert.equal((await chef('POST', '/api/login', { email: 'chef@t.mg', password: 'motdepasse1' })).s, 200);
  await chef('POST', '/api/password', { current: 'motdepasse1', password: 'motdepasse2' });
  const ana = await member(chef, 'Ana', 'ana@t.mg'), bob = await member(chef, 'Bob', 'bob@t.mg');
  const id = Object.fromEntries((await chef('GET', '/api/boot')).j.users.map((u) => [u.name, u.id]));

  // requête forgée depuis un autre site
  assert.equal((await ana('POST', '/api/tasks', { title: 'x' }, false, {})).s, 403);
  // assignation : responsable seulement
  assert.equal((await ana('POST', '/api/tasks', { title: 'x', assignee_id: id.Bob })).s, 403);
  assert.equal((await ana('POST', '/api/users', { name: 'z', email: 'z@t.mg' })).s, 403);
  assert.equal((await ana('POST', '/api/tasks', { title: '' })).s, 400);
  const own = (await ana('POST', '/api/tasks', { title: 'À moi', minutes: 90 })).j.id;
  assert.equal((await ana('PATCH', `/api/tasks/${own}`, { assignee_id: id.Bob })).s, 403);
  assert.equal((await bob('PATCH', `/api/tasks/${own}`, { progress: 10 })).s, 403);
  assert.equal((await bob('DELETE', `/api/tasks/${own}`)).s, 403);

  const p = (await chef('POST', '/api/projects', { name: 'Réseau' })).j.id;
  const t = (await chef('POST', '/api/tasks', { title: 'Switch', assignee_id: id.Ana, project_id: p, priority: 4, due: '2030-01-02' })).j.id;
  assert.equal((await ana('GET', '/api/boot')).j.unread, 1);
  await wait(() => mails.some((m) => /To: ana@t.mg/.test(m) && m.includes(`#tache-${t}`)));
  assert.equal((await ana('PATCH', `/api/tasks/${t}`, { priority: 1 })).s, 403, 'membre ne change pas la priorité fixée par le responsable');
  // avancement et statut liés
  await ana('PATCH', `/api/tasks/${t}`, { progress: 40 });
  let d = (await ana('GET', `/api/tasks/${t}`)).j; assert.equal(d.task.status, 'doing');
  assert.equal((await chef('GET', '/api/boot')).j.projects[0].progress, 40);
  // aide
  assert.equal((await bob('POST', `/api/tasks/${t}/help`, { to: [id.Chef], message: 'x' })).s, 403);
  assert.equal((await ana('POST', `/api/tasks/${t}/help`, { to: [id.Bob], message: 'VLAN bloqué' })).s, 200);
  assert.equal((await ana('POST', `/api/tasks/${t}/help`, { to: [id.Bob], message: 'encore' })).s, 400);
  const h = (await bob('GET', '/api/boot')).j.help[0];
  assert.equal((await ana('PATCH', `/api/help/${h.id}`, { status: 'accepted' })).s, 403);
  assert.equal((await bob('PATCH', `/api/help/${h.id}`, { status: 'accepted' })).s, 200);
  assert.equal((await bob('PATCH', `/api/tasks/${t}`, { progress: 60 })).s, 200, 'un aidant peut faire avancer');
  await ana('PATCH', `/api/help/${h.id}`, { status: 'resolved' });
  assert.equal((await bob('PATCH', `/api/tasks/${t}`, { progress: 70 })).s, 403);
  // discussion
  await bob('POST', `/api/tasks/${t}/comments`, { body: '<b>Bonjour</b>' });
  assert.equal((await chef('GET', '/api/boot')).j.notifs[0].text, 'Bob a écrit sur « Switch »');
  // fichiers
  const file = Buffer.from('contenu');
  assert.equal((await ana('POST', `/api/tasks/${t}/files?name=${encodeURIComponent('../été (1).html')}`, file, true)).s, 200);
  assert.equal((await ana('POST', `/api/tasks/${t}/files?name=gros`, Buffer.alloc(1100000), true)).s, 413);
  d = (await chef('GET', `/api/tasks/${t}`)).j; assert.equal(d.files.length, 1); assert.equal(d.files[0].name, '.._été (1).html');
  const f = await chef('GET', `/api/files/${d.files[0].id}?voir`);
  assert.equal(f.j, 'contenu'); assert.match(f.h.get('content-disposition'), /^attachment/);
  assert.equal((await anon('GET', `/api/files/${d.files[0].id}`)).s, 401);
  assert.equal((await bob('DELETE', `/api/files/${d.files[0].id}`)).s, 403);
  // quotidienne : une seule par jour
  assert.equal((await chef('POST', '/api/tasks', { title: 'Sauvegardes', days: '0123456', assignee_id: id.Bob })).s, 200);
  const r = (await bob('GET', '/api/boot')).j; assert.equal(r.tasks.filter((x) => x.routine_id).length, 1);
  // fin de tâche
  await ana('PATCH', `/api/tasks/${t}`, { progress: 100 });
  assert.equal((await ana('GET', `/api/tasks/${t}`)).j.task.status, 'done');
  // compte désactivé
  await chef('PATCH', `/api/users/${id.Bob}`, { active: false });
  assert.equal((await bob('GET', '/api/boot')).s, 401);
  assert.equal((await chef('PATCH', `/api/users/${id.Chef}`, { active: false })).s, 400);
  assert.equal((await chef('DELETE', `/api/tasks/${t}`)).s, 200);
  assert.equal(fs.readdirSync(path.join(dir, 'uploads')).length, 0);
  assert.equal(fs.readdirSync(path.join(dir, 'backups')).length, 1);
  for (let i = 0; i < 8; i++) await anon('POST', '/api/login', { email: 'ana@t.mg', password: 'non' });
  assert.equal((await anon('POST', '/api/login', { email: 'ana@t.mg', password: 'nouveaumdp1' })).s, 429);
});

test('application Flutter : jeton Bearer et CORS', async () => {
  await wait(() => fetch(`${base}/healthz`).then((r) => r.ok).catch(() => false));
  const login = await fetch(`${base}/api/login`, { method: 'POST', headers: { 'X-App': '1' }, body: JSON.stringify({ email: 'chef@t.mg', password: 'motdepasse2' }) });
  const { token } = await login.json();
  assert.ok(token);
  const h = { Authorization: `Bearer ${token}`, 'X-App': '1' };
  const boot = await fetch(`${base}/api/boot`, { headers: h });
  assert.equal(boot.status, 200);
  assert.equal((await boot.json()).me.email, 'chef@t.mg');
  assert.equal((await fetch(`${base}/api/boot`, { headers: { Authorization: 'Bearer faux' } })).status, 401);
  const pre = await fetch(`${base}/api/tasks`, { method: 'OPTIONS', headers: { Origin: 'http://localhost:5555' } });
  assert.equal(pre.status, 204);
  assert.equal(pre.headers.get('access-control-allow-origin'), 'http://localhost:5555');
  const other = await fetch(`${base}/api/boot`, { headers: { ...h, Origin: 'https://pirate.example' } });
  assert.equal(other.headers.get('access-control-allow-origin'), null);
  assert.equal((await fetch(`${base}/api/logout`, { method: 'POST', headers: h })).status, 200);
  assert.equal((await fetch(`${base}/api/boot`, { headers: h })).status, 401);
});

test('étapes, chronomètre, rapport KPI et push', async () => {
  const chef = client();
  assert.equal((await chef('POST', '/api/login', { email: 'chef@t.mg', password: 'motdepasse2' })).s, 200);
  const cora = await member(chef, 'Cora', 'cora@t.mg'), dan = await member(chef, 'Dan', 'dan@t.mg');
  const boot = (await cora('GET', '/api/boot')).j;
  const id = Object.fromEntries(boot.users.map((u) => [u.name, u.id]));
  assert.equal(boot.push, true);

  // push : appareil enregistré, jeton périmé oublié
  assert.equal((await cora('POST', '/api/devices', { token: 'tel-cora', platform: 'android' })).s, 200);
  assert.equal((await cora('POST', '/api/devices', { token: 'perime', platform: 'ios' })).s, 200);
  const p = (await chef('POST', '/api/projects', { name: 'Alasora' })).j.id;
  const t = (await chef('POST', '/api/tasks', { title: 'Câblage', assignee_id: id.Cora, project_id: p, minutes: 180 })).j.id;
  await wait(() => pushes.some((m) => m.token === 'tel-cora' && m.data.task === String(t) && /Câblage/.test(m.notification.body)));
  const { DatabaseSync } = await import('node:sqlite');
  const devices = () => { const x = new DatabaseSync(path.join(dir, 'taches.db'), { readOnly: true }); const l = x.prepare('SELECT token FROM devices').all().map((r) => r.token); x.close(); return l; };
  await wait(() => !devices().includes('perime'));
  assert.ok(devices().includes('tel-cora'));

  // étapes : l'avancement et le statut suivent
  assert.equal((await dan('POST', `/api/tasks/${t}/steps`, { title: 'x' })).s, 403);
  for (const title of ['Repérer', 'Tirer', 'Sertir', 'Étiqueter']) assert.equal((await cora('POST', `/api/tasks/${t}/steps`, { title })).s, 200);
  let d = (await cora('GET', `/api/tasks/${t}`)).j;
  assert.equal(d.steps.length, 4);
  await cora('PATCH', `/api/steps/${d.steps[0].id}`, { done: true });
  d = (await cora('GET', `/api/tasks/${t}`)).j;
  assert.equal(d.task.progress, 25); assert.equal(d.task.status, 'doing');
  assert.equal((await dan('PATCH', `/api/steps/${d.steps[1].id}`, { done: true })).s, 403);
  for (const s of d.steps.slice(1)) await cora('PATCH', `/api/steps/${s.id}`, { done: true });
  d = (await cora('GET', `/api/tasks/${t}`)).j; assert.equal(d.task.status, 'done'); assert.ok(d.task.done_at);
  await cora('DELETE', `/api/steps/${d.steps[3].id}`);
  await cora('PATCH', `/api/steps/${d.steps[2].id}`, { done: false });
  d = (await cora('GET', `/api/tasks/${t}`)).j; assert.equal(d.task.progress, 67); assert.equal(d.task.status, 'doing');
  const row = (await cora('GET', '/api/boot')).j.tasks.find((x) => x.id === t);
  assert.equal(row.steps, 3); assert.equal(row.steps_done, 2);

  // chronomètre : un seul à la fois par personne
  const t2 = (await cora('POST', '/api/tasks', { title: 'Support caisse' })).j.id;
  assert.equal((await cora('POST', `/api/tasks/${t2}/timer`, { action: 'stop' })).s, 400);
  assert.equal((await cora('POST', `/api/tasks/${t2}/timer`, { action: 'start' })).s, 200);
  assert.equal((await cora('GET', `/api/tasks/${t2}`)).j.task.status, 'doing');
  assert.equal((await cora('GET', '/api/boot')).j.me.timer.task_id, t2);
  assert.equal((await cora('POST', `/api/tasks/${t}/timer`, { action: 'start' })).s, 200);
  assert.equal((await cora('GET', '/api/boot')).j.me.timer.task_id, t);
  assert.equal((await cora('GET', `/api/tasks/${t2}`)).j.times[0].ended_at !== null, true);
  await cora('POST', `/api/tasks/${t}/timer`, { action: 'stop' });
  assert.equal((await cora('GET', '/api/boot')).j.me.timer, null);
  assert.equal((await dan('POST', `/api/tasks/${t}/time`, { minutes: 30 })).s, 403);
  assert.equal((await cora('POST', `/api/tasks/${t}/time`, { minutes: 0 })).s, 400);
  assert.equal((await cora('POST', `/api/tasks/${t}/time`, { minutes: 90 })).s, 200);
  assert.equal((await cora('POST', `/api/tasks/${t2}/time`, { minutes: 45 })).s, 200);
  d = (await cora('GET', `/api/tasks/${t}`)).j; assert.ok(d.spent >= 5400);
  assert.equal((await dan('DELETE', `/api/times/${d.times[0].id}`)).s, 403);
  await cora('PATCH', `/api/tasks/${t2}`, { status: 'done' });

  // rapport de la semaine : Build = projet, Run = le reste
  const r = (await chef('GET', '/api/report')).j;
  const c = r.members.find((m) => m.name === 'Cora');
  assert.equal(c.done, 1); assert.equal(c.run_done, 1);
  assert.equal(c.build_spent, 90); assert.equal(c.run_spent, 45);
  assert.equal(r.tasks.find((x) => x.id === t).kind, 'build');
  // Objectif Build : au moins 30 % du temps sur les projets ; la part de chacun et de l'équipe.
  assert.equal(r.build_target, 30);
  assert.equal(c.build_share, 67, '90 min de Build sur 135');
  assert.equal(r.members.find((m) => m.name === 'Dan').build_share, null, 'pas de temps saisi');
  assert.equal(r.totals.build_share, Math.round((r.totals.build_spent * 100) / r.totals.spent));
  const old = await chef('GET', '/api/report.csv?from=2020-01-06');
  assert.match(old.j, /Objectif Build \(% du temps\);Part Build \(%\);Résultat\r\n30;;Aucun temps saisi/);
  assert.equal((await chef('GET', '/api/report?from=2020-01-06')).j.totals.build_share, null);
  assert.equal((await chef('GET', '/api/report?from=2026-13-01')).s, 400);
  const csv = await chef('GET', '/api/report.csv');
  assert.match(csv.h.get('content-type'), /text\/csv/);
  assert.match(csv.j, /Câblage;Build;Alasora;Cora;En cours;;3,00;1,50/);
  assert.match(csv.j, /Support caisse;Run;;Cora;Terminée;/);
  assert.match(csv.j, /Passé Build \(h\);Part Build \(%\);En retard/);
  assert.match(csv.j, /\r\nCora;1;1;0;[\d,]+;2,25;0,75;1,50;67;0\r\n/);
  assert.match(csv.j, new RegExp(`\\r\\n30;${r.totals.build_share};${r.totals.build_share >= 30 ? 'Atteint' : 'Non atteint'}\\r\\n`));

  // compte désactivé : plus de push
  await chef('PATCH', `/api/users/${id.Cora}`, { active: false });
  const n = pushes.length;
  await chef('POST', '/api/tasks', { title: 'Après départ', assignee_id: id.Dan });
  await chef('PATCH', `/api/users/${id.Cora}`, { active: true });
  assert.equal(pushes.filter((m) => m.token === 'tel-cora').length, pushes.slice(0, n).filter((m) => m.token === 'tel-cora').length);
});

test('calendrier du guichet : heures et jours ouvrés', () => {
  const h = parseHours('08:00-12:00,13:00-17:00');
  assert.deepEqual(h, [[480, 720], [780, 1020]]);
  assert.deepEqual(parseHours('n’importe quoi'), [[0, 1440]]);
  const at = (d) => `${d.getDay()} ${String(d.getHours()).padStart(2, '0')}:${String(d.getMinutes()).padStart(2, '0')}`;
  const lun = (hh, mm) => new Date(2026, 11, 21, hh, mm); // lundi 21 décembre 2026
  assert.equal(at(addWork(lun(11, 30), 60, h, '12345')), '1 13:30', 'la pause de midi est sautée');
  assert.equal(at(addWork(lun(7, 0), 30, h, '12345')), '1 08:30', 'avant l’ouverture');
  assert.equal(at(addWork(lun(12, 30), 0, h, '12345')), '1 13:00', 'prochain moment ouvré');
  assert.equal(at(addWork(new Date(2026, 11, 25, 16, 30), 60, h, '12345')), '1 08:30', 'vendredi soir → lundi');
  assert.equal(at(addWork(new Date(2026, 11, 26, 10, 0), 0, h, '12345')), '1 08:00', 'samedi → lundi');
  assert.equal(at(addWork(lun(9, 0), 8 * 60, h, '12345')), '2 09:00', 'une journée de travail');
  assert.equal(workBetween(lun(7, 0), new Date(2026, 11, 22, 10, 30), h, '12345'), 8 * 60 + 150, 'heures ouvrées entre deux dates');
  assert.equal(workBetween(new Date(2026, 11, 25, 16, 0), new Date(2026, 11, 28, 9, 0), h, '12345'), 120, 'le week-end ne compte pas');
  assert.equal(workBetween(lun(10, 0), lun(9, 0), h), 0);
});

test('délais de traitement : lecture, affichage et état', () => {
  const h = parseHours('08:00-12:00,13:00-17:00');
  assert.equal(parseDelay('1j', h), 480); assert.equal(parseDelay('1h30', h), 90); assert.equal(parseDelay('45 min', h), 45);
  assert.equal(parseDelay('2,5j', h), 1200); assert.equal(parseDelay('bof', h), null); assert.equal(parseDelay('', h), null);
  assert.deepEqual(parseDelays('', h), { 4: { take: 60, fix: 240 }, 3: { take: 240, fix: 480 }, 2: { take: 480, fix: 1440 }, 1: { take: 960, fix: 2400 } });
  assert.deepEqual(parseDelays('30min/2h,,bof/1h', h)[4], { take: 30, fix: 120 });
  assert.deepEqual(parseDelays('30min/2h,,bof/1h', h)[3], { take: 240, fix: 480 }, 'vide → valeurs par défaut');
  assert.deepEqual(parseDelays('30min/2h,,bof/1h', h)[2], { take: 480, fix: 480 }, 'illisible → défaut, et la résolution ne précède jamais la prise en charge');
  assert.deepEqual([45, 60, 90, 480, 1440].map((m) => fmtDelay(m, h)), ['45 min', '1 h', '1 h 30', '1 j', '3 j']);
  assert.equal(fmtDelay(1440, parseHours('00:00-24:00')), '24 h');
  const by = new Date(2026, 11, 23, 9, 0), at = (hh, mm) => new Date(2026, 11, 23, hh, mm);
  assert.equal(delayState(by, null, at(1, 0), 60, h, '12345'), 'pending', 'la nuit ne compte pas');
  assert.equal(delayState(by, null, at(8, 50), 60, h, '12345'), 'soon');
  assert.equal(delayState(by, null, at(9, 1), 60, h, '12345'), 'late');
  assert.equal(delayState(by, at(8, 59), at(12, 0), 60, h, '12345'), 'met');
  assert.equal(delayState(by, at(9, 5), at(12, 0), 60, h, '12345'), 'missed');
});

test('guichet : demande, file d’attente, heure prévue, accusé et avis', async () => {
  const chef = client(), guest = client();
  assert.equal((await chef('POST', '/api/login', { email: 'chef@t.mg', password: 'motdepasse2' })).s, 200);
  const eve = await member(chef, 'Eve', 'eve@t.mg'), fred = await member(chef, 'Fred', 'fred@t.mg');
  const id = Object.fromEntries((await chef('GET', '/api/boot')).j.users.map((u) => [u.name, u.id]));
  // Corps décodé selon son en-tête : nodemailer envoie un texte sans accent tel quel (7bit),
  // et le décoder quand même en quoted-printable abîmerait un lien « #lien=A1… ».
  const qp = (m) => {
    const i = m.indexOf('\n\n'), enc = /^Content-Transfer-Encoding:\s*([\w-]+)/im.exec(m.slice(0, i))?.[1]?.toLowerCase();
    if (i < 0 || !['quoted-printable', 'base64'].includes(enc)) return m;
    const body = m.slice(i + 2), raw = enc === 'base64' ? Buffer.from(body.replace(/\s+/g, ''), 'base64')
      : Buffer.from(body.replace(/=\r?\n/g, '').replace(/=([0-9A-F]{2})/g, (_, x) => String.fromCharCode(parseInt(x, 16))), 'latin1');
    return `${m.slice(0, i)}\n\n${raw.toString('utf8')}`;
  };
  const mailTo = (who) => mails.map(qp).filter((m) => m.includes(`To: ${who}`));

  const cfg = (await guest('GET', '/api/guichet/config')).j;
  assert.equal(cfg.categories.length, 8); assert.equal(cfg.mail, true);
  assert.equal((await guest('GET', '/guichet')).s, 200);
  const base = { name: 'Alice Rabe', email: 'alice@t.mg', place: 'Comptabilité', category: 'imprimante', title: 'L’imprimante n’imprime plus', urgency: 2 };
  // garde-fous
  assert.equal((await guest('POST', '/api/guichet/demandes', base, false, {})).s, 403, 'en-tête X-App exigé');
  assert.equal((await guest('POST', '/api/guichet/demandes', { ...base, email: 'alice@ailleurs.mg' })).s, 400, 'domaine non autorisé');
  assert.equal((await guest('POST', '/api/guichet/demandes', { ...base, category: 'x' })).s, 400);
  assert.equal((await guest('POST', '/api/guichet/demandes', { ...base, title: '' })).s, 400);
  const bot = (await guest('POST', '/api/guichet/demandes', { ...base, site_web: 'http://spam' })).j;
  assert.equal((await guest('POST', '/api/guichet/suivi', { tokens: [bot.token] })).j.demandes.length, 0, 'robot ignoré');

  // trois demandes
  const A = (await guest('POST', '/api/guichet/demandes', base)).j;
  const B = (await guest('POST', '/api/guichet/demandes', { ...base, name: 'Bao', email: 'bao@t.mg', category: 'compte', title: 'Mot de passe bloqué', urgency: 3 })).j;
  const C = (await guest('POST', '/api/guichet/demandes', { ...base, name: 'Cyn', email: 'cyn@t.mg', category: 'ordinateur', title: 'PC lent' })).j;
  assert.ok(A.id && A.token);
  await wait(() => mailTo('alice@t.mg').some((m) => /bien reçu votre demande/.test(m) && m.includes('/guichet#lien=')));
  assert.ok((await chef('GET', '/api/boot')).j.notifs.some((n) => /Nouvelle demande au guichet/.test(n.text)));
  const track = async (tok) => (await guest('POST', '/api/guichet/suivi', { tokens: [tok] })).j.demandes[0];
  let a = await track(A.token);
  assert.equal(a.state, 'new'); assert.equal(a.step, 0); assert.equal(a.assignee, null);
  assert.equal(a.waiting, 1, 'la demande bloquante de Bao passe avant au tri');
  assert.equal((await guest('POST', '/api/guichet/suivi', { tokens: ['faux'] })).j.demandes.length, 0);

  // pièce jointe : image acceptée, exécutable refusé, jeton exigé
  const up = (tok, name) => guest('POST', `/api/guichet/fichiers?name=${encodeURIComponent(name)}`, Buffer.from('png'), true, { 'X-App': '1', 'X-Suivi': tok });
  assert.equal((await up(A.token, 'capture.png')).s, 200);
  assert.equal((await up(A.token, 'virus.exe')).s, 400);
  assert.equal((await up('faux', 'capture.png')).s, 404);

  // tri : le responsable confie, un membre prend pour lui seulement
  const boot = (await chef('GET', '/api/boot')).j;
  const reqA = boot.requests.find((r) => r.id === A.id);
  assert.equal(reqA.state, 'new'); assert.equal(reqA.files.length, 1); assert.equal(reqA.token, undefined, 'jeton jamais renvoyé');
  assert.equal((await fred('POST', `/api/requests/${A.id}/assign`, { assignee_id: id.Eve })).s, 403);
  assert.equal((await chef('POST', `/api/requests/${A.id}/assign`, { assignee_id: id.Eve, minutes: 30 })).s, 200);
  assert.equal((await chef('POST', `/api/requests/${A.id}/assign`, { assignee_id: id.Eve })).s, 400, 'déjà prise en charge');
  assert.equal((await chef('POST', `/api/requests/${C.id}/assign`, { assignee_id: id.Eve, minutes: 60 })).s, 200);
  assert.equal((await eve('POST', `/api/requests/${B.id}/assign`, {})).s, 200, 'Eve prend la demande de Bao pour elle');
  await wait(() => mailTo('alice@t.mg').some((m) => /Eve s’occupe de votre demande/.test(m) && /Heure prévue/.test(m)));

  // file d'Eve : Bao (haute) puis Alice puis Cyn ; heure prévue = cumul des durées
  const close = (iso, min) => Math.abs(Date.parse(iso) - (Date.now() + min * 6e4)) < 3 * 6e4;
  a = await track(A.token);
  const b = await track(B.token), c = await track(C.token);
  assert.equal(a.assignee, 'Eve'); assert.equal(a.step, 1);
  assert.equal(b.ahead, 0); assert.equal(a.ahead, 1); assert.equal(c.ahead, 2);
  assert.ok(close(b.eta, 15), 'compte : 15 min par défaut'); assert.ok(close(a.eta, 45)); assert.ok(close(c.eta, 105));
  // Eve commence Alice : elle passe en tête
  const taskA = (await chef('GET', '/api/boot')).j.requests.find((r) => r.id === A.id).task_id;
  await eve('POST', `/api/tasks/${taskA}/timer`, { action: 'start' });
  a = await track(A.token);
  assert.equal(a.step, 2); assert.equal(a.ahead, 0); assert.equal((await track(B.token)).ahead, 1);
  // heure fixée à la main par le technicien
  const taskC = (await chef('GET', '/api/boot')).j.requests.find((r) => r.id === C.id).task_id;
  const at = new Date(Date.now() + 5 * 3600e3).toISOString();
  assert.equal((await fred('PATCH', `/api/requests/${C.id}`, { planned_at: at })).s, 403);
  assert.equal((await eve('PATCH', `/api/requests/${C.id}`, { planned_at: 'demain' })).s, 400);
  assert.equal((await eve('PATCH', `/api/requests/${C.id}`, { planned_at: at })).s, 200);
  const c2 = await track(C.token);
  assert.equal(c2.manual, true); assert.equal(Date.parse(c2.eta), Date.parse(at) + 60 * 6e4);
  assert.equal((await chef('GET', `/api/tasks/${taskC}`)).j.request.id, C.id);

  // réglée : accusé au demandeur, qui dit que ça continue → rouverte
  assert.equal((await guest('POST', '/api/guichet/avis', { token: A.token, solved: true, rating: 5 })).s, 400, 'pas encore réglée');
  await eve('PATCH', `/api/tasks/${taskA}`, { status: 'done' });
  await wait(() => mailTo('alice@t.mg').some((m) => /Eve a réglé votre demande/.test(m)));
  a = await track(A.token);
  assert.equal(a.step, 3); assert.equal(a.can_review, true); assert.equal(a.can_cancel, false);
  assert.equal((await guest('POST', '/api/guichet/avis', { token: A.token, solved: false, rating: 2 })).s, 400, 'dire ce qui ne va pas');
  assert.equal((await guest('POST', '/api/guichet/avis', { token: A.token, solved: false, rating: 2, comment: 'Toujours du papier coincé' })).s, 200);
  a = await track(A.token);
  assert.equal(a.step, 1); assert.equal(a.reopened, 1); assert.equal(a.can_review, false); assert.equal(a.ahead, 1);
  assert.ok((await eve('GET', '/api/boot')).j.notifs.some((n) => /Demande rouverte/.test(n.text)));
  // réglée à nouveau, cette fois résolue
  await eve('PATCH', `/api/tasks/${taskA}`, { status: 'done' });
  assert.equal((await guest('POST', '/api/guichet/avis', { token: A.token, solved: true, rating: 9 })).s, 400);
  assert.equal((await guest('POST', '/api/guichet/avis', { token: A.token, solved: true, rating: 5, comment: 'Merci !' })).s, 200);
  assert.equal((await guest('POST', '/api/guichet/avis', { token: A.token, solved: true, rating: 4 })).s, 400, 'un seul avis par résolution');
  a = await track(A.token);
  assert.equal(a.solved, 1); assert.equal(a.review.rating, 5);

  // lien reçu par e-mail : toutes les demandes de la personne
  assert.equal((await guest('POST', '/api/guichet/rappel', { email: 'alice@t.mg' })).s, 200);
  assert.equal((await guest('POST', '/api/guichet/rappel', { email: 'inconnu@t.mg' })).s, 200, 'même réponse');
  let lien;
  await wait(() => { const m = mailTo('alice@t.mg').filter((x) => /Voici le lien/.test(x)).pop(); lien = m && /#lien=([\w-]+)/.exec(m)?.[1]; return !!lien; });
  const viaLien = (await guest('POST', '/api/guichet/suivi', { lien })).j;
  assert.equal(viaLien.lien.email, 'alice@t.mg'); assert.deepEqual(viaLien.demandes.map((d) => d.id), [A.id]);
  assert.equal((await guest('POST', '/api/guichet/suivi', { lien: 'faux' })).j.lien, null);
  assert.equal((await guest('POST', '/api/guichet/annuler', { lien, id: C.id })).s, 404, 'pas la demande d’un autre');

  // annulation par le demandeur : sort de la file
  assert.equal((await guest('POST', '/api/guichet/annuler', { token: C.token })).s, 200);
  assert.equal((await track(C.token)).state, 'cancelled');
  assert.ok((await chef('GET', `/api/tasks/${taskC}`)).j.history.some((h) => /a annulé sa demande/.test(h.text)));

  // clore sans suite : responsable seulement, avec un message
  const D = (await guest('POST', '/api/guichet/demandes', { ...base, title: 'Doublon' })).j;
  assert.equal((await eve('POST', `/api/requests/${D.id}/close`, { note: 'x' })).s, 403);
  assert.equal((await chef('POST', `/api/requests/${D.id}/close`, {})).s, 400);
  assert.equal((await chef('POST', `/api/requests/${D.id}/close`, { note: 'Déjà signalé, voir demande précédente.' })).s, 200);
  assert.equal((await track(D.token)).note, 'Déjà signalé, voir demande précédente.');
  // tâche supprimée : la demande revient à trier
  const taskB = (await chef('GET', '/api/boot')).j.requests.find((r) => r.id === B.id).task_id;
  assert.equal((await chef('DELETE', `/api/tasks/${taskB}`)).s, 200);
  assert.equal((await track(B.token)).state, 'new');

  // fichier joint : réservé à l'équipe
  const fileId = (await chef('GET', '/api/boot')).j.requests.find((r) => r.id === A.id).files[0].id;
  assert.equal((await eve('GET', `/api/request-files/${fileId}`)).j, 'png');
  assert.equal((await guest('GET', `/api/request-files/${fileId}`)).s, 401);

  // rapport : demandes et satisfaction
  const g = (await chef('GET', '/api/report')).j;
  assert.ok(g.guichet.received >= 4); assert.equal(g.guichet.rated, 2); assert.equal(g.guichet.satisfaction, 3.5); assert.equal(g.guichet.unsolved, 1);
  assert.equal(g.members.find((m) => m.name === 'Eve').satisfaction, 3.5);
  assert.match((await chef('GET', '/api/report.csv')).j, /Satisfaction moyenne/);
});

test('guichet : délais de traitement, alerte et rapport', async () => {
  const chef = client(), guest = client();
  assert.equal((await chef('POST', '/api/login', { email: 'chef@t.mg', password: 'motdepasse2' })).s, 200);
  const gaby = await member(chef, 'Gaby', 'gaby@t.mg');
  const { DatabaseSync } = await import('node:sqlite');
  // Fait comme si la demande était arrivée il y a `min` minutes.
  const age = (id, min) => { const x = new DatabaseSync(path.join(dir, 'taches.db')); x.prepare('UPDATE requests SET created_at=? WHERE id=?').run(new Date(Date.now() - min * 6e4).toISOString(), id); x.close(); };
  const boot = async () => (await chef('GET', '/api/boot')).j;
  const req = async (id) => (await boot()).requests.find((r) => r.id === id);
  const ask = async (title, urgency) => (await guest('POST', '/api/guichet/demandes', { name: 'Hugo', email: 'hugo@t.mg', category: 'reseau', title, urgency })).j;
  const minutes = (a, b) => Math.round((new Date(b) - new Date(a)) / 6e4);

  const b0 = await boot();
  assert.deepEqual(b0.guichet.delais[0], { priority: 4, take: '1 h', fix: '4 h' });
  assert.deepEqual(b0.guichet.delais[2], { priority: 2, take: '24 h', fix: '72 h' }, 'ouvert 24 h sur 24 : une journée vaut 24 h');

  const A = await ask('Plus de réseau au 2e étage', 4);
  let a = await req(A.id);
  assert.equal(a.sla.priority, 4); assert.equal(minutes(a.created_at, a.sla.take_by), 60); assert.equal(minutes(a.created_at, a.sla.fix_by), 240);
  assert.equal(a.sla.take, 'pending'); assert.equal(a.sla.late, false);

  // Personne ne l'a prise depuis 2 h : le responsable est prévenu, une seule fois.
  age(A.id, 120); srv.kill('SIGUSR2');
  const alerts = async (re) => (await boot()).notifs.filter((n) => re.test(n.text)).length;
  await wait(async () => (await alerts(new RegExp(`demande n° ${A.id} .*devait être prise en charge`))) === 1);
  a = await req(A.id);
  assert.equal(a.sla.take, 'late'); assert.equal(a.sla.late, true);
  srv.kill('SIGUSR2'); await new Promise((r) => setTimeout(r, 300));
  assert.equal(await alerts(new RegExp(`demande n° ${A.id} .*devait être prise en charge`)), 1, 'pas de deuxième alerte');

  // Prise en charge en retard ; la résolution dépasse ensuite ses 4 h : le technicien est prévenu aussi.
  const t = (await chef('POST', `/api/requests/${A.id}/assign`, { assignee_id: (await gaby('GET', '/api/boot')).j.me.id })).j.task;
  a = await req(A.id);
  assert.equal(a.sla.take, 'missed'); assert.equal(a.sla.fix, 'pending');
  age(A.id, 300); srv.kill('SIGUSR2');
  await wait(async () => (await gaby('GET', '/api/boot')).j.notifs.some((n) => n.task_id === t && /devait être réglée/.test(n.text)));
  assert.ok((await chef('GET', `/api/tasks/${t}`)).j.history.some((x) => /Délai de résolution dépassé/.test(x.text)));
  assert.equal((await req(A.id)).sla.fix, 'late');
  assert.equal((await gaby('PATCH', `/api/tasks/${t}`, { status: 'done' })).s, 200);
  assert.equal((await req(A.id)).sla.fix, 'missed');

  // Une demande prise et réglée à temps.
  const B = await ask('Souris qui ne marche plus', 2);
  const tb = (await gaby('POST', `/api/requests/${B.id}/assign`, {})).j.task;
  assert.equal((await gaby('PATCH', `/api/tasks/${tb}`, { status: 'done' })).s, 200);
  const bb = await req(B.id);
  assert.equal(bb.sla.take, 'met'); assert.equal(bb.sla.fix, 'met'); assert.equal(bb.sla.priority, 2);

  const r = (await chef('GET', '/api/report')).j.guichet.sla;
  assert.ok(r.taken >= 2 && r.resolved >= 2);
  assert.equal(r.taken - r.taken_ok >= 1, true, 'la prise en charge en retard compte');
  const csv = (await chef('GET', '/api/report.csv')).j;
  assert.match(csv, /Prises en charge;dont dans les délais/);
});

test('modèles de procédures : exemples, création, utilisation et droits', async () => {
  const chef = client();
  assert.equal((await chef('POST', '/api/login', { email: 'chef@t.mg', password: 'motdepasse2' })).s, 200);
  const ida = await member(chef, 'Ida', 'ida@t.mg'), jo = await member(chef, 'Jo', 'jo@t.mg');
  const models = async (c = chef) => (await c('GET', '/api/boot')).j.templates;

  // Les modèles proposés s'ajoutent une seule fois.
  assert.equal((await chef('POST', '/api/templates/exemples')).j.added, 4);
  assert.equal((await chef('POST', '/api/templates/exemples')).j.added, 0, 'pas de doublon');
  let l = await models(ida);
  assert.deepEqual(l.map((t) => t.title), ['Arrivée d’un employé', 'Contrôle des sauvegardes', 'Départ d’un employé', 'Installation d’une caisse']);
  assert.ok(l.every((t) => Array.isArray(t.steps) && t.steps.length >= 5));

  // Un membre crée son modèle ; les étapes vides sont ignorées.
  const r = await ida('POST', '/api/templates', { title: 'Changer un toner', priority: 2, minutes: 15, steps: ['Commander le toner', '  ', 'Remplacer la cartouche', 'Imprimer une page de test'] });
  assert.equal(r.s, 200);
  const id = r.j.id;
  assert.deepEqual((await models()).find((t) => t.id === id).steps, ['Commander le toner', 'Remplacer la cartouche', 'Imprimer une page de test']);
  assert.equal((await ida('POST', '/api/templates', { title: 'changer UN toner' })).s, 400, 'nom déjà pris');
  assert.equal((await ida('POST', '/api/templates', { title: 'Autre', steps: 'pas une liste' })).s, 400);
  assert.equal((await ida('POST', '/api/templates', { title: 'Trop', steps: Array.from({ length: 101 }, (_, i) => `É${i}`) })).s, 400);

  // Seuls son auteur et le responsable le modifient ou le suppriment.
  assert.equal((await jo('PATCH', `/api/templates/${id}`, { minutes: 5 })).s, 403);
  assert.equal((await jo('DELETE', `/api/templates/${id}`)).s, 403);
  assert.equal((await ida('PATCH', `/api/templates/${id}`, { minutes: 20 })).s, 200);
  let m = (await models()).find((t) => t.id === id);
  assert.equal(m.minutes, 20); assert.equal(m.steps.length, 3, 'le reste ne change pas');
  assert.equal((await chef('PATCH', `/api/templates/${id}`, { steps: [...m.steps, 'Ranger l’ancienne cartouche'] })).s, 200);
  m = (await models()).find((t) => t.id === id);
  assert.equal(m.steps.length, 4);

  // Utiliser un modèle : la tâche est créée avec ses étapes, dans l'ordre.
  const t = (await ida('POST', '/api/tasks', { title: 'Changer le toner de la compta', priority: m.priority, minutes: m.minutes, steps: m.steps, template_id: id })).j.id;
  const d = (await ida('GET', `/api/tasks/${t}`)).j;
  assert.deepEqual(d.steps.map((x) => x.title), m.steps);
  assert.equal(d.task.progress, 0);
  assert.ok(d.history.some((x) => x.text === 'a créé la tâche à partir du modèle « Changer un toner »'));
  assert.equal((await ida('POST', '/api/tasks', { title: 'Tous les jours', days: '12345', steps: ['a'] })).s, 400, 'pas d’étapes sur une tâche quotidienne');

  assert.equal((await chef('DELETE', `/api/templates/${id}`)).s, 200);
  assert.equal((await models()).some((x) => x.id === id), false);
  assert.equal((await chef('DELETE', `/api/templates/${id}`)).s, 404);
});

test('parc informatique : matériel, tâches, import, export et garanties', async () => {
  const chef = client();
  assert.equal((await chef('POST', '/api/login', { email: 'chef@t.mg', password: 'motdepasse2' })).s, 200);
  const kim = await member(chef, 'Kim', 'kim@t.mg');
  const ymd = (days) => new Date(Date.now() + days * 864e5).toLocaleDateString('sv-SE', { timeZone: 'Indian/Antananarivo' });
  const fr = (iso) => iso.split('-').reverse().join('/');
  const list = async () => (await kim('GET', '/api/assets')).j.assets;
  const alerts = async (c, re) => (await c('GET', '/api/boot')).j.notifs.filter((n) => re.test(n.text));
  const tick = async () => { srv.kill('SIGUSR2'); await new Promise((r) => setTimeout(r, 300)); };

  // Un membre ajoute du matériel ; le numéro est unique, sans tenir compte des majuscules.
  let r = await kim('POST', '/api/assets', { tag: 'PC-10', kind: 'portable', model: 'Dell Latitude 5440', serial: 'SN123', holder: 'Mamy Rakoto', site: 'Siège', bought: '15/03/2024', warranty: ymd(400) });
  assert.equal(r.s, 200);
  const pc = r.j.id;
  r = await kim('POST', '/api/assets', { tag: 'pc-10' });
  assert.equal(r.s, 400); assert.match(r.j.error, /PC-10 est déjà utilisé \(Dell Latitude 5440\)/);
  assert.equal((await kim('POST', '/api/assets', { tag: 'X', kind: 'fusée' })).s, 400);
  assert.match((await kim('POST', '/api/assets', { tag: 'X', warranty: '31/02/2027' })).j.error, /Fin de garantie : date « 31\/02\/2027 » non valide/);
  assert.equal((await kim('POST', '/api/assets', { tag: 'PC-2' })).s, 200);
  let l = await list();
  assert.deepEqual(l.map((a) => a.tag), ['PC-2', 'PC-10'], 'PC-2 avant PC-10');
  assert.equal(l[0].kind, 'poste'); assert.equal(l[1].bought, '2024-03-15'); assert.equal(l[1].status, 'service'); assert.equal(l[1].tasks, 0);

  // Les tâches se rattachent au matériel ; sa fiche montre l'historique des interventions.
  const t1 = (await kim('POST', '/api/tasks', { title: 'Écran qui clignote', asset_id: pc })).j.id;
  assert.equal((await kim('POST', '/api/tasks', { title: 'x', asset_id: 9999 })).s, 404);
  let d = (await kim('GET', `/api/tasks/${t1}`)).j;
  assert.equal(d.asset.tag, 'PC-10'); assert.equal(d.asset.holder, 'Mamy Rakoto');
  assert.ok(d.history.some((h) => h.text === 'a rattaché le matériel PC-10'));
  const t2 = (await kim('POST', '/api/tasks', { title: 'Batterie à changer' })).j.id;
  assert.equal((await kim('PATCH', `/api/tasks/${t2}`, { asset_id: pc })).s, 200);
  assert.equal((await kim('PATCH', `/api/tasks/${t1}`, { status: 'done' })).s, 200);
  let a = (await kim('GET', `/api/assets/${pc}`)).j;
  assert.equal(a.asset.tasks, 2); assert.equal(a.asset.open, 1);
  assert.deepEqual(a.tasks.map((t) => t.title).sort(), ['Batterie à changer', 'Écran qui clignote']);
  assert.equal((await kim('PATCH', `/api/tasks/${t2}`, { asset_id: null })).s, 200);
  assert.ok((await kim('GET', `/api/tasks/${t2}`)).j.history.some((h) => h.text === 'a retiré le matériel'));
  assert.equal((await kim('GET', `/api/assets/${pc}`)).j.asset.tasks, 1);

  // Modification partielle : le reste ne change pas.
  assert.equal((await kim('PATCH', `/api/assets/${pc}`, { status: 'reparation', notes: 'Clavier HS' })).s, 200);
  a = (await kim('GET', `/api/assets/${pc}`)).j.asset;
  assert.equal(a.status, 'reparation'); assert.equal(a.model, 'Dell Latitude 5440'); assert.equal(a.notes, 'Clavier HS');

  // Export pour Excel.
  let csv = (await kim('GET', '/api/assets.csv')).j;
  assert.match(csv, /^\ufeff?Numéro;Type;Modèle;N° de série;Utilisateur;Lieu;État;Achat;Fin de garantie;Interventions;Notes\r\n/);
  assert.match(csv, /\r\nPC-10;Portable;Dell Latitude 5440;SN123;Mamy Rakoto;Siège;En réparation;15\/03\/2024;\d\d\/\d\d\/\d{4};1;Clavier HS\r\n/);

  // Import d'un fichier tenu à la main : en-têtes approchants, mise à jour par numéro, lignes refusées expliquées.
  const file = [
    'N° inventaire;Désignation;Type;Utilisateur;Emplacement;Etat;Fin garantie;Remarque',
    `PC-10;Dell Latitude 5440;Portable;Mamy Rakoto;Siège, bureau 2;en service;${fr(ymd(12))};`,
    'IMP-1;HP LaserJet M404;Imprimante laser;;Magasin Analakely;;;"Toner ""noir"" ; commandé"',
    'SW-1;Cisco SG350;switch;;Baie du siège;Stock;;',
    ';Ligne sans numéro;;;;;;',
    'SW-2;;réseau;;;;30/02/2027;',
    '',
  ].join('\r\n');
  r = await kim('POST', '/api/assets/import', { csv: file });
  assert.equal(r.s, 200);
  assert.equal(r.j.added, 2); assert.equal(r.j.updated, 1);
  assert.deepEqual(r.j.skipped.map((x) => x.line), [5, 6]);
  assert.match(r.j.skipped[0].reason, /numéro manquant/); assert.match(r.j.skipped[1].reason, /30\/02\/2027/);
  l = await list();
  const by = (tag) => l.find((x) => x.tag === tag);
  assert.equal(by('PC-10').site, 'Siège, bureau 2'); assert.equal(by('PC-10').status, 'service');
  assert.equal(by('PC-10').serial, 'SN123', 'colonne absente du fichier : valeur gardée');
  assert.equal(by('IMP-1').kind, 'imprimante'); assert.equal(by('IMP-1').notes, 'Toner "noir" ; commandé');
  assert.equal(by('SW-1').kind, 'reseau'); assert.equal(by('SW-1').status, 'stock');
  assert.equal((await kim('POST', '/api/assets/import', { csv: 'Nom;Lieu\nA;B' })).s, 400, 'sans colonne Numéro');

  // Le fichier exporté se réimporte tel quel, formules neutralisées comprises.
  assert.equal((await kim('POST', '/api/assets', { tag: 'X-1', model: '=1+1' })).s, 200);
  csv = (await kim('GET', '/api/assets.csv')).j;
  assert.match(csv, /\r\nX-1;Poste fixe;"'=1\+1";/);
  r = (await kim('POST', '/api/assets/import', { csv })).j;
  assert.equal(r.added, 0); assert.equal(r.updated, 5); assert.deepEqual(r.skipped, []);
  assert.equal((await list()).find((x) => x.tag === 'X-1').model, '=1+1');

  // Garanties : une seule alerte, au responsable, 30 jours avant la fin ; rien pour le matériel retiré ou déjà hors garantie.
  await kim('POST', '/api/assets', { tag: 'OLD-1', status: 'retire', warranty: ymd(5) });
  await kim('POST', '/api/assets', { tag: 'OLD-2', warranty: ymd(-3) });
  await tick();
  let g = await alerts(chef, /garantie/i);
  assert.equal(g.length, 1); assert.equal(g[0].text, `Garantie bientôt finie : PC-10 (Dell Latitude 5440) le ${fr(ymd(12))}`);
  assert.equal((await alerts(kim, /garantie/i)).length, 0);
  await tick();
  assert.equal((await alerts(chef, /garantie/i)).length, 1, 'pas de deuxième alerte');
  await kim('POST', '/api/assets', { tag: 'GA-1', warranty: ymd(20) });
  await kim('POST', '/api/assets', { tag: 'GA-2', model: 'APC 1500', kind: 'onduleur', warranty: ymd(25) });
  await tick();
  g = await alerts(chef, /garantie/i);
  assert.equal(g.length, 2);
  assert.equal(g[0].text, `2 garanties finissent dans les 30 jours : GA-1 le ${fr(ymd(20))}, GA-2 (APC 1500) le ${fr(ymd(25))}`);

  // Seul le responsable supprime ; les tâches restent, sans matériel.
  assert.equal((await kim('DELETE', `/api/assets/${pc}`)).s, 403);
  assert.equal((await chef('DELETE', `/api/assets/${pc}`)).s, 200);
  assert.equal((await kim('GET', `/api/tasks/${t1}`)).j.asset, null);
  assert.equal((await kim('GET', `/api/assets/${pc}`)).s, 404);
});

test('base de connaissances : solution notée, recherche sans accents et solutions proches', async () => {
  const chef = client();
  assert.equal((await chef('POST', '/api/login', { email: 'chef@t.mg', password: 'motdepasse2' })).s, 200);
  const bao = await member(chef, 'Bao', 'bao@t.mg');
  const mia = await member(chef, 'Mia', 'mia@t.mg');
  const mk = async (title, extra = {}) => (await bao('POST', '/api/tasks', { title, ...extra })).j.id;
  const sol = async (q) => (await mia('GET', `/api/solutions?${q}`)).j;
  const ids = async (q) => (await sol(q)).solutions.map((x) => x.id);
  const said = async (id, text) => (await bao('GET', `/api/tasks/${id}`)).j.history.some((h) => h.text === text);

  // Seuls la personne assignée, ses aides et le responsable notent la solution ; elle est notée dans l'historique.
  const lic = await mk('Licence Odoo bloquée sur la caisse 3');
  assert.equal((await mia('PATCH', `/api/tasks/${lic}`, { solution: 'x' })).s, 403);
  assert.equal((await bao('PATCH', `/api/tasks/${lic}`, { status: 'done', solution: '  Réactiver la licence dans Odoo › Paramètres, puis redémarrer la caisse.  ' })).s, 200);
  assert.equal((await bao('GET', `/api/tasks/${lic}`)).j.task.solution, 'Réactiver la licence dans Odoo › Paramètres, puis redémarrer la caisse.');
  assert.ok(await said(lic, 'a noté la solution'));
  assert.match((await bao('PATCH', `/api/tasks/${lic}`, { solution: 'y'.repeat(2001) })).j.error, /Solution : 2000 caractères maximum/);

  const imp = await mk('Imprimante de la compta : bourrage papier');
  await bao('PATCH', `/api/tasks/${imp}`, { status: 'done', solution: 'Retirer le capot arrière et le rouleau, puis nettoyer.' });
  await mk('Câblage bureau direction');

  // Sans recherche : les solutions les plus récentes d'abord ; une tâche sans solution n'y est jamais.
  let r = await sol('');
  assert.equal(r.total, 2);
  assert.deepEqual(r.solutions.map((x) => x.title), ['Imprimante de la compta : bourrage papier', 'Licence Odoo bloquée sur la caisse 3']);
  assert.equal(r.solutions[1].assignee_id, (await bao('GET', '/api/boot')).j.me.id);
  // Sans accents ni majuscules, au pluriel, en début de mot ; tous les mots doivent se trouver.
  assert.deepEqual(await ids('q=' + encodeURIComponent('licences BLOQUEES')), [lic]);
  assert.deepEqual(await ids('q=redemar'), [lic], 'la recherche porte aussi sur la solution');
  assert.deepEqual(await ids('q=' + encodeURIComponent('imprimante odoo')), []);

  // Solutions proches : au moins deux mots du titre en commun.
  const lic2 = await mk('Caisse 1 : licence Odoo refusée');
  r = await sol(`similar=${lic2}`);
  assert.deepEqual(r.solutions.map((x) => x.id), [lic]);
  assert.equal(r.solutions[0].score, 3);
  assert.match(r.solutions[0].solution, /^Réactiver la licence/);
  assert.deepEqual((await mia('GET', `/api/tasks/${lic2}`)).j.similar.map((x) => x.id), [lic], 'la fiche de la tâche les montre');
  assert.deepEqual((await mia('GET', `/api/tasks/${lic}`)).j.similar, [], 'pas sur une tâche terminée');
  assert.deepEqual(await ids(`similar=${await mk('La caisse 2 ne démarre plus')}`), [], 'un seul mot en commun ne suffit pas');
  assert.equal((await mia('GET', '/api/solutions?similar=99999')).s, 404);

  // Le même matériel compte pour un mot ; son modèle se cherche aussi.
  const hp = (await bao('POST', '/api/assets', { tag: 'IMP-9', kind: 'imprimante', model: 'HP LaserJet M404' })).j.id;
  await bao('PATCH', `/api/tasks/${imp}`, { asset_id: hp });
  assert.deepEqual(await ids(`similar=${await mk('Bourrage en sortie', { asset_id: hp })}`), [imp]);
  assert.deepEqual(await ids(`similar=${await mk('Bourrage en sortie')}`), [], 'sans le même matériel, un seul mot en commun');
  assert.deepEqual(await ids('q=m404'), [imp]);

  // Modifier puis retirer la solution.
  await bao('PATCH', `/api/tasks/${imp}`, { solution: 'Changer le rouleau d’entraînement.' });
  assert.ok(await said(imp, 'a modifié la solution'));
  await bao('PATCH', `/api/tasks/${imp}`, { solution: '' });
  assert.ok(await said(imp, 'a retiré la solution'));
  assert.equal((await sol('')).total, 1);
});

test('supervision : lecture des alertes et des e-mails', () => {
  assert.deepEqual([priorityOf('Disaster'), priorityOf('Haut'), priorityOf('warning'), priorityOf('Moyen'), priorityOf('Information'), priorityOf(''), priorityOf('???')], [4, 4, 3, 3, 2, 4, 4]);
  assert.deepEqual(parseAlerts({ heartbeat: null, monitor: null, msg: 'Uptime Kuma - Testing' }), { test: true, alerts: [] });
  assert.deepEqual(parseAlerts({ heartbeat: { status: 3 }, monitor: { id: 1, name: 'x' } }).alerts, [], 'maintenance : rien');
  assert.deepEqual(parseAlerts([1, 2]).alerts, []);
  assert.equal(parseAlerts({ test: true }).test, true);
  assert.equal(parseAlerts({}).test, true, 'corps vide : un essai');
  const z = parseAlerts({ event_id: 12, event_value: '0', subject: 'Resolved: Ping perdu', host: 'RTR-1' }).alerts[0];
  assert.deepEqual([z.ref, z.state, z.title], ['id:12', 'resolved', 'Resolved: Ping perdu (RTR-1)']);
  assert.equal(parseAlerts({ message: 'Onduleur sur batterie\nautonomie 12 min' }).alerts[0].title, 'Onduleur sur batterie');
  assert.deepEqual(parseAlerts({ id: 'nas-disque', status: 'resolved' }).alerts.map((x) => [x.ref, x.state]), [['id:nas-disque', 'resolved']], 'rétabli sans titre');

  // E-mail encodé (sujet en base64, texte HTML en ISO-8859-1 « quoted-printable ») ; échec et réussite ont la même référence.
  const raw = ['From: =?UTF-8?Q?Synology_NAS?= <nas@t.mg>', 'Subject: =?UTF-8?B?w4ljaGVjIGRlIGxhIHTDomNoZSBkZSBzYXV2ZWdhcmRlIEVSUA==?=',
    'Content-Type: multipart/alternative; boundary="b1"', '', '--b1', 'Content-Type: text/html; charset=iso-8859-1',
    'Content-Transfer-Encoding: quoted-printable', '', '<p>La t=E2che a =E9chou=E9 =E0 03:00.</p><style>p{}</style>', '--b1--', ''].join('\r\n');
  const m = parseMail(Buffer.from(raw).toString('latin1'));
  assert.deepEqual(m, { from: 'Synology NAS <nas@t.mg>', subject: 'Échec de la tâche de sauvegarde ERP', text: 'La tâche a échoué à 03:00.' });
  const fail = mailAlert(m), ok = mailAlert({ from: '', subject: 'TR: La tâche de sauvegarde ERP a réussi', text: '' });
  assert.deepEqual([fail.state, fail.priority, ok.state, ok.title], ['problem', 4, 'resolved', 'La tâche de sauvegarde ERP a réussi']);
  assert.equal(fail.ref, ok.ref);
  assert.equal(mailAlert({ from: '', subject: '[Warning] Job SRV-ERP', text: '' }).priority, 3);
  assert.equal(mailAlert({ from: '', subject: 'Rapport de sauvegarde', text: 'Statut : réussi, 0 erreur' }).state, 'problem', 'le sujet neutre, le texte parle d’erreur');
  assert.equal(mailAlert({ from: '', subject: 'Rapport de sauvegarde', text: 'Tout est OK.' }).state, 'resolved');
});

test('supervision : Uptime Kuma, Grafana, Zabbix et e-mails de sauvegarde créent des tâches', async () => {
  const chef = client();
  assert.equal((await chef('POST', '/api/login', { email: 'chef@t.mg', password: 'motdepasse2' })).s, 200);
  const ops = await member(chef, 'Ops', 'ops@t.mg');
  const chefId = (await chef('GET', '/api/boot')).j.me.id, opsId = (await ops('GET', '/api/boot')).j.me.id;
  const hook = async (src, body) => {
    const x = await fetch(src.url.replace(/^https?:\/\/[^/]+/, base), { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify(body) });
    return { s: x.status, j: await x.json() };
  };
  const detail = async (id) => (await chef('GET', `/api/tasks/${id}`)).j;
  const sources = async () => (await chef('GET', '/api/supervision')).j.sources;

  // Seul le responsable gère les sources.
  assert.equal((await ops('GET', '/api/supervision')).s, 403);
  assert.equal((await ops('POST', '/api/supervision', { name: 'x', kind: 'kuma' })).s, 403);
  assert.equal((await chef('POST', '/api/supervision', { name: 'x', kind: 'nagios' })).s, 400);
  const kuma = (await chef('POST', '/api/supervision', { name: 'Sondes', kind: 'kuma', assignee_id: opsId })).j.source;
  assert.match(kuma.url, /\/api\/hooks\/[0-9a-f]{40}$/);
  assert.equal(kuma.email, `${kuma.url.split('/').pop()}@localhost`);
  assert.equal((await chef('GET', '/api/supervision')).j.smtp.port, 3920);

  // Le message d'essai d'Uptime Kuma ne crée rien, mais se voit.
  let r = await hook(kuma, { heartbeat: null, monitor: null, msg: 'Uptime Kuma - Testing' });
  assert.deepEqual([r.s, r.j.test], [200, true]);
  assert.equal((await sources()).find((x) => x.id === kuma.id).last_text, 'Message de test reçu.');

  // Panne : une tâche urgente pour Ops, prévenue.
  const down = { heartbeat: { status: 0, msg: 'timeout of 48000ms exceeded' }, monitor: { id: 7, name: 'Site boutique', url: 'https://boutique.t.mg' } };
  r = await hook(kuma, down);
  const [tk] = r.j.tasks;
  let d = await detail(tk);
  assert.deepEqual([d.task.title, d.task.priority, d.task.assignee_id, d.task.status], ['Site boutique ne répond plus', 4, opsId, 'todo']);
  assert.match(d.task.description, /^timeout of 48000ms exceeded\nhttps:\/\/boutique\.t\.mg\n\nAlerte reçue de « Sondes » \(Uptime Kuma\), /);
  assert.deepEqual([d.alert.source, d.alert.kind, d.alert.count, d.alert.resolved_at], ['Sondes', 'kuma', 1, null]);
  assert.ok(d.history.some((h) => h.user_id === null && h.text === 'a créé la tâche à partir d’une alerte de « Sondes »'));
  let boot = (await ops('GET', '/api/boot')).j;
  assert.ok(boot.notifs.some((n) => n.text === 'Alerte Sondes : Site boutique ne répond plus'));
  assert.deepEqual(boot.alerts.find((x) => x.task === tk), { task: tk, resolved: 0 });

  // La même panne qui revient : pas de deuxième tâche.
  assert.deepEqual((await hook(kuma, down)).j.tasks, [tk]);
  d = await detail(tk);
  assert.equal(d.alert.count, 2);
  assert.ok(d.history.some((h) => h.text === 'signale de nouveau l’alerte (2 fois) : timeout of 48000ms exceeded'));
  // Rétabli : la tâche reste à terminer, Ops est prévenu.
  assert.deepEqual((await hook(kuma, { ...down, heartbeat: { status: 1, msg: 'OK' } })).j.tasks, [tk]);
  d = await detail(tk);
  assert.ok(d.alert.resolved_at); assert.equal(d.task.status, 'todo');
  boot = (await ops('GET', '/api/boot')).j;
  assert.ok(boot.notifs.some((n) => n.text === 'Rétabli : Site boutique ne répond plus. Vérifiez puis terminez la tâche.'));
  assert.equal(boot.alerts.find((x) => x.task === tk).resolved, 1);
  // Elle revient alors que la tâche est encore ouverte : toujours la même tâche.
  assert.deepEqual((await hook(kuma, down)).j.tasks, [tk]);
  d = await detail(tk);
  assert.deepEqual([d.alert.count, d.alert.resolved_at], [3, null]);
  assert.ok(d.history.some((h) => h.text.startsWith('signale que l’alerte revient (3 fois)')));
  // Tâche terminée : la panne suivante ouvre une nouvelle tâche. En attente ou en maintenance : rien.
  await ops('PATCH', `/api/tasks/${tk}`, { status: 'done' });
  r = await hook(kuma, down);
  assert.equal(r.j.tasks.length, 1); assert.notEqual(r.j.tasks[0], tk);
  assert.deepEqual((await hook(kuma, { ...down, heartbeat: { status: 2, msg: '' } })).j.tasks, []);
  assert.equal((await sources()).find((x) => x.id === kuma.id).open, 1);

  // Grafana / Alertmanager : plusieurs alertes ; la gravité donne la priorité ; la tâche va au responsable.
  const graf = (await chef('POST', '/api/supervision', { name: 'Grafana', kind: 'grafana' })).j.source;
  r = await hook(graf, { alerts: [
    { status: 'firing', fingerprint: 'a1', labels: { alertname: 'DisquePlein', instance: 'srv-erp', severity: 'warning' }, annotations: { description: 'Disque C: à 93 %' } },
    { status: 'firing', fingerprint: 'b2', labels: { alertname: 'CPU' }, annotations: { summary: 'CPU du serveur de fichiers à 100 %' } },
  ] });
  const [g1, g2] = await Promise.all(r.j.tasks.map(async (id) => (await detail(id)).task));
  assert.deepEqual([g1.title, g1.priority, g1.assignee_id], ['DisquePlein sur srv-erp', 3, chefId]);
  assert.deepEqual([g2.title, g2.priority], ['CPU du serveur de fichiers à 100 %', 4]);
  assert.deepEqual((await hook(graf, { alerts: [{ status: 'resolved', fingerprint: 'a1', labels: { alertname: 'DisquePlein' } }] })).j.tasks, [g1.id]);
  assert.equal((await hook(graf, { alerts: [{ status: 'firing', labels: { alertname: 'TestAlert' } }] })).j.test, true);

  // Zabbix (ou tout outil qui poste du JSON) : numéro d'événement, état, hôte.
  const zbx = (await chef('POST', '/api/supervision', { name: 'Zabbix', kind: 'zabbix' })).j.source;
  r = await hook(zbx, { id: '4521', status: 'PROBLEM', severity: 'Disaster', host: 'SRV-AD', title: 'Service DNS arrêté', message: 'Le service DNS ne répond plus.' });
  const z = (await detail(r.j.tasks[0])).task;
  assert.deepEqual([z.title, z.priority, z.description.split('\n')[0]], ['Service DNS arrêté (SRV-AD)', 4, 'Le service DNS ne répond plus.']);
  assert.deepEqual((await hook(zbx, { id: '4521', status: 'RESOLVED', title: 'Service DNS arrêté' })).j.tasks, [z.id]);

  // Adresse inconnue, source en pause, nouvelle clé : l'ancienne adresse ne marche plus.
  assert.equal((await hook({ url: `${base}/api/hooks/${'0'.repeat(40)}` }, { title: 'x' })).s, 404);
  assert.equal((await chef('PATCH', `/api/supervision/${zbx.id}`, { active: false })).s, 200);
  assert.equal((await hook(zbx, { title: 'x' })).s, 403);
  const graf2 = (await chef('PATCH', `/api/supervision/${graf.id}`, { new_key: true, name: 'Grafana prod' })).j.source;
  assert.notEqual(graf2.url, graf.url); assert.equal(graf2.name, 'Grafana prod'); assert.equal(graf2.kind, 'grafana');
  assert.equal((await hook(graf, { title: 'x' })).s, 404);

  // Garde-fou : 20 nouvelles tâches par heure et par source au plus.
  const flood = (await chef('POST', '/api/supervision', { name: 'Bavard', kind: 'json' })).j.source;
  for (let i = 0; i < 20; i++) assert.equal((await hook(flood, { id: `f${i}`, title: `Alerte ${i}` })).j.tasks.length, 1);
  r = await hook(flood, { id: 'f20', title: 'Alerte 20' });
  assert.deepEqual(r.j.tasks, []); assert.match(r.j.results[0], /^Plus de 20 alertes dans l’heure/);
  assert.equal((await chef('DELETE', `/api/supervision/${flood.id}`)).s, 200);
  assert.equal((await sources()).some((x) => x.id === flood.id), false);

  // E-mails de sauvegarde, par le port SMTP de réception (avec ou sans identifiant).
  const bak = (await chef('POST', '/api/supervision', { name: 'Sauvegardes', kind: 'email', assignee_id: opsId })).j.source;
  const smtp = nodemailer.createTransport({ host: '127.0.0.1', port: 3920, secure: false, ignoreTLS: true });
  await smtp.sendMail({ from: 'nas@t.mg', to: bak.email, subject: 'Échec de la tâche de sauvegarde ERP', text: 'La tâche a échoué à 03:00 : disque plein.' });
  await wait(async () => (await sources()).find((x) => x.id === bak.id).open === 1);
  const mt = (await ops('GET', '/api/boot')).j.tasks.find((t) => t.title === 'Échec de la tâche de sauvegarde ERP');
  assert.deepEqual([mt.priority, mt.assignee_id], [4, opsId]);
  assert.match((await detail(mt.id)).task.description, /^De : nas@t\.mg\n\nLa tâche a échoué à 03:00 : disque plein\./);
  const authed = nodemailer.createTransport({ host: '127.0.0.1', port: 3920, secure: false, ignoreTLS: true, auth: { user: 'nas', pass: 'peu-importe' } });
  await authed.sendMail({ from: 'nas@t.mg', to: bak.email, subject: 'La tâche de sauvegarde ERP a réussi', text: 'Terminé.' });
  await wait(async () => !!(await detail(mt.id)).alert.resolved_at);
  await assert.rejects(smtp.sendMail({ from: 'nas@t.mg', to: `${'0'.repeat(40)}@localhost`, subject: 'x', text: 'x' }), /550/);
});

test('astreinte : tour, relève, remplacements et heures de bureau', () => {
  const o = officeOf(parseHours('08:00-12:00,13:00-17:00'), '12345');
  assert.equal(officeLabel(o), 'du lundi au vendredi, de 8 h à 17 h');
  assert.equal(officeLabel(officeOf(parseHours('07:30-18:00'), '123456')), 'du lundi au samedi, de 7 h 30 à 18 h');
  assert.equal(officeLabel(officeOf(parseHours('08:00-17:00'), '135')), 'lundi, mercredi et vendredi, de 8 h à 17 h');
  assert.equal(officeLabel(officeOf(parseHours(''), '0123456')), 'tous les jours, de 0 h à 24 h');
  assert.equal(timeText('08:00'), '8 h'); assert.equal(timeText('07:30'), '7 h 30');
  // La pause de midi compte comme heure de bureau ; le soir et le week-end, non.
  const wed = (h, m = 0) => new Date(2026, 11, 23, h, m); // mercredi 23 décembre 2026
  assert.deepEqual([wed(14), wed(12, 30), wed(7, 59), wed(17), new Date(2026, 11, 26, 10)].map((t) => isOffice(t, o)), [true, true, false, false, false]);

  // Relève le lundi à 8 h ; Bob est de garde cette semaine, puis Cléa, puis Ali.
  const cfg = { users: [1, 2, 3], day: 1, time: '08:00' };
  assert.deepEqual(shiftStart(wed(14), cfg), new Date(2026, 11, 21, 8));
  assert.deepEqual(shiftStart(new Date(2026, 11, 28, 7, 59), cfg), new Date(2026, 11, 21, 8), 'avant la relève : encore la semaine d’avant');
  cfg.start = startFor(wed(14), cfg, 2);
  assert.deepEqual(onCallAt(wed(14), cfg), { user_id: 2, swap: null });
  assert.deepEqual(onCallUntil(wed(14), cfg), new Date(2026, 11, 28, 8));
  assert.deepEqual(schedule(wed(14), cfg, [], 4).map((w) => w.user_id), [2, 3, 1, 2]);
  assert.equal(onCallAt(new Date(2026, 11, 28, 8), cfg).user_id, 3);

  // Ali remplace du 24 au 26 : de la relève du 24 à celle du 27.
  const r = swapRange('2026-12-24', '2026-12-26', '08:00');
  assert.deepEqual([r.from_at, r.to_at], [new Date(2026, 11, 24, 8), new Date(2026, 11, 27, 8)]);
  const swaps = [{ id: 7, user_id: 1, from_at: r.from_at.toISOString(), to_at: r.to_at.toISOString() }];
  assert.deepEqual(onCallUntil(wed(14), cfg, swaps), new Date(2026, 11, 24, 8), 'Bob passe la main à Ali');
  assert.deepEqual(onCallAt(new Date(2026, 11, 25, 3), cfg, swaps), { user_id: 1, swap: 7 });
  assert.deepEqual(onCallUntil(new Date(2026, 11, 25, 3), cfg, swaps), new Date(2026, 11, 27, 8), 'puis Bob reprend jusqu’à lundi');
  assert.equal(onCallAt(new Date(2026, 11, 27, 8), cfg, swaps).user_id, 2);
  assert.deepEqual(schedule(wed(14), cfg, swaps, 2).map((w) => w.swaps), [[7], []]);
  assert.deepEqual(rotationBetween(r.from_at, r.to_at, cfg), [2]);
  // Une seule personne : pas de fin prévue. Personne : pas d'astreinte.
  assert.equal(onCallUntil(wed(14), { users: [5], day: 1, time: '08:00', start: '2026-12-21' }), null);
  assert.equal(onCallAt(wed(14), { users: [], day: 1, time: '08:00' }), null);
});

test('astreinte : hors des heures de bureau, seule la personne de garde est réveillée, et pour l’urgent', async () => {
  const chef = client(), guest = client();
  assert.equal((await chef('POST', '/api/login', { email: 'chef@t.mg', password: 'motdepasse2' })).s, 200);
  const g1 = await member(chef, 'Garde Un', 'garde1@t.mg'), g2 = await member(chef, 'Garde Deux', 'garde2@t.mg');
  const boot = async (c) => (await c('GET', '/api/boot')).j;
  const [b1, b2, bc] = [await boot(g1), await boot(g2), await boot(chef)];
  const id1 = b1.me.id, id2 = b2.me.id, chefId = bc.me.id, day = bc.today;
  for (const [c, tok] of [[g1, 'tel-garde1'], [g2, 'tel-garde2'], [chef, 'tel-chef']]) assert.equal((await c('POST', '/api/devices', { token: tok, platform: 'android' })).s, 200);
  const pushed = (tok) => pushes.filter((m) => m.token === tok).map((m) => m.notification.body);
  const bells = async (c) => (await boot(c)).notifs.map((n) => n.text);
  const settle = () => new Promise((r) => setTimeout(r, 300));

  // Personne de garde au départ ; tout le monde voit l'astreinte, seul le responsable l'organise.
  let r = await g1('GET', '/api/astreinte');
  assert.equal(r.s, 200); assert.equal(r.j.now, null); assert.deepEqual(r.j.weeks, []); assert.equal(r.j.office.now, false);
  assert.match(r.j.office.label, /^le \w+, de 0 h à 24 h$/);
  assert.equal(b1.oncall, null);
  assert.equal((await g1('PATCH', '/api/astreinte', { users: [id1] })).s, 403);
  assert.equal((await chef('PATCH', '/api/astreinte', { users: [id1, id1] })).s, 400);
  assert.equal((await chef('PATCH', '/api/astreinte', { users: [id1, id2], time: '25:00' })).s, 400);
  assert.equal((await chef('PATCH', '/api/astreinte', { users: [id1], current: id2 })).s, 400);

  // Tour : Garde Un cette semaine, puis Garde Deux. Relève à minuit, pour que les dates du test ne dépendent pas de l'heure.
  r = await chef('PATCH', '/api/astreinte', { users: [id1, id2], day: 1, time: '00:00', current: id1 });
  assert.equal(r.s, 200);
  assert.equal(r.j.now.user_id, id1); assert.ok(r.j.now.until);
  assert.deepEqual(r.j.weeks.map((w) => w.user_id).slice(0, 3), [id1, id2, id1]); assert.equal(r.j.weeks.length, 8);
  assert.deepEqual(r.j.config, { users: [id1, id2], day: 1, time: '00:00' });
  await settle();
  assert.match((await bells(g1))[0], /^Astreinte : c’est votre tour, jusqu’au lundi \d+ \S+ à 00:00\./);
  assert.equal(pushed('tel-garde1').length, 1, 'la relève est annoncée sur le téléphone');
  assert.deepEqual([(await boot(g2)).oncall.user_id, (await boot(g2)).oncall.office], [id1, false]);
  // Modifier le tour sans changer la personne de garde ne la prévient pas de nouveau.
  assert.equal((await chef('PATCH', '/api/astreinte', { users: [id1, id2, chefId], day: 1, time: '00:00' })).j.now.user_id, id1);
  await settle();
  assert.equal(pushed('tel-garde1').length, 1);

  // Supervision, la nuit : l'alerte urgente va à la personne de garde, pas à celle choisie pour la source.
  const kuma = (await chef('POST', '/api/supervision', { name: 'Sondes nuit', kind: 'kuma', assignee_id: id2 })).j.source;
  assert.equal(kuma.oncall, true);
  const mailSrc = (await chef('POST', '/api/supervision', { name: 'Sauvegardes par e-mail', kind: 'email' })).j.source;
  assert.equal(mailSrc.oncall, false, 'un échec de sauvegarde attend le matin, par défaut');
  const hook = async (src, body) => (await fetch(src.url.replace(/^https?:\/\/[^/]+/, base), { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify(body) })).json();
  const down = { heartbeat: { status: 0, msg: 'timeout' }, monitor: { id: 77, name: 'Pare-feu' } };
  const tid = (await hook(kuma, down)).tasks[0];
  let d = (await chef('GET', `/api/tasks/${tid}`)).j;
  assert.deepEqual([d.task.assignee_id, d.task.priority], [id1, 4]);
  assert.match(d.task.description, /hors des heures de bureau : confiée à Garde Un, d’astreinte\.$/);
  assert.match(d.history.at(-1).text, /et l’a confiée à Garde Un, d’astreinte$/);
  await settle();
  assert.equal(pushed('tel-garde1').at(-1), 'Astreinte — Alerte Sondes nuit : Pare-feu ne répond plus');
  assert.equal(pushed('tel-garde2').length, 0, 'personne d’autre n’est réveillé');
  // Rétabli : la personne de garde est prévenue tout de suite, c'est sa tâche urgente.
  await hook(kuma, { ...down, heartbeat: { status: 1, msg: 'OK' } });
  await settle();
  assert.equal(pushed('tel-garde1').at(-1), 'Astreinte — Rétabli : Pare-feu ne répond plus. Vérifiez puis terminez la tâche.');

  // Alerte moins grave, ou source qui ne réveille pas l'astreinte : la tâche va à la personne choisie, dans la cloche seulement.
  const json = (await chef('POST', '/api/supervision', { name: 'Divers', kind: 'json', assignee_id: id2 })).j.source;
  const warn = (await hook(json, { id: 'disque', title: 'Disque à 85 %', severity: 'warning' })).tasks[0];
  d = (await chef('GET', `/api/tasks/${warn}`)).j;
  assert.deepEqual([d.task.assignee_id, d.task.priority], [id2, 3]);
  const bak = (await chef('POST', '/api/supervision', { name: 'Sauvegardes nuit', kind: 'json', assignee_id: id2, oncall: false })).j.source;
  assert.equal(bak.oncall, false);
  assert.equal((await chef('PATCH', `/api/supervision/${json.id}`, { oncall: false })).j.source.oncall, false);
  const fail = (await hook(bak, { id: 'erp', title: 'Échec de la sauvegarde ERP' })).tasks[0];
  d = (await chef('GET', `/api/tasks/${fail}`)).j;
  assert.deepEqual([d.task.assignee_id, d.task.priority], [id2, 4]);
  assert.doesNotMatch(d.task.description, /astreinte/);
  await settle();
  assert.equal(pushed('tel-garde2').length, 0, 'pas de push la nuit');
  assert.deepEqual((await bells(g2)).slice(0, 2), ['Alerte Sauvegardes nuit : Échec de la sauvegarde ERP', 'Alerte Divers : Disque à 85 %']);

  // Guichet, la nuit : « Plusieurs personnes bloquées » réveille la personne de garde ; le responsable a la cloche seulement.
  const ask = { name: 'Nina', email: 'nina@t.mg', place: 'Caisse', category: 'reseau', title: 'Plus de réseau au magasin', urgency: 4 };
  const pushChef = pushed('tel-chef').length;
  assert.equal((await guest('POST', '/api/guichet/demandes', ask)).s, 200);
  await settle();
  assert.equal(pushed('tel-garde1').at(-1), 'Astreinte — Nouvelle demande au guichet : Plus de réseau au magasin (Nina, Caisse)');
  assert.equal((await bells(chef))[0], 'Nouvelle demande au guichet : Plus de réseau au magasin (Nina, Caisse)');
  assert.equal((await guest('POST', '/api/guichet/demandes', { ...ask, title: 'Souris qui accroche', urgency: 2 })).s, 200);
  await settle();
  assert.equal((await bells(chef))[0], 'Nouvelle demande au guichet : Souris qui accroche (Nina, Caisse)');
  assert.equal(pushed('tel-chef').length, pushChef, 'le responsable n’est pas réveillé');
  assert.equal(pushed('tel-garde1').filter((x) => x.includes('Souris')).length, 0, 'une demande ordinaire attend le matin');

  // Remplacement : Garde Deux prend la garde aujourd'hui. Chacun est prévenu, puis la relève est annoncée.
  assert.equal((await g1('POST', '/api/astreinte/remplacements', { user_id: id2, from: day, to: day })).s, 403);
  assert.equal((await chef('POST', '/api/astreinte/remplacements', { user_id: id2, from: day, to: '2000-01-01' })).s, 400);
  assert.equal((await chef('POST', '/api/astreinte/remplacements', { user_id: id2, from: '2000-01-01', to: '2000-01-02' })).s, 400);
  assert.equal((await chef('POST', '/api/astreinte/remplacements', { user_id: id2, from: day, to: '2099-01-01' })).s, 400);
  assert.equal((await chef('POST', '/api/astreinte/remplacements', { user_id: id2, from: 'hier', to: day })).s, 400);
  r = await chef('POST', '/api/astreinte/remplacements', { user_id: id2, from: day, to: day });
  assert.equal(r.s, 200);
  assert.deepEqual([r.j.now.user_id, r.j.now.swap], [id2, r.j.id]);
  assert.deepEqual(r.j.swaps.map((x) => [x.user_id, x.from_day, x.to_day]), [[id2, day, day]]);
  assert.deepEqual(r.j.weeks[0].swaps, [r.j.id]);
  await settle();
  const b2n = await bells(g2);
  assert.match(b2n[0], /^Astreinte : c’est votre tour, jusqu’au \S+ \d+ \S+ à 00:00\./);
  assert.match(b2n[1], /^Chef vous met d’astreinte le \S+ \d+ \S+ \(relève à 0 h\)\.$/);
  assert.match((await bells(g1))[0], /^Garde Deux vous remplace d’astreinte le /);
  // La nuit, l'alerte urgente va maintenant à Garde Deux.
  const t2 = (await hook(kuma, { heartbeat: { status: 0, msg: 'timeout' }, monitor: { id: 78, name: 'Routeur' } })).tasks[0];
  assert.equal((await chef('GET', `/api/tasks/${t2}`)).j.task.assignee_id, id2);
  await settle();
  assert.equal(pushed('tel-garde2').at(-1), 'Astreinte — Alerte Sondes nuit : Routeur ne répond plus');

  // Remplacement annulé : Garde Un reprend, et le remplaçant est prévenu.
  assert.equal((await chef('DELETE', `/api/astreinte/remplacements/${r.j.id}`)).j.now.user_id, id1);
  assert.equal((await chef('DELETE', `/api/astreinte/remplacements/${r.j.id}`)).s, 404);
  await settle();
  assert.match((await bells(g2))[0], /^Chef a annulé votre remplacement d’astreinte du /);
  assert.match((await bells(g1))[0], /^Astreinte : c’est votre tour/);

  // Plus personne dans le tour : l'astreinte s'arrête et tout redevient comme avant.
  r = await chef('PATCH', '/api/astreinte', { users: [] });
  assert.deepEqual([r.j.now, r.j.weeks], [null, []]);
  assert.equal((await boot(g1)).oncall, null);
  const t3 = (await hook(kuma, { heartbeat: { status: 0, msg: 'timeout' }, monitor: { id: 79, name: 'Borne Wi-Fi' } })).tasks[0];
  assert.equal((await chef('GET', `/api/tasks/${t3}`)).j.task.assignee_id, id2);
  await settle();
  assert.equal(pushed('tel-garde2').at(-1), 'Alerte Sondes nuit : Borne Wi-Fi ne répond plus');
  for (const src of [kuma, json, bak, mailSrc]) await chef('DELETE', `/api/supervision/${src.id}`);
});

test('mots de passe : ce qui en est un, et ce qui n’en est pas', () => {
  const masked = (t) => maskSecrets(t);
  // Un libellé suivi d'une valeur qui a l'air d'un secret.
  assert.equal(masked('Le mot de passe est Soleil2024!'), 'Le mot de passe est ••••••');
  assert.equal(masked('identifiant : admin / mot de passe : admin'), 'identifiant : admin / mot de passe : ••••••');
  assert.equal(masked('Mot de passe du compte admin de la box : X7#kq!9z'), 'Mot de passe du compte admin de la box : ••••••');
  assert.equal(masked('Le mot de passe de Rado est Rado2024 et il faut le changer'), 'Le mot de passe de Rado est •••••• et il faut le changer');
  assert.equal(masked('mot de passe « Rado 2024 »'), 'mot de passe « •••••• »');
  assert.equal(masked('le mdp c’est MonChatGris'), 'le mdp c’est ••••••');
  assert.equal(masked('Wi-Fi MAGASIN-2, clé wifi : Mag2-Wifi-2024'), 'Wi-Fi MAGASIN-2, clé wifi : ••••••');
  assert.equal(masked('Digicode = 7390'), 'Digicode = ••••••');
  assert.equal(masked('password="correct horse battery staple"'), 'password="••••••"');
  // Formats connus, sans libellé.
  assert.equal(masked('Connexion : smb://admin:P4ssw0rd@nas01/partage'), 'Connexion : smb://admin:••••••@nas01/partage');
  assert.equal(masked('mysql -u root -pS3cr3t erp'), 'mysql -u root -p•••••• erp');
  assert.equal(masked('clé AWS AKIAIOSFODNN7EXAMPLE dans le script'), 'clé AWS •••••• dans le script');
  assert.equal(masked('Authorization: Bearer abcdef0123456789abcdef'), 'Authorization: Bearer ••••••');
  assert.equal(masked('-----BEGIN OPENSSH PRIVATE KEY-----\nb3BlbnNzaC1rZXk\n-----END OPENSSH PRIVATE KEY-----\nfin'), '••••••\nfin');
  assert.deepEqual(findSecrets('api_key = 9f8e7d6c5b4a3210fedcba').map((h) => h.kind), ['key']);
  // On parle du mot de passe, sans le donner : rien à signaler.
  for (const t of ['Le mot de passe est expiré, il faut le réinitialiser.', 'Mot de passe oublié : demande de réinitialisation',
    'Le mot de passe a été changé le 12/03/2025', 'Mot de passe : ****** (voir le coffre, entrée Box magasin 2)',
    'mot de passe : voir le gestionnaire', 'mot de passe : <à demander à Hery>', 'mot de passe = 8 caractères minimum',
    'Changer le mot de passe Wi-Fi des invités', 'Le mot de passe est dans le coffre', 'mot de passe: Windows', 'Le token est expiré',
    'Pass : 3', 'pass: ok', 'Imprimante HP, numéro de série 5CG1234XYZ, garantie 2027', 'Le code d’accès est affiché sur la porte']) {
    assert.deepEqual(findSecrets(t), [], t);
  }
  // L'extrait montré à l'auteur : masqué, sur une ligne, autour du secret.
  assert.equal(secretPreview(`Bonjour,\nvoici les accès pour le NAS du magasin 2. Identifiant : admin, mot de passe : Nas!2024 — merci de le changer ensuite.`),
    '…2. Identifiant : admin, mot de passe : •••••• — merci de le changer ensuite.');
  // Fichiers : d'après le nom, ou le contenu d'un fichier texte.
  assert.equal(secretFile('Coffre.kdbx')?.kind, 'vault');
  assert.equal(secretFile('id_ed25519')?.kind, 'private');
  assert.equal(secretFile('id_ed25519.pub'), null);
  assert.equal(secretFile('Liste des mots de passe.xlsx')?.kind, 'list');
  assert.equal(secretFile('Procédure mot de passe.pdf'), null);
  assert.deepEqual(secretFile('notes.txt', Buffer.from('routeur : admin / mot de passe = Router#1')), { kind: 'password', preview: 'routeur : admin / mot de passe = ••••••', count: 1 });
  assert.equal(secretFile('notes.txt', Buffer.from('Redémarrer le routeur.')), null);
});

test('mots de passe : avertir avant d’écrire, masquer ou garder, et le guichet masque toujours', async () => {
  const chef = client(), guest = client();
  assert.equal((await chef('POST', '/api/login', { email: 'chef@t.mg', password: 'motdepasse2' })).s, 200);
  const zo = await member(chef, 'Zo', 'zo@t.mg');
  const zoId = (await zo('GET', '/api/boot')).j.me.id;
  const t = (await zo('POST', '/api/tasks', { title: 'Accès au NAS du magasin 2' })).j.id;
  const comments = async () => (await chef('GET', `/api/tasks/${t}`)).j.comments.map((c) => c.body);
  const notifs = async () => (await zo('GET', '/api/boot')).j.notifs.length;

  // Un message qui contient un mot de passe : refusé tant que l'auteur n'a pas choisi, rien n'est écrit ni envoyé.
  const before = await notifs();
  let r = await chef('POST', `/api/tasks/${t}/comments`, { body: 'Identifiant admin, mot de passe : Nas!2024' });
  assert.equal(r.s, 422);
  assert.match(r.j.error, /semble contenir un mot de passe/);
  assert.deepEqual(r.j.secret, { kinds: ['un mot de passe'], preview: 'Identifiant admin, mot de passe : ••••••', maskable: true });
  assert.deepEqual(await comments(), []);
  assert.equal(await notifs(), before);
  // « Masquer et envoyer » : le secret ne va nulle part, ni dans la tâche, ni dans l'e-mail.
  const sent = mails.length;
  assert.equal((await chef('POST', `/api/tasks/${t}/comments`, { body: 'Identifiant admin, mot de passe : Nas!2024', secrets: 'mask' })).s, 200);
  assert.deepEqual(await comments(), ['Identifiant admin, mot de passe : ••••••']);
  await wait(() => mails.length > sent);
  assert.ok(!mails.slice(sent).some((m) => m.includes('Nas!2024')));
  // « Envoyer quand même » : c'est le choix de l'auteur.
  assert.equal((await chef('POST', `/api/tasks/${t}/comments`, { body: 'code wifi : Mag2-Wifi', secrets: 'keep' })).s, 200);
  assert.equal((await comments()).at(-1), 'code wifi : Mag2-Wifi');
  // Un message qui en parle sans le donner passe sans rien demander.
  assert.equal((await chef('POST', `/api/tasks/${t}/comments`, { body: 'Le mot de passe est dans le coffre, entrée « NAS magasin 2 ».' })).s, 200);

  // Titre, description, solution, demande d'aide, notes du parc : même garde-fou.
  r = await zo('POST', '/api/tasks', { title: 'Box 4G', description: 'clé wifi : Box4G-2024' });
  assert.deepEqual([r.s, r.j.secret?.kinds], [422, ['une clé Wi-Fi']]);
  const box = (await zo('POST', '/api/tasks', { title: 'Box 4G', description: 'clé wifi : Box4G-2024', secrets: 'mask' })).j.id;
  assert.equal((await zo('GET', `/api/tasks/${box}`)).j.task.description, 'clé wifi : ••••••');
  assert.equal((await zo('PATCH', `/api/tasks/${box}`, { solution: 'Réinitialiser, puis mdp = Box4G-2025' })).s, 422);
  assert.equal((await zo('PATCH', `/api/tasks/${box}`, { solution: 'Réinitialiser, puis mdp = Box4G-2025', secrets: 'mask' })).s, 200);
  assert.equal((await zo('GET', `/api/tasks/${box}`)).j.task.solution, 'Réinitialiser, puis mdp = ••••••');
  assert.equal((await zo('PATCH', `/api/tasks/${box}`, { progress: 50 })).s, 200, 'une modification sans texte passe');
  assert.equal((await zo('POST', `/api/tasks/${box}/help`, { message: 'Je me connecte avec root / pass: Tr0ub4dor', to: [(await chef('GET', '/api/boot')).j.me.id] })).s, 422);
  assert.equal((await chef('POST', '/api/assets', { tag: 'NAS-2', kind: 'serveur', notes: 'admin / mot de passe : Nas!2024' })).s, 422);
  const nas = (await chef('POST', '/api/assets', { tag: 'NAS-2', kind: 'serveur', notes: 'admin / mot de passe : Nas!2024', secrets: 'mask' })).j.id;
  assert.equal((await chef('GET', `/api/assets/${nas}`)).j.asset.notes, 'admin / mot de passe : ••••••');
  await chef('DELETE', `/api/assets/${nas}`);

  // Fichiers : une base de mots de passe, ou un fichier texte qui en contient, demande confirmation ; le reste passe.
  const up = (name, body, q = '') => zo('POST', `/api/tasks/${t}/files?name=${encodeURIComponent(name)}${q}`, body, true);
  const stored = () => fs.readdirSync(path.join(dir, 'uploads')).length, kept = stored();
  r = await up('acces magasin.txt', Buffer.from('NAS : admin\nmot de passe = Nas!2024\n'));
  assert.equal(r.s, 422);
  assert.match(r.j.error, /^Ce fichier semble contenir un mot de passe\./);
  assert.deepEqual(r.j.secret, { kinds: ['un mot de passe'], preview: 'NAS : admin mot de passe = ••••••', maskable: false });
  assert.equal((await up('Coffre équipe.kdbx', Buffer.from([3, 217, 162, 154]))).j.secret.kinds[0], 'une base de mots de passe');
  assert.equal(stored(), kept, 'un fichier refusé n’est pas gardé');
  assert.equal((await up('procédure.txt', Buffer.from('Redémarrer le NAS puis vérifier les partages.'))).s, 200);
  assert.equal((await up('Coffre équipe.kdbx', Buffer.from([3, 217, 162, 154]), '&secrets=keep')).s, 200);
  assert.deepEqual((await chef('GET', `/api/tasks/${t}`)).j.files.map((f) => f.name).sort(), ['Coffre équipe.kdbx', 'procédure.txt']);

  // Le guichet : on ne demande rien au demandeur, on masque, et on lui dit qu'on n'en a pas besoin.
  r = await guest('POST', '/api/guichet/demandes', { name: 'Alice Rabe', email: 'alice@t.mg', place: 'Caisse', category: 'compte', title: 'Session bloquée',
    details: 'Mon identifiant est arabe, mon mot de passe : Alice2024! et ça ne marche plus', urgency: 2 });
  assert.deepEqual([r.s, r.j.masked], [200, true]);
  const g = (await guest('POST', '/api/guichet/suivi', { tokens: [r.j.token] })).j.demandes[0];
  assert.equal(g.details, 'Mon identifiant est arabe, mon mot de passe : •••••• et ça ne marche plus');
  r = await guest('POST', '/api/guichet/demandes', { name: 'Alice Rabe', email: 'alice@t.mg', place: 'Caisse', category: 'compte', title: 'Mot de passe oublié', urgency: 2 });
  assert.deepEqual([r.s, r.j.masked], [200, false]);

  // Une alerte de supervision qui cite une chaîne de connexion : masquée d'office.
  const src = (await chef('POST', '/api/supervision', { name: 'Scripts', kind: 'json', assignee_id: zoId })).j.source;
  const x = await fetch(src.url.replace(/^https?:\/\/[^/]+/, base), { method: 'POST', headers: { 'Content-Type': 'application/json' },
    body: JSON.stringify({ id: 'dump', title: 'Échec du dump ERP', message: 'mysqldump -u backup -pB4ckup! erp : Access denied' }) });
  const task = (await x.json()).tasks[0];
  assert.match((await chef('GET', `/api/tasks/${task}`)).j.task.description, /^mysqldump -u backup -p•••••• erp : Access denied\n/);
  await chef('DELETE', `/api/supervision/${src.id}`);
});

test('tâches en cours : au-delà de 3 par personne, la réponse prévient, sans bloquer', async () => {
  const chef = client();
  assert.equal((await chef('POST', '/api/login', { email: 'chef@t.mg', password: 'motdepasse2' })).s, 200);
  const noa = await member(chef, 'Noa', 'noa@t.mg');
  const ivo = await member(chef, 'Ivo', 'ivo@t.mg');
  const noaId = (await noa('GET', '/api/boot')).j.me.id, ivoId = (await ivo('GET', '/api/boot')).j.me.id;
  assert.equal((await noa('GET', '/api/boot')).j.wip, 3, 'limite par défaut');
  const mk = async (title, extra = {}) => (await noa('POST', '/api/tasks', { title, ...extra })).j.id;
  const [t1, t2, t3, t4] = [await mk('Câblage salle 1'), await mk('Câblage salle 2'), await mk('Câblage salle 3'), await mk('Câblage salle 4')];

  // Jusqu'à 3 tâches en cours : rien à signaler.
  for (const t of [t1, t2, t3]) assert.equal((await noa('PATCH', `/api/tasks/${t}`, { status: 'doing' })).j.wip, undefined);
  // La 4e, lancée avec le chronomètre : la réponse le dit, mais la tâche passe bien « En cours ».
  let r = await noa('POST', `/api/tasks/${t4}/timer`, { action: 'start' });
  assert.deepEqual([r.s, r.j.wip], [200, { user_id: noaId, name: 'Noa', count: 4, limit: 3 }]);
  assert.equal((await noa('GET', `/api/tasks/${t4}`)).j.task.status, 'doing');
  await noa('POST', `/api/tasks/${t4}/timer`, { action: 'stop' });
  // Une tâche déjà en cours qui avance : pas de nouvelle alerte.
  assert.equal((await noa('PATCH', `/api/tasks/${t4}`, { progress: 50 })).j.wip, undefined);
  // Une étape cochée fait passer la tâche « En cours » : même alerte.
  const t5 = await mk('Câblage salle 5', { steps: ['Tirer les câbles', 'Brasser'] });
  const st = (await noa('GET', `/api/tasks/${t5}`)).j.steps[0].id;
  assert.equal((await noa('PATCH', `/api/steps/${st}`, { done: true })).j.wip.count, 5);

  // Le responsable confie une tâche en cours : c'est la charge de la personne qui la reçoit qui compte.
  assert.equal((await chef('PATCH', `/api/tasks/${t2}`, { assignee_id: ivoId })).j.wip, undefined, 'Ivo en a une seule');
  assert.equal((await chef('PATCH', `/api/tasks/${t1}`, { status: 'done' })).j.wip, undefined);
  r = await chef('PATCH', `/api/tasks/${t1}`, { status: 'doing' });
  assert.deepEqual(r.j.wip, { user_id: noaId, name: 'Noa', count: 4, limit: 3 });
  for (const t of [t1, t2, t3, t4, t5]) await chef('DELETE', `/api/tasks/${t}`);
});

test('point du matin : le dernier jour de bureau', () => {
  const day = (d, h = 0) => new Date(2026, 11, d, h).getTime();
  assert.equal(lastWorkday(new Date(2026, 11, 23, 9), '12345').getTime(), day(22), 'mercredi : mardi');
  assert.equal(lastWorkday(new Date(2026, 11, 21, 9), '12345').getTime(), day(18), 'lundi : le vendredi');
  assert.equal(lastWorkday(new Date(2026, 11, 27, 9), '12345').getTime(), day(25), 'dimanche : le vendredi');
  assert.equal(lastWorkday(new Date(2026, 11, 21, 9), '1').getTime(), day(14), 'un seul jour : la semaine d’avant');
  assert.equal(lastWorkday(new Date(2026, 11, 21, 9), '0123456').getTime(), day(20));
  assert.equal(lastWorkday(new Date(2026, 11, 21, 9), '').getTime(), day(20), 'sans jour de bureau : la veille');
});

test('point du matin : hier, aujourd’hui et ce qui bloque, pour chaque membre', async () => {
  const chef = client();
  assert.equal((await chef('POST', '/api/login', { email: 'chef@t.mg', password: 'motdepasse2' })).s, 200);
  const tsiry = await member(chef, 'Tsiry', 'tsiry@t.mg');
  const haja = await member(chef, 'Haja', 'haja@t.mg');
  const hajaId = (await haja('GET', '/api/boot')).j.me.id;
  const day = (n) => new Date(Date.now() + 3 * 36e5 + n * 864e5).toISOString().slice(0, 10); // Madagascar
  const mk = async (title, extra = {}) => (await tsiry('POST', '/api/tasks', { title, ...extra })).j.id;
  const fw = await mk('Mise à jour du pare-feu');
  await tsiry('PATCH', `/api/tasks/${fw}`, { status: 'done' });
  const cab = await mk('Câblage étage 2', { priority: 1 });
  await tsiry('PATCH', `/api/tasks/${cab}`, { status: 'doing' });
  await tsiry('POST', `/api/tasks/${cab}/time`, { minutes: 45 });
  const toner = await mk('Commande de toners', { due: day(0), priority: 3 });
  const late = await mk('Relancer le fournisseur', { due: day(-2) });
  await mk('Licence Office', { due: day(1) });
  await mk('Ranger la salle serveur');
  const mail = await mk('Migration de la messagerie');
  await tsiry('PATCH', `/api/tasks/${mail}`, { status: 'blocked' });
  const rh = await mk('Imprimante RH');
  await tsiry('POST', `/api/tasks/${rh}/help`, { message: 'Le pilote ne s’installe pas', to: [hajaId] });

  // Tout le monde peut l'ouvrir. « Hier » : depuis le dernier jour de bureau (ici, le seul jour de bureau, il y a 4 jours).
  const p = (await tsiry('GET', '/api/point')).j;
  assert.equal(p.date, day(0));
  assert.equal(p.since, day(-4));
  assert.equal(typeof p.triage, 'number');
  const t = p.members.find((m) => m.name === 'Tsiry'), h = p.members.find((m) => m.name === 'Haja');
  assert.deepEqual(t.done.map((x) => x.title), ['Mise à jour du pare-feu']);
  assert.equal(t.spent, 45);
  // Aujourd'hui : en cours d'abord, puis à faire pour aujourd'hui ou en retard ; ni demain ni sans échéance.
  assert.deepEqual(t.today.map((x) => x.id), [cab, toner, late]);
  assert.deepEqual(t.today.map((x) => [x.status, x.due]), [['doing', null], ['todo', day(0)], ['todo', day(-2)]]);
  assert.deepEqual(t.blocked.map((x) => x.title), ['Migration de la messagerie']);
  assert.deepEqual(t.help, [{ task_id: rh, title: 'Imprimante RH', to_id: hajaId, to_name: 'Haja', status: 'open' }]);
  assert.deepEqual([h.done, h.today, h.blocked, h.help, h.spent], [[], [], [], [], 0]);
  // Une aide acceptée bloque encore ; une tâche terminée, plus.
  await haja('PATCH', `/api/help/${(await tsiry('GET', `/api/tasks/${rh}`)).j.help[0].id}`, { status: 'accepted' });
  assert.equal((await tsiry('GET', '/api/point')).j.members.find((m) => m.name === 'Tsiry').help[0].status, 'accepted');
  await tsiry('PATCH', `/api/tasks/${rh}`, { status: 'done' });
  assert.deepEqual((await tsiry('GET', '/api/point')).j.members.find((m) => m.name === 'Tsiry').help, []);
  // Un membre désactivé n'y est plus.
  await chef('PATCH', `/api/users/${hajaId}`, { active: false });
  assert.ok(!(await chef('GET', '/api/point')).j.members.some((m) => m.name === 'Haja'));
});

test('mentions : @Prénom, nom complet, accents et adresses e-mail', () => {
  const users = [{ id: 1, name: 'Hery Rabe' }, { id: 2, name: 'Hery Rakoto' }, { id: 3, name: 'Lova Andria' }, { id: 4, name: 'Éric Ny' }, { id: 5, name: 'Lovasoa' }];
  const ids = (body) => findMentions(body, users).map((u) => u.id);
  assert.deepEqual(ids('@Lova tu peux regarder ?'), [3]);
  assert.deepEqual(ids('Merci @lova, et @eric aussi.'), [3, 4], 'ni majuscules ni accents');
  assert.deepEqual(ids('@Hery Rabe tu as la clé ?'), [1], 'le nom complet l’emporte');
  assert.deepEqual(ids('@Hery qui est disponible ?'), [1, 2], 'un prénom partagé vise les deux');
  assert.deepEqual(ids('(@Lovasoa)'), [5], '@Lovasoa ne vise pas Lova');
  assert.deepEqual(ids('Écrire à lova@demo.mg'), [], 'une adresse e-mail n’est pas une mention');
  assert.deepEqual(ids('@Lov @ Lova'), []);
  assert.deepEqual(ids('@Lova puis encore @LOVA'), [3]);
});

test('mentions : la personne mentionnée est alertée, puis suit la discussion', async () => {
  const chef = client();
  assert.equal((await chef('POST', '/api/login', { email: 'chef@t.mg', password: 'motdepasse2' })).s, 200);
  const nirina = await member(chef, 'Nirina Rabe', 'nirina@t.mg');
  const mamy = await member(chef, 'Mamy Ravelo', 'mamy@t.mg');
  const idOf = async (c) => (await c('GET', '/api/boot')).j.me.id;
  const [nirinaId, mamyId] = [await idOf(nirina), await idOf(mamy)];
  const t = (await chef('POST', '/api/tasks', { title: 'Onduleur du local technique' })).j.id;
  const seen = async (c) => (await c('GET', '/api/boot')).j.notifs.filter((n) => n.task_id === t).map((n) => n.text);

  // Nirina est mentionnée : elle reçoit sa propre alerte. Une adresse e-mail ne mentionne personne.
  const r = await chef('POST', `/api/tasks/${t}/comments`, { body: 'La batterie gonfle. @nirina tu passes voir ? Copie à mamy@t.mg' });
  assert.equal(r.s, 200);
  assert.deepEqual(r.j.mentioned, [{ id: nirinaId, name: 'Nirina Rabe' }]);
  assert.deepEqual(await seen(nirina), ['Chef vous mentionne dans « Onduleur du local technique »']);
  assert.deepEqual(await seen(mamy), []);
  await wait(() => mails.some((m) => /nirina@t\.mg/.test(m) && /La batterie gonfle/.test(m)));

  // Elle suit ensuite la discussion ; celui qu'on mentionne alors ne reçoit qu'une alerte, pas deux.
  await mamy('POST', `/api/tasks/${t}/comments`, { body: 'Je regarde le modèle.' });
  assert.equal((await seen(nirina))[0], 'Mamy Ravelo a écrit sur « Onduleur du local technique »');
  await chef('POST', `/api/tasks/${t}/comments`, { body: 'Merci @Mamy Ravelo !' });
  assert.deepEqual(await seen(mamy), ['Chef vous mentionne dans « Onduleur du local technique »']);
  assert.equal((await seen(nirina))[0], 'Chef a écrit sur « Onduleur du local technique »');

  // Se mentionner soi-même ou mentionner un membre désactivé n'alerte personne.
  assert.deepEqual((await chef('POST', `/api/tasks/${t}/comments`, { body: 'Note pour @Chef' })).j.mentioned, []);
  await chef('PATCH', `/api/users/${mamyId}`, { active: false });
  assert.deepEqual((await chef('POST', `/api/tasks/${t}/comments`, { body: '@Mamy tu as fini ?' })).j.mentioned, []);
  // Les cinq messages sont aussi partis par e-mail à Nirina, qui suit la discussion.
  await wait(() => mails.filter((m) => /nirina@t\.mg/.test(m)).length === 5);
});

test('tâches répétées : chaque semaine ou chaque mois, et le jour du rappel', () => {
  const d = (x) => new Date(`${x}T10:00:00`);
  const ymd = (x) => `${x.getFullYear()}-${String(x.getMonth() + 1).padStart(2, '0')}-${String(x.getDate()).padStart(2, '0')}`;
  assert.ok(repeatsOn({ days: '135' }, d('2026-12-21')), 'le lundi');
  assert.ok(!repeatsOn({ days: '135' }, d('2026-12-22')));
  assert.ok(repeatsOn({ days: '', monthday: 5 }, d('2027-01-05')));
  assert.ok(!repeatsOn({ days: '', monthday: 5 }, d('2027-01-06')));
  // Le 31 devient le dernier jour d'un mois plus court, années bissextiles comprises.
  assert.ok(repeatsOn({ monthday: 31 }, d('2027-02-28')));
  assert.ok(!repeatsOn({ monthday: 31 }, d('2028-02-28')));
  assert.ok(repeatsOn({ monthday: 31 }, d('2028-02-29')));
  assert.ok(repeatsOn({ monthday: 31 }, d('2027-04-30')));
  assert.equal(ymd(nextRun({ monthday: 5 }, d('2027-01-06'))), '2027-02-05');
  assert.equal(ymd(nextRun({ days: '1' }, d('2026-12-23'))), '2026-12-28');
  assert.equal(ymd(nextRun({ days: '3' }, d('2026-12-23'))), '2026-12-23', 'ce jour compris');
  // Le rappel part la veille, ou le vendredi pour un lundi ou un dimanche (bureau du lundi au vendredi).
  assert.equal(ymd(remindOn('2026-12-24', '12345')), '2026-12-23');
  assert.equal(ymd(remindOn('2026-12-28', '12345')), '2026-12-25');
  assert.equal(ymd(remindOn('2026-12-27', '12345')), '2026-12-25');
  assert.equal(dueWord('2026-12-24', d('2026-12-23')), 'demain');
  assert.equal(dueWord('2026-12-28', d('2026-12-25')), 'lundi');
});

test('tâches répétées : chaque mois le même jour', async () => {
  const chef = client();
  assert.equal((await chef('POST', '/api/login', { email: 'chef@t.mg', password: 'motdepasse2' })).s, 200);
  const day = (n) => new Date(Date.now() + 3 * 36e5 + n * 864e5).toISOString().slice(0, 10); // Madagascar
  const dom = Number(day(0).slice(8));
  const mine = async (title) => (await chef('GET', '/api/boot')).j.tasks.filter((t) => t.title === title);

  // Le jour choisi est aujourd'hui : la tâche du mois est créée tout de suite.
  let r = await chef('POST', '/api/tasks', { title: 'Test de restauration des sauvegardes', monthday: dom, minutes: 60 });
  assert.equal(r.s, 200);
  assert.equal(r.j.next, day(0));
  const [made] = await mine('Test de restauration des sauvegardes');
  assert.equal(made.due, day(0));
  const b = (await chef('GET', '/api/boot')).j;
  const rt = b.routines.find((x) => x.title === 'Test de restauration des sauvegardes');
  assert.deepEqual([rt.monthday, rt.days, made.routine_id], [dom, '', rt.id]);
  assert.equal((await chef('GET', `/api/tasks/${made.id}`)).j.history.at(-1).text, 'Créée automatiquement (tâche mensuelle)');
  srv.kill('SIGUSR2'); await new Promise((res) => setTimeout(res, 300));
  assert.equal((await mine('Test de restauration des sauvegardes')).length, 1, 'une seule par mois');

  // Un autre jour : rien aujourd'hui, et la réponse dit quand elle viendra.
  const other = dom === 1 ? 2 : 1;
  r = await chef('POST', '/api/tasks', { title: 'Rapport mensuel', monthday: other });
  assert.ok(r.j.next > day(0) && r.j.next.endsWith(`-0${other}`), r.j.next);
  assert.deepEqual(await mine('Rapport mensuel'), []);
  // Chaque semaine : la réponse dit aussi quand.
  assert.equal((await chef('POST', '/api/tasks', { title: 'Relevé des onduleurs', days: '0123456' })).j.next, day(0));

  for (const [body, re] of [
    [{ monthday: 0 }, /Jour du mois/], [{ monthday: 32 }, /Jour du mois/],
    [{ monthday: 3, days: '1' }, /pas les deux/], [{ monthday: 3, steps: ['a'] }, /étapes/],
  ]) assert.match((await chef('POST', '/api/tasks', { title: 'x', ...body })).j.error, re);
});

test('rappel la veille : un message par personne et par échéance, aux heures de bureau', async () => {
  // Un second serveur, ouvert tous les jours et à toute heure : le rappel peut partir maintenant.
  const dir2 = fs.mkdtempSync(path.join(os.tmpdir(), 'taches-')), base2 = 'http://127.0.0.1:3921';
  const srv2 = spawn(process.execPath, ['server.js'], { env: { ...process.env, PORT: 3921, DATA_DIR: dir2, TZ: 'Indian/Antananarivo', ADMIN_NAME: 'Chef', ADMIN_EMAIL: 'chef@t.mg',
    ADMIN_PASSWORD: 'motdepasse1', BUREAU_JOURS: '0123456', BUREAU_HEURES: '00:00-24:00' }, stdio: ['ignore', 'inherit', 'inherit'] });
  try {
    await wait(() => fetch(`${base2}/healthz`).then((r) => r.ok).catch(() => false));
    const at = clientAt(base2), chef = at(), zo = at();
    assert.equal((await chef('POST', '/api/login', { email: 'chef@t.mg', password: 'motdepasse1' })).s, 200);
    await chef('POST', '/api/password', { current: 'motdepasse1', password: 'motdepasse2' });
    const pw = (await chef('POST', '/api/users', { name: 'Zo', email: 'zo@t.mg' })).j.password;
    await zo('POST', '/api/login', { email: 'zo@t.mg', password: pw });
    await zo('POST', '/api/password', { current: pw, password: 'nouveaumdp1' });
    const zoId = (await zo('GET', '/api/boot')).j.me.id;
    const day = (n) => new Date(Date.now() + 3 * 36e5 + n * 864e5).toISOString().slice(0, 10); // Madagascar
    const mk = async (title, due, extra = {}) => (await chef('POST', '/api/tasks', { title, due, assignee_id: zoId, ...extra })).j.id;
    await mk('Changer le toner', day(1));
    await mk('Renouveler le certificat', day(1), { priority: 3 });
    const cables = await mk('Commander des câbles', day(2));
    const fini = await mk('Déjà fini', day(1));
    await chef('PATCH', `/api/tasks/${fini}`, { status: 'done' });
    await mk('Pour aujourd’hui', day(0));
    const prep = (await chef('POST', '/api/tasks', { title: 'Préparer la réunion', due: day(1) })).j.id;
    // Une tâche créée le jour même n'a pas de rappel : on vient d'en parler. Les autres datent d'hier.
    const db = new DatabaseSync(path.join(dir2, 'taches.db'));
    db.prepare("UPDATE tasks SET created_at='2020-01-01T00:00:00.000Z'").run();
    db.close();
    await mk('Créée aujourd’hui', day(1));
    const tick = async () => { srv2.kill('SIGUSR2'); await new Promise((r) => setTimeout(r, 300)); };
    const rappels = async (c) => (await c('GET', '/api/boot')).j.notifs.filter((n) => /^Rappel/.test(n.text)).map((n) => [n.text, n.task_id]);

    await tick();
    assert.deepEqual(await rappels(zo), [['Rappel : 2 tâches sont à faire pour demain : « Renouveler le certificat » et « Changer le toner »', null]]);
    assert.deepEqual(await rappels(chef), [['Rappel : « Préparer la réunion » est à faire pour demain', prep]]);
    await tick();
    assert.equal((await rappels(zo)).length, 1, 'un seul rappel par échéance');
    // Une nouvelle échéance, un nouveau rappel.
    await chef('PATCH', `/api/tasks/${cables}`, { due: day(1) });
    await tick();
    assert.deepEqual((await rappels(zo))[0], ['Rappel : « Commander des câbles » est à faire pour demain', cables]);
  } finally {
    srv2.kill();
    fs.rmSync(dir2, { recursive: true, force: true });
  }
});

test('étiquettes : même orthographe, limites et droits', async () => {
  const chef = client();
  assert.equal((await chef('POST', '/api/login', { email: 'chef@t.mg', password: 'motdepasse2' })).s, 200);
  const fara = await member(chef, 'Fara', 'fara@t.mg'), noro = await member(chef, 'Noro', 'noro@t.mg');
  const labels = async (c, id) => JSON.parse((await c('GET', `/api/tasks/${id}`)).j.task.labels);
  // « #ERP » perd son dièse ; « réseau » et « RÉSEAU » reprennent l'orthographe déjà utilisée.
  const a = (await fara('POST', '/api/tasks', { title: 'Switch du 2e étage', labels: ['Réseau', ' #ERP ', 'réseau'] })).j.id;
  assert.deepEqual(await labels(fara, a), ['Réseau', 'ERP']);
  const b = (await noro('POST', '/api/tasks', { title: 'Borne wifi', labels: 'RÉSEAU, Matériel' })).j.id;
  assert.deepEqual(await labels(noro, b), ['Réseau', 'Matériel']);
  assert.deepEqual((await chef('GET', '/api/boot')).j.labels.slice(0, 3), ['Réseau', 'ERP', 'Matériel']);
  // Changer ou retirer, avec l'historique ; seuls ceux qui travaillent sur la tâche le peuvent.
  assert.equal((await fara('PATCH', `/api/tasks/${a}`, { labels: ['Matériel'] })).s, 200);
  assert.deepEqual(await labels(fara, a), ['Matériel']);
  await fara('PATCH', `/api/tasks/${a}`, { labels: [] });
  const h = (await fara('GET', `/api/tasks/${a}`)).j.history.map((x) => x.text);
  assert.deepEqual(h.slice(0, 2), ['a retiré les étiquettes', 'a changé les étiquettes : Matériel']);
  assert.equal((await noro('PATCH', `/api/tasks/${a}`, { labels: ['x'] })).s, 403);
  assert.match((await fara('PATCH', `/api/tasks/${a}`, { labels: ['a'.repeat(31)] })).j.error, /30 caractères au plus/);
  assert.match((await fara('PATCH', `/api/tasks/${a}`, { labels: ['1', '2', '3', '4', '5', '6', '7'] })).j.error, /6 étiquettes au plus/);
});

test('bloquée par : attendre une tâche, sans boucle, et prévenir quand elle est terminée', async () => {
  const chef = client();
  assert.equal((await chef('POST', '/api/login', { email: 'chef@t.mg', password: 'motdepasse2' })).s, 200);
  const fara = client(), noro = client();
  await fara('POST', '/api/login', { email: 'fara@t.mg', password: 'nouveaumdp1' });
  await noro('POST', '/api/login', { email: 'noro@t.mg', password: 'nouveaumdp1' });
  const noroId = (await noro('GET', '/api/boot')).j.me.id;
  const inst = (await fara('POST', '/api/tasks', { title: 'Installer le switch' })).j.id;
  const cmd = (await noro('POST', '/api/tasks', { title: 'Commander le switch' })).j.id;
  const cable = (await noro('POST', '/api/tasks', { title: 'Tirer le câble' })).j.id;
  const seen = async (c, id) => (await c('GET', '/api/boot')).j.notifs.filter((n) => n.task_id === id).map((n) => n.text);

  // « Installer » attend « Commander » : Noro est prévenue, chaque fiche le montre, le tableau le compte.
  assert.equal((await fara('POST', `/api/tasks/${inst}/deps`, { blocker_id: cmd })).s, 200);
  assert.deepEqual(await seen(noro, cmd), ['« Installer le switch » attend que « Commander le switch » soit terminée']);
  assert.deepEqual((await fara('GET', `/api/tasks/${inst}`)).j.waits_for, [{ id: cmd, title: 'Commander le switch', status: 'todo', assignee_id: noroId }]);
  assert.deepEqual((await noro('GET', `/api/tasks/${cmd}`)).j.blocks.map((x) => x.id), [inst]);
  await fara('POST', `/api/tasks/${inst}/deps`, { blocker_id: cable });
  const waiting = async () => (await fara('GET', '/api/boot')).j.tasks.find((t) => t.id === inst).waiting;
  assert.equal(await waiting(), 2);

  // Pas de boucle, pas d'attente de soi-même, pas de tâche inconnue ; Noro ne peut pas toucher la tâche de Fara.
  assert.match((await noro('POST', `/api/tasks/${cmd}/deps`, { blocker_id: inst })).j.error, /« Installer le switch » attend déjà « Commander le switch »/);
  assert.match((await fara('POST', `/api/tasks/${inst}/deps`, { blocker_id: inst })).j.error, /elle-même/);
  assert.equal((await fara('POST', `/api/tasks/${inst}/deps`, { blocker_id: 999999 })).s, 400);
  assert.equal((await noro('POST', `/api/tasks/${inst}/deps`, { blocker_id: cmd })).s, 403);

  // Commencer quand même : rien n'est bloqué, la réponse dit ce qu'elle attend encore.
  const r = await fara('PATCH', `/api/tasks/${inst}`, { status: 'doing' });
  assert.deepEqual(r.j.waiting, [{ id: cmd, title: 'Commander le switch' }, { id: cable, title: 'Tirer le câble' }]);
  // Une des deux est finie : on attend encore l'autre, pas d'alerte. Les deux : Fara peut commencer.
  await noro('PATCH', `/api/tasks/${cmd}`, { status: 'done' });
  assert.equal(await waiting(), 1);
  assert.deepEqual(await seen(fara, inst), []);
  await noro('PATCH', `/api/tasks/${cable}`, { status: 'done' });
  assert.deepEqual(await seen(fara, inst), ['« Tirer le câble » est terminée : « Installer le switch » peut commencer']);
  assert.equal(await waiting(), 0);
  assert.equal((await fara('GET', `/api/tasks/${inst}`)).j.history[0].text, '« Tirer le câble », qu’elle attendait, est terminée');

  // Ne plus attendre ; supprimer une tâche attendue la retire aussi.
  await fara('DELETE', `/api/tasks/${inst}/deps/${cmd}`);
  assert.deepEqual((await fara('GET', `/api/tasks/${inst}`)).j.waits_for.map((x) => x.id), [cable]);
  assert.equal((await fara('GET', `/api/tasks/${inst}`)).j.history[0].text, 'n’attend plus « Commander le switch »');
  await noro('DELETE', `/api/tasks/${cable}`);
  assert.deepEqual((await fara('GET', `/api/tasks/${inst}`)).j.waits_for, []);
});
