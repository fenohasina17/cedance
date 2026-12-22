// Tests de bout en bout de l'API : node --test test.js
import { test, after } from 'node:test';
import assert from 'node:assert/strict';
import { spawn } from 'node:child_process';
import fs from 'node:fs'; import os from 'node:os'; import path from 'node:path'; import net from 'node:net';
import http from 'node:http'; import crypto from 'node:crypto';

const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'taches-')), PORT = 3917, base = `http://127.0.0.1:${PORT}`;
const mails = [];
const smtp = net.createServer((s) => {
  let data = false, buf = ''; s.write('220 t\r\n');
  s.on('data', (d) => { buf += d; let i;
    while ((i = buf.indexOf('\r\n')) >= 0) { const l = buf.slice(0, i); buf = buf.slice(i + 2);
      if (data) { if (l === '.') { data = false; s.write('250 ok\r\n'); } else mails[mails.length - 1] += `${l}\n`; }
      else if (/^DATA/i.test(l)) { data = true; mails.push(''); s.write('354 go\r\n'); }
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
const srv = spawn(process.execPath, ['server.js'], { env: { ...process.env, PORT, DATA_DIR: dir, TZ: 'Indian/Antananarivo', ADMIN_NAME: 'Chef', ADMIN_EMAIL: 'chef@t.mg', ADMIN_PASSWORD: 'motdepasse1', SMTP_HOST: '127.0.0.1', SMTP_PORT: 3918, MAIL_FROM: 'app@t.mg', MAX_FILE_MB: 1, CORS_ORIGINS: 'http://localhost:5555', FCM_SERVICE_ACCOUNT: path.join(dir, 'fcm.json'), FCM_API_URL: 'http://127.0.0.1:3919' }, stdio: ['ignore', 'inherit', 'inherit'] });
after(() => { srv.kill(); smtp.close(); fcm.close(); fs.rmSync(dir, { recursive: true, force: true }); });

const client = () => { let cookie = ''; return async (m, u, b, raw, h = { 'X-App': '1' }) => {
  const r = await fetch(base + u, { method: m, headers: { ...h, cookie }, body: raw ? b : b && JSON.stringify(b) });
  if (r.headers.get('set-cookie')) cookie = r.headers.get('set-cookie').split(';')[0];
  const t = await r.text(); let j; try { j = JSON.parse(t); } catch { j = t; }
  return { s: r.status, j, h: r.headers }; }; };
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
  assert.equal((await chef('GET', '/api/report?from=2026-13-01')).s, 400);
  const csv = await chef('GET', '/api/report.csv');
  assert.match(csv.h.get('content-type'), /text\/csv/);
  assert.match(csv.j, /Câblage;Build;Alasora;Cora;En cours;;3,00;1,50/);
  assert.match(csv.j, /Support caisse;Run;;Cora;Terminée;/);

  // compte désactivé : plus de push
  await chef('PATCH', `/api/users/${id.Cora}`, { active: false });
  const n = pushes.length;
  await chef('POST', '/api/tasks', { title: 'Après départ', assignee_id: id.Dan });
  await chef('PATCH', `/api/users/${id.Cora}`, { active: true });
  assert.equal(pushes.filter((m) => m.token === 'tel-cora').length, pushes.slice(0, n).filter((m) => m.token === 'tel-cora').length);
});
