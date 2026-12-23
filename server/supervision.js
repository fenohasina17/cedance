// Supervision : lecture des alertes envoyées par les outils (Uptime Kuma, Zabbix, Grafana / Prometheus,
// tout outil qui poste du JSON) et des e-mails de sauvegarde, plus un petit serveur SMTP de réception.
// Fonctions sans base de données, testées dans test.js.
import net from 'node:net';

const fold = (v) => String(v ?? '').normalize('NFD').replace(/\p{Diacritic}/gu, '').toLowerCase().trim();
const str = (v, max = 2000) => {
  if (v === undefined || v === null) return '';
  return (typeof v === 'object' ? JSON.stringify(v) : String(v)).trim().slice(0, max);
};

// Gravité donnée par l'outil → priorité de la tâche (4 urgente, 3 haute, 2 normale). Inconnue : urgente.
export function priorityOf(sev) {
  const s = fold(sev);
  if (/^(average|moyenne?|moyen|warning|warn|avertissement|major|majeure?)$/.test(s)) return 3;
  if (/^(info|information|informational|notice|low|basse|bas|faible|minor|mineure?|not classified|non classee?)$/.test(s)) return 2;
  return 4;
}

const RESOLVED = /^(resolved|resolu|resolue|ok|up|recovery|recovered|retabli|normal|inactive|0)$/;

/**
 * Lit le corps JSON d'une alerte. Renvoie { test, alerts } : test vaut vrai pour le message d'essai
 * d'un outil ; chaque alerte est { ref, state: 'problem' | 'resolved', title, message, priority }.
 * ref identifie l'alerte : sa résolution porte la même.
 */
export function parseAlerts(b) {
  if (!b || typeof b !== 'object' || Array.isArray(b)) return { test: false, alerts: [] };
  // Uptime Kuma : { heartbeat: { status: 0 en panne, 1 rétabli, 2 en attente, 3 maintenance, msg }, monitor: { id, name, url } }.
  if ('heartbeat' in b || 'monitor' in b) {
    const h = b.heartbeat, m = b.monitor;
    if (!h || !m) return { test: true, alerts: [] };
    if (h.status !== 0 && h.status !== 1) return { test: false, alerts: [] };
    const where = str(m.url && m.url !== 'https://' ? m.url : m.hostname, 300);
    return { test: false, alerts: [{
      ref: `kuma:${str(m.id ?? m.name, 100)}`, state: h.status === 1 ? 'resolved' : 'problem',
      title: `${str(m.name, 150) || 'Sonde'} ne répond plus`, message: [str(h.msg, 1000), where].filter(Boolean).join('\n'), priority: 4,
    }] };
  }
  // Grafana, Prometheus Alertmanager : { alerts: [{ status: 'firing' | 'resolved', labels, annotations, fingerprint }] }.
  if (Array.isArray(b.alerts)) {
    const alerts = [];
    for (const a of b.alerts.slice(0, 50)) {
      const l = a?.labels || {}, n = a?.annotations || {};
      if (l.alertname === 'TestAlert') return { test: true, alerts: [] };
      const title = str(n.summary || n.title, 200)
        || [str(l.alertname, 120) || 'Alerte', l.instance ? `sur ${str(l.instance, 70)}` : ''].filter(Boolean).join(' ');
      alerts.push({
        ref: `am:${str(a?.fingerprint, 100) || str(l, 300)}`, state: fold(a?.status) === 'resolved' ? 'resolved' : 'problem',
        title, message: str(n.description || n.message, 1500), priority: priorityOf(l.severity || l.priority),
      });
    }
    return { test: false, alerts };
  }
  // Zabbix (type de média webhook du README) ou tout autre outil : { title, message, status, id, severity, host }.
  if (b.test === true) return { test: true, alerts: [] };
  let title = str(b.title || b.subject || b.summary || b.name || b.alert, 200);
  const message = str(b.message || b.description || b.text || b.body, 1500), id = str(b.id ?? b.event_id ?? b.eventid ?? b.ref, 200);
  if (!title && !message && !id) return { test: true, alerts: [] };
  const host = str(b.host || b.hostname, 100);
  if (!title) title = message.split('\n')[0].slice(0, 200) || `Alerte ${id}`;
  if (host && !fold(title).includes(fold(host))) title = `${title.slice(0, 190 - host.length)} (${host})`;
  return { test: false, alerts: [{
    ref: `id:${id || fold(title)}`,
    state: RESOLVED.test(fold(b.status ?? b.state ?? b.event_value ?? b.value)) ? 'resolved' : 'problem',
    title, message, priority: priorityOf(b.severity || b.priority || b.level),
  }] };
}

// ---------- E-mails reçus ----------
const FAIL = /(echec|echoue|fail|error|erreur|critical|critique|abort|abandon|interromp|non effectue|incomplet|impossible|\bko\b)/;
const WARN = /(warning|avertissement)/;
const OK = /(reussi|succes|success|succeeded|completed successfully|\bok\b)/;
// Mots d'état retirés du sujet pour reconnaître la même sauvegarde, qu'elle échoue ou réussisse.
const STATE_WORD = /^(echec|echoue|fail|error|erreur|warn|avertissement|succe|reussi|termin|complet|incomplet|critic|critique|abort|interromp|effectue|impossible)/;
const SMALL = new Set(['ok', 'ko', 'avec', 'with', 'has', 'was', 'the', 'and', 'une', 'des', 'les', 'est', 'non', 'not', 'been', 'pas', 'fwd', 'job']);

/** Un e-mail reçu → une alerte. Le sujet décide, sinon le début du texte. Une réussite vaut « rétabli ». */
export function mailAlert(mail) {
  const subject = mail.subject.replace(/^((re|tr|fwd?|fw)\s*:\s*)+/i, '').trim();
  const kind = (t) => (FAIL.test(t) ? 'fail' : WARN.test(t) ? 'warn' : OK.test(t) ? 'ok' : '');
  const k = kind(fold(subject)) || kind(fold(mail.text.slice(0, 400))) || 'fail';
  const words = [...new Set(fold(subject).split(/[^a-z]+/).filter((w) => w.length >= 3 && !SMALL.has(w) && !STATE_WORD.test(w)))].sort();
  return {
    ref: `mail:${words.join(' ') || fold(mail.from)}`, state: k === 'ok' ? 'resolved' : 'problem',
    title: (subject || 'E-mail sans sujet').slice(0, 200),
    message: [mail.from ? `De : ${mail.from}` : '', mail.text.trim().slice(0, 1500)].filter(Boolean).join('\n\n'),
    priority: k === 'warn' ? 3 : 4,
  };
}

// Le message arrive octet par octet (chaîne « latin1 ») : on décode selon le jeu de caractères annoncé.
const decode = (bytes, charset = 'utf-8') => {
  try { return new TextDecoder(charset.trim().toLowerCase() || 'utf-8').decode(bytes); } catch { return new TextDecoder().decode(bytes); }
};
const bin = (s) => Buffer.from(s, 'latin1');
const qp = (s, header = false) => {
  const src = (header ? s.replace(/_/g, ' ') : s.replace(/=\r?\n/g, ''));
  const out = [];
  for (let i = 0; i < src.length; i++) {
    if (src[i] === '=' && /^[0-9A-Fa-f]{2}$/.test(src.slice(i + 1, i + 3))) { out.push(parseInt(src.slice(i + 1, i + 3), 16)); i += 2; } else out.push(src.charCodeAt(i) & 255);
  }
  return Buffer.from(out);
};
// En-têtes « =?UTF-8?B?…?= » ou « =?iso-8859-1?Q?…?= » (RFC 2047) ; sinon UTF-8 brut.
const headerText = (s) => s.replace(/(=\?[^?]+\?[bBqQ]\?[^?]*\?=)\s+(?==\?)/g, '$1').split(/(=\?[^?]+\?[bBqQ]\?[^?]*\?=)/).map((part) => {
  const m = /^=\?([^?*]+)(?:\*[^?]*)?\?([bBqQ])\?([^?]*)\?=$/.exec(part);
  if (!m) return decode(bin(part));
  return decode(m[2].toUpperCase() === 'B' ? Buffer.from(m[3], 'base64') : qp(m[3], true), m[1]);
}).join('');

function split(raw) {
  const i = raw.search(/\r?\n\r?\n/);
  return i < 0 ? [raw, ''] : [raw.slice(0, i), raw.slice(i).replace(/^\r?\n\r?\n/, '')];
}
function headers(head) {
  const h = {};
  for (const line of head.replace(/\r?\n[ \t]+/g, ' ').split(/\r?\n/)) {
    const i = line.indexOf(':');
    if (i > 0) h[line.slice(0, i).trim().toLowerCase()] ??= line.slice(i + 1).trim();
  }
  return h;
}
const param = (v, name) => {
  const m = new RegExp(`${name}\\s*=\\s*(?:"([^"]*)"|([^;\\s]+))`, 'i').exec(v || '');
  return m ? (m[1] ?? m[2]) : undefined;
};
const htmlText = (h) => h.replace(/<(style|script|head)[\s\S]*?<\/\1>/gi, '').replace(/<br\s*\/?>|<\/(p|div|tr|li|h\d)>/gi, '\n')
  .replace(/<[^>]+>/g, '').replace(/&nbsp;/g, ' ').replace(/&lt;/g, '<').replace(/&gt;/g, '>').replace(/&quot;/g, '"').replace(/&#39;|&apos;/g, '\'')
  .replace(/&#(\d+);/g, (_, n) => String.fromCodePoint(Number(n))).replace(/&amp;/g, '&').replace(/[ \t]+\n/g, '\n').replace(/\n{3,}/g, '\n\n');

// Texte lisible d'une partie : text/plain de préférence, sinon le HTML sans balises.
function partText(h, body, depth = 0) {
  const type = (h['content-type'] || 'text/plain').toLowerCase();
  if (type.startsWith('multipart/') && depth < 5) {
    const b = param(h['content-type'], 'boundary');
    if (!b) return { plain: '', html: '' };
    let plain = '', html = '';
    for (const chunk of body.split(`--${b}`).slice(1)) {
      if (chunk.startsWith('--')) break;
      const [ph, pb] = split(chunk.replace(/^\r?\n/, ''));
      const t = partText(headers(ph), pb, depth + 1);
      plain ||= t.plain; html ||= t.html;
    }
    return { plain, html };
  }
  if (!type.startsWith('text/')) return { plain: '', html: '' };
  const enc = (h['content-transfer-encoding'] || '').toLowerCase();
  const bytes = enc === 'base64' ? Buffer.from(body.replace(/\s+/g, ''), 'base64') : enc === 'quoted-printable' ? qp(body) : bin(body);
  const text = decode(bytes, param(h['content-type'], 'charset') || 'utf-8');
  return type.startsWith('text/html') ? { plain: '', html: htmlText(text) } : { plain: text, html: '' };
}

/** Lit un e-mail brut (chaîne « latin1 », telle que reçue) : expéditeur, sujet et texte. */
export function parseMail(raw) {
  const [head, body] = split(raw);
  const h = headers(head);
  const t = partText(h, body);
  return { from: headerText(h.from || '').slice(0, 200), subject: headerText(h.subject || '').replace(/\s+/g, ' ').trim().slice(0, 300), text: (t.plain || t.html).replace(/\r\n/g, '\n').trim() };
}

/**
 * Petit serveur SMTP de réception, sans chiffrement : les outils de sauvegarde du réseau y envoient
 * leurs comptes rendus. accept(adresse) renvoie la source ou null ; deliver(sources, brut) traite le message.
 * Tout identifiant est accepté si l'outil exige une authentification : c'est l'adresse qui sert de clé.
 */
export function startSmtp(port, { accept, deliver, host = 'cadence', max = 2e6 }) {
  const srv = net.createServer((sock) => {
    sock.setEncoding('latin1');
    sock.setTimeout(120e3, () => sock.destroy());
    sock.on('error', () => {});
    let buf = '', data = null, size = 0, rcpt = [], auth = 0;
    const say = (l) => { if (!sock.destroyed) sock.write(`${l}\r\n`); };
    say(`220 ${host} Cadence`);
    sock.on('data', (chunk) => {
      buf += chunk;
      if (data === null && buf.length > 8192) { sock.destroy(); return; }
      let i;
      while ((i = buf.indexOf('\n')) >= 0) {
        const line = buf.slice(0, i).replace(/\r$/, '');
        buf = buf.slice(i + 1);
        if (data !== null) {
          if (line !== '.') {
            size += line.length + 2;
            if (size <= max) data.push(line.startsWith('.') ? line.slice(1) : line);
            continue;
          }
          const raw = data.join('\r\n'), to = rcpt;
          data = null; rcpt = [];
          if (size > max) { say('552 Message trop lourd'); continue; }
          try { deliver(to, raw); say('250 OK'); } catch (e) { console.error('E-mail de supervision non traité :', e.message); say('451 Erreur, réessayez plus tard'); }
          continue;
        }
        if (auth) { auth--; say(auth ? '334 UGFzc3dvcmQ6' : '235 OK'); continue; }
        const [verb, ...rest] = line.split(' ');
        const arg = rest.join(' ');
        switch (verb.toUpperCase()) {
          case 'HELO': say(`250 ${host}`); break;
          case 'EHLO': say(`250-${host}`); say(`250-SIZE ${max}`); say('250-8BITMIME'); say('250 AUTH PLAIN LOGIN'); break;
          case 'AUTH': {
            const [mech, initial] = arg.split(' ');
            if (/^plain$/i.test(mech)) { if (initial) say('235 OK'); else { auth = 1; say('334 '); } } else if (/^login$/i.test(mech)) { auth = initial ? 1 : 2; say(initial ? '334 UGFzc3dvcmQ6' : '334 VXNlcm5hbWU6'); } else say('504 Méthode inconnue');
            break;
          }
          case 'MAIL': rcpt = []; say('250 OK'); break;
          case 'RCPT': {
            const addr = (/<([^>]*)>/.exec(arg)?.[1] ?? arg.replace(/^to:\s*/i, '')).trim();
            const src = accept(addr);
            if (src) { rcpt.push(src); say('250 OK'); } else say('550 Adresse inconnue');
            break;
          }
          case 'DATA': if (!rcpt.length) say('554 Aucun destinataire'); else { data = []; size = 0; say('354 Terminez par une ligne avec un point'); } break;
          case 'RSET': rcpt = []; say('250 OK'); break;
          case 'NOOP': say('250 OK'); break;
          case 'QUIT': say('221 Au revoir'); sock.end(); break;
          default: say('502 Commande inconnue');
        }
      }
    });
  });
  srv.on('error', (e) => console.error(`Réception des e-mails de supervision impossible (port ${port}) :`, e.message));
  srv.listen(port);
  return srv;
}
