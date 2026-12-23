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
