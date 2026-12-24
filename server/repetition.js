// Tâches répétées et rappels d'échéance : quel jour une tâche répétée revient, et quel jour rappeler une échéance.
import { lastWorkday } from './astreinte.js';

const midnight = (t) => { const d = new Date(t); d.setHours(0, 0, 0, 0); return d; };
const lastDay = (d) => new Date(d.getFullYear(), d.getMonth() + 1, 0).getDate();

/**
 * La tâche répétée revient-elle ce jour-là ? Chaque semaine, les jours choisis (« 135 » : lundi, mercredi, vendredi),
 * ou chaque mois, le jour choisi : le 31 devient le dernier jour d'un mois plus court.
 */
export function repeatsOn(r, t) {
  const d = midnight(t);
  if (r.monthday) return d.getDate() === Math.min(r.monthday, lastDay(d));
  return String(r.days || '').includes(String(d.getDay()));
}

/** Le prochain jour où la tâche revient, ce jour compris ; null si elle ne revient jamais. */
export function nextRun(r, from = new Date()) {
  const d = midnight(from);
  for (let i = 0; i < 62; i++) {
    if (repeatsOn(r, d)) return d;
    d.setDate(d.getDate() + 1);
  }
  return null;
}

/** Le jour du rappel d'une échéance « AAAA-MM-JJ » : la veille, ou le dernier jour de bureau avant (le vendredi pour un lundi). */
export const remindOn = (due, days) => lastWorkday(new Date(`${due}T00:00:00`), days);

/** « demain », sinon le jour de l'échéance : « lundi ». */
export function dueWord(due, t) {
  const d = new Date(`${due}T00:00:00`), next = midnight(t);
  next.setDate(next.getDate() + 1);
  return d.getTime() === next.getTime() ? 'demain' : d.toLocaleDateString('fr-FR', { weekday: 'long' });
}
