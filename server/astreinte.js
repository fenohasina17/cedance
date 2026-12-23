// Astreinte : qui est de garde à un instant donné, d'après le tour (une semaine chacun, relève à jour
// et heure fixes) et les remplacements. Heure locale du serveur (variable TZ). Fonctions sans base de données.

const WEEK = 7 * 864e5;
const minuteOfDay = (d) => d.getHours() * 60 + d.getMinutes();
const mod = (a, n) => ((a % n) + n) % n;
const hm = (time) => time.split(':').map(Number);
export const DAY_NAMES = ['dimanche', 'lundi', 'mardi', 'mercredi', 'jeudi', 'vendredi', 'samedi'];

/** Heures de bureau : du début de la première plage à la fin de la dernière (la pause de midi compte), les jours travaillés. */
export const officeOf = (hours, days) => ({ from: hours[0][0], to: hours.at(-1)[1], days });
export const isOffice = (t, o) => o.days.includes(String(t.getDay())) && minuteOfDay(t) >= o.from && minuteOfDay(t) < o.to;

/** Minuit du dernier jour de bureau avant `t` : la veille, ou le vendredi un lundi. Sans jour de bureau : la veille. */
export function lastWorkday(t, days) {
  const d = new Date(t); d.setHours(0, 0, 0, 0);
  for (let i = 1; i <= 7; i++) {
    const x = new Date(d); x.setDate(d.getDate() - i);
    if (days.includes(String(x.getDay()))) return x;
  }
  d.setDate(d.getDate() - 1);
  return d;
}

const hText = (m) => `${Math.floor(m / 60)} h${m % 60 ? ` ${String(m % 60).padStart(2, '0')}` : ''}`;
/** « 08:00 » → « 8 h », « 07:30 » → « 7 h 30 » */
export const timeText = (time) => { const [h, m] = hm(time); return hText(h * 60 + m); };
/** « du lundi au vendredi, de 8 h à 17 h » */
export function officeLabel(o) {
  const week = [1, 2, 3, 4, 5, 6, 0].filter((d) => o.days.includes(String(d)));
  const all = [1, 2, 3, 4, 5, 6, 0], i = all.indexOf(week[0]);
  const run = week.length >= 3 && week.every((d, k) => all[i + k] === d);
  const days = week.length === 7 ? 'tous les jours'
    : run ? `du ${DAY_NAMES[week[0]]} au ${DAY_NAMES[week.at(-1)]}`
      : week.length === 1 ? `le ${DAY_NAMES[week[0]]}`
        : `${week.slice(0, -1).map((d) => DAY_NAMES[d]).join(', ')} et ${DAY_NAMES[week.at(-1)]}`;
  return `${days}, de ${hText(o.from)} à ${hText(o.to)}`;
}

/** Date locale « AAAA-MM-JJ » à l'heure de relève. */
export function at(ymd, time) {
  const [y, m, d] = ymd.split('-').map(Number), [h, mi] = hm(time);
  return new Date(y, m - 1, d, h, mi);
}
export const ymdOf = (d) => `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, '0')}-${String(d.getDate()).padStart(2, '0')}`;
const plusDays = (d, n, time) => { const [h, mi] = hm(time); return new Date(d.getFullYear(), d.getMonth(), d.getDate() + n, h, mi); };

/** Début de la garde en cours à l'instant t : la dernière relève (jour et heure de relève) avant ou à t. */
export function shiftStart(t, cfg) {
  const d = plusDays(t, -mod(t.getDay() - cfg.day, 7), cfg.time);
  return d > t ? plusDays(d, -7, cfg.time) : d;
}
const shiftIndex = (start, cfg) => Math.round((start - at(cfg.start, cfg.time)) / WEEK);
const rotationAt = (start, cfg) => cfg.users[mod(shiftIndex(start, cfg), cfg.users.length)];

/** `start` pour que `user` soit de garde pendant la garde en cours (les autres suivent, dans l'ordre). */
export function startFor(t, cfg, user) {
  const i = Math.max(0, cfg.users.indexOf(user));
  return ymdOf(plusDays(shiftStart(t, cfg), -7 * i, cfg.time));
}

/**
 * La personne de garde à l'instant t, ou null. Un remplacement passe avant le tour (le plus récent d'abord).
 * cfg : { users: [ids dans l'ordre], start, day (0 = dimanche), time: 'HH:MM' } ou null ; swaps : [{ id, user_id, from_at, to_at }].
 */
export function onCallAt(t, cfg, swaps = []) {
  const s = swaps.filter((x) => new Date(x.from_at) <= t && t < new Date(x.to_at)).sort((a, b) => b.id - a.id)[0];
  if (s) return { user_id: s.user_id, swap: s.id };
  if (!cfg?.users?.length) return null;
  return { user_id: rotationAt(shiftStart(t, cfg), cfg), swap: null };
}

/** Quand la personne de garde à l'instant t passe la main (null : pas de fin prévue). */
export function onCallUntil(t, cfg, swaps = []) {
  const cur = onCallAt(t, cfg, swaps);
  if (!cur) return null;
  let x = t;
  for (let i = 0; i < 60; i++) {
    const next = [];
    if (cfg?.users?.length) next.push(plusDays(shiftStart(x, cfg), 7, cfg.time));
    for (const s of swaps) for (const e of [new Date(s.from_at), new Date(s.to_at)]) if (e > x) next.push(e);
    if (!next.length) return null;
    x = new Date(Math.min(...next));
    if (onCallAt(x, cfg, swaps)?.user_id !== cur.user_id) return x;
  }
  return null;
}

/** Les `n` gardes du tour à partir de celle en cours, avec les remplacements qui les touchent. */
export function schedule(t, cfg, swaps = [], n = 8) {
  if (!cfg?.users?.length) return [];
  const out = [];
  for (let st = shiftStart(t, cfg), i = 0; i < n; i++) {
    const end = plusDays(st, 7, cfg.time);
    out.push({
      from: st.toISOString(), to: end.toISOString(), user_id: rotationAt(st, cfg),
      swaps: swaps.filter((s) => new Date(s.from_at) < end && new Date(s.to_at) > st).map((s) => s.id),
    });
    st = end;
  }
  return out;
}

/** Les personnes que le tour mettait de garde entre deux instants (celles qu'un remplacement soulage). */
export function rotationBetween(a, b, cfg) {
  if (!cfg?.users?.length) return [];
  const out = new Set();
  for (let st = shiftStart(a, cfg), i = 0; st < b && i < 60; st = plusDays(st, 7, cfg.time), i++) out.add(rotationAt(st, cfg));
  return [...out];
}

/** Remplacement « du … au … » (jours compris) : de la relève du premier jour à celle du lendemain du dernier. */
export const swapRange = (from, to, time) => ({ from_at: at(from, time), to_at: plusDays(at(to, time), 1, time) });
