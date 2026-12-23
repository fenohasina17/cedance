// Calendrier de travail du guichet : ajoute des minutes ouvrées à une date,
// en sautant les pauses, les soirées et les jours non travaillés (heure locale du serveur, variable TZ).

/** « 08:00-12:00,13:00-17:00 » → [[480, 720], [780, 1020]] (minutes depuis minuit). */
export function parseHours(s) {
  const out = [];
  for (const part of String(s || '').split(',')) {
    const m = /^\s*(\d{1,2}):(\d{2})\s*-\s*(\d{1,2}):(\d{2})\s*$/.exec(part);
    if (!m) continue;
    const a = Number(m[1]) * 60 + Number(m[2]), b = Number(m[3]) * 60 + Number(m[4]);
    if (b > a && b <= 1440) out.push([a, b]);
  }
  out.sort((x, y) => x[0] - y[0]);
  return out.length ? out : [[0, 1440]];
}

const minuteOfDay = (d) => d.getHours() * 60 + d.getMinutes() + d.getSeconds() / 60 + d.getMilliseconds() / 6e4;
const at = (d, min) => { const x = new Date(d); x.setHours(0, 0, 0, Math.round(min * 6e4)); return x; };

/**
 * Date à laquelle `minutes` de travail commencées à `start` seront finies.
 * Avec 0 minute : le prochain moment ouvré (start lui-même s'il l'est déjà).
 * `days` : jours travaillés, 0 = dimanche … 6 = samedi (« 12345 » = du lundi au vendredi).
 */
export function addWork(start, minutes, hours, days = '0123456') {
  let day = new Date(start), mod = minuteOfDay(day), left = Math.max(0, minutes);
  for (let i = 0; i < 400; i++) {
    if (days.includes(String(day.getDay()))) {
      for (const [a, b] of hours) {
        if (mod >= b) continue;
        const from = Math.max(mod, a);
        if (left <= b - from) return at(day, from + left);
        left -= b - from;
        mod = b;
      }
    }
    day = new Date(day);
    day.setHours(24, 0, 0, 0);
    mod = 0;
  }
  return at(day, mod);
}

const sameDay = (a, b) => a.getFullYear() === b.getFullYear() && a.getMonth() === b.getMonth() && a.getDate() === b.getDate();

/** Minutes ouvrées entre deux dates (0 si `b` est avant `a`). */
export function workBetween(a, b, hours, days = '0123456') {
  let day = new Date(a), mod = minuteOfDay(day), n = 0;
  const end = new Date(b);
  if (end <= day) return 0;
  for (let i = 0; i < 400; i++) {
    const last = sameDay(day, end), stop = last ? minuteOfDay(end) : 1440;
    if (days.includes(String(day.getDay()))) for (const [x, y] of hours) n += Math.max(0, Math.min(y, stop) - Math.max(x, mod));
    if (last) break;
    day = new Date(day);
    day.setHours(24, 0, 0, 0);
    mod = 0;
  }
  return Math.round(n);
}

// ---------- Délais de traitement (SLA) ----------
// Pour chaque priorité (4 = urgente … 1 = basse) : délai de prise en charge et délai de résolution,
// en minutes ouvrées. « 1j » vaut une journée de travail (la somme des plages de `hours`).

const dayLength = (hours) => hours.reduce((n, [a, b]) => n + b - a, 0);

/** « 1j », « 4h », « 1h30 », « 45min » → minutes ouvrées ; null si illisible. */
export function parseDelay(s, hours) {
  const m = /^(?:(\d+(?:[.,]\d+)?)j)?(?:(\d+(?:[.,]\d+)?)h)?(?:(\d+)(?:min|mn|m)?)?$/i.exec(String(s || '').replace(/\s+/g, ''));
  if (!m || !(m[1] || m[2] || m[3])) return null;
  const n = (x) => Number(String(x || 0).replace(',', '.'));
  const min = Math.round(n(m[1]) * dayLength(hours) + n(m[2]) * 60 + n(m[3]));
  return min > 0 ? min : null;
}

/** « 1h/4h,4h/1j,1j/3j,2j/5j » (de l'urgente à la basse) → { 4: { take, fix }, …, 1: { take, fix } }. */
export function parseDelays(s, hours) {
  const day = dayLength(hours);
  const def = { 4: [60, 240], 3: [240, day], 2: [day, 3 * day], 1: [2 * day, 5 * day] };
  const parts = String(s || '').split(',');
  const out = {};
  for (const prio of [4, 3, 2, 1]) {
    const [a, b] = (parts[4 - prio] || '').split('/');
    const take = parseDelay(a, hours) ?? def[prio][0];
    out[prio] = { take, fix: Math.max(take, parseDelay(b, hours) ?? def[prio][1]) };
  }
  return out;
}

/** 240 → « 4 h », 90 → « 1 h 30 », 480 (une journée) → « 1 j », 45 → « 45 min ». */
export function fmtDelay(min, hours) {
  const day = dayLength(hours);
  if (day < 1440 && min >= day && min % day === 0) return `${min / day} j`;
  if (min < 60) return `${min} min`;
  return `${Math.floor(min / 60)} h${min % 60 ? ` ${String(min % 60).padStart(2, '0')}` : ''}`;
}

/**
 * Où en est un délai qui expire à `by` :
 * met / missed : fait à temps / en retard ; late : pas fait et dépassé ;
 * soon : pas fait, moins d'un quart du délai (et au moins 15 min ouvrées) restant ; pending : sinon.
 */
export function delayState(by, doneAt, now, windowMin, hours, days) {
  if (doneAt) return doneAt <= by ? 'met' : 'missed';
  if (now > by) return 'late';
  return workBetween(now, by, hours, days) <= Math.max(15, windowMin / 4) ? 'soon' : 'pending';
}
