// Remplit un serveur de DÉMONSTRATION (jamais la production) avec une équipe et des tâches d'exemple.
// 1. Lancez un serveur vide :
//    PORT=3000 DATA_DIR=./demo-data ADMIN_NAME="Hery Rabe" ADMIN_EMAIL=chef@demo.mg ADMIN_PASSWORD=demo-cadence-1 node server.js
// 2. Dans un autre terminal : node demo.js http://localhost:3000
// Comptes créés (mots de passe de démonstration) :
//    chef@demo.mg / demo-cadence-2   (responsable)
//    rado@demo.mg, lova@demo.mg, tiana@demo.mg / demo-cadence-2
const base = (process.argv[2] || 'http://localhost:3000').replace(/\/$/, '');
const PASS = 'demo-cadence-2';

async function call(token, method, path, body) {
  const r = await fetch(base + path, {
    method,
    headers: { 'X-App': '1', 'Content-Type': 'application/json', ...(token ? { Authorization: `Bearer ${token}` } : {}) },
    body: body && JSON.stringify(body),
  });
  const j = await r.json().catch(() => ({}));
  if (!r.ok) throw new Error(`${method} ${path} : ${j.error || r.status}`);
  return j;
}
async function login(email, password, next = PASS) {
  const { token } = await call(null, 'POST', '/api/login', { email, password });
  if ((await call(token, 'GET', '/api/boot')).me.must_change) await call(token, 'POST', '/api/password', { current: password, password: next });
  return token;
}
const day = (n) => { const d = new Date(); d.setDate(d.getDate() + n); return d.toISOString().slice(0, 10); };

const chef = await login('chef@demo.mg', 'demo-cadence-1');
const team = {};
for (const [name, email] of [['Rado Rakoto', 'rado@demo.mg'], ['Lova Andria', 'lova@demo.mg'], ['Tiana Ravelo', 'tiana@demo.mg']]) {
  const { password } = await call(chef, 'POST', '/api/users', { name, email });
  team[name.split(' ')[0]] = await login(email, password);
}
const ids = Object.fromEntries((await call(chef, 'GET', '/api/boot')).users.map((u) => [u.name.split(' ')[0], u.id]));

const alasora = (await call(chef, 'POST', '/api/projects', { name: 'Câblage Alasora', description: 'Réseau du nouveau site : prises, baie, brassage.', due: day(12) })).id;
const odoo = (await call(chef, 'POST', '/api/projects', { name: 'Déploiement caisses Odoo', description: 'Installation des postes de caisse dans les magasins.', due: day(25) })).id;

const t = async (who, body) => (await call(chef, 'POST', '/api/tasks', { assignee_id: ids[who], ...body })).id;
const cablage = await t('Hery', { title: 'Câblage bureau direction', project_id: alasora, priority: 3, minutes: 180, due: day(0) });
const sauvegarde = await t('Hery', { title: 'Sauvegarde serveur ERP', priority: 4, minutes: 60, due: day(-1) });
await t('Hery', { title: 'Mettre à jour les licences antivirus', priority: 2, minutes: 45, due: day(2) });
await t('Hery', { title: 'Préparer le rapport KPI de la semaine', priority: 2, minutes: 30, due: day(4) });
const caisse = await t('Rado', { title: 'Licence Odoo bloquée sur la caisse 3', project_id: odoo, priority: 4, minutes: 90, due: day(0) });
await t('Rado', { title: 'Installer l’imprimante tickets magasin 2', project_id: odoo, priority: 3, minutes: 120, due: day(1) });
await t('Lova', { title: 'Inventaire des postes du siège', priority: 1, minutes: 240, due: day(6) });
await t('Lova', { title: 'Configurer le VLAN invités', project_id: alasora, priority: 3, minutes: 150, due: day(3) });
await t('Tiana', { title: 'Remplacer l’onduleur de la salle serveur', priority: 4, minutes: 120, due: day(1) });
await call(chef, 'POST', '/api/tasks', { title: 'Contrôle des sauvegardes de la nuit', days: '12345', assignee_id: ids.Hery, priority: 2, minutes: 15 });

for (const s of ['Repérer les prises murales', 'Tirer les câbles RJ45', 'Sertir et tester', 'Étiqueter le brassage']) await call(chef, 'POST', `/api/tasks/${cablage}/steps`, { title: s });
const st = (await call(chef, 'GET', `/api/tasks/${cablage}`)).steps;
await call(chef, 'PATCH', `/api/steps/${st[0].id}`, { done: true });
await call(chef, 'PATCH', `/api/steps/${st[1].id}`, { done: true });
await call(chef, 'POST', `/api/tasks/${cablage}/time`, { minutes: 100 });
await call(chef, 'POST', `/api/tasks/${sauvegarde}/comments`, { body: 'Le disque externe est plein, je fais de la place avant de relancer.' });
await call(team.Rado, 'POST', `/api/tasks/${caisse}/time`, { minutes: 50 });
await call(team.Rado, 'POST', `/api/tasks/${caisse}/help`, { to: [ids.Hery], message: 'La licence refuse de s’activer sur la caisse 3, même après redémarrage. Tu peux regarder ?' });
await call(team.Rado, 'POST', `/api/tasks/${caisse}/comments`, { body: 'J’ai déjà vérifié la date et l’heure du poste.' });
const done = await t('Lova', { title: 'Changer le switch du 2e étage', project_id: alasora, priority: 3, minutes: 60 });
await call(team.Lova, 'POST', `/api/tasks/${done}/time`, { minutes: 75 });
await call(team.Lova, 'PATCH', `/api/tasks/${done}`, { status: 'done', solution: 'Switch remplacé par le HP 1820 de réserve ; configuration restaurée depuis la sauvegarde du NAS.' });
// Base de connaissances : des pannes déjà réglées, retrouvées sur « Licence Odoo bloquée sur la caisse 3 ».
for (const [who, body, solution] of [
  ['Rado', { title: 'Licence Odoo refusée sur la caisse 1', project_id: odoo, priority: 4, minutes: 30 }, 'Réactiver l’abonnement dans Odoo › Paramètres › Licence, puis redémarrer le poste de caisse.'],
  ['Tiana', { title: 'Imprimante tickets : bourrage papier au magasin 1', priority: 3, minutes: 20 }, 'Ouvrir le capot, retirer le rouleau, nettoyer le capteur avec un chiffon sec, puis remettre un rouleau 80 mm.'],
  ['Hery', { title: 'VPN du magasin 2 coupé chaque matin', priority: 3, minutes: 60 }, 'Le routeur redémarrait à 6 h : désactiver le redémarrage programmé dans Système › Planification.'],
]) {
  const id = await t(who, body);
  await call(team[who] || chef, 'PATCH', `/api/tasks/${id}`, { status: 'done', solution });
}
// Astreinte : une semaine chacun, relève le lundi à 8 h ; Hery remplace Lova deux jours la semaine prochaine.
const tour = await call(chef, 'PATCH', '/api/astreinte', { users: [ids.Rado, ids.Lova, ids.Hery], day: 1, time: '08:00', current: ids.Rado });
const lova = new Date(tour.weeks[1].from), dayOf = (n) => new Date(lova.getTime() + n * 864e5).toLocaleDateString('sv-SE');
await call(chef, 'POST', '/api/astreinte/remplacements', { user_id: ids.Hery, from: dayOf(2), to: dayOf(3) });
// Supervision : une sonde Uptime Kuma signale une panne, ce qui crée une tâche urgente pour Rado.
const { source } = await call(chef, 'POST', '/api/supervision', { name: 'Sondes des magasins', kind: 'kuma', assignee_id: ids.Rado });
await fetch(source.url.replace(/^https?:\/\/[^/]+/, base), { method: 'POST', headers: { 'Content-Type': 'application/json' },
  body: JSON.stringify({ heartbeat: { status: 0, msg: 'Request timeout (48 s)' }, monitor: { id: 1, name: 'Routeur du magasin 2', url: 'http://10.2.0.1' } }) });
console.log('Démonstration prête :', base);
