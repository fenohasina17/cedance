// Mentions @Prénom dans la discussion d'une tâche.
//
// « @Lova » vise le membre dont le prénom est Lova ; « @Lova Andria », celui dont c'est le nom complet.
// Le nom complet l'emporte : « @Hery Rabe » ne vise pas aussi Hery Rakoto. Un prénom porté par deux
// membres les vise tous les deux : mieux vaut une alerte de trop qu'une alerte manquée.
// Ni les majuscules ni les accents ne comptent. Un @ collé à un mot (une adresse e-mail) n'est pas une mention.

const fold = (v) => String(v ?? '').normalize('NFD').replace(/\p{Diacritic}/gu, '').toLowerCase().replace(/\s+/g, ' ');
const AT = /(?:^|[^\p{L}\p{N}_.@])@/gu;
const WORD = /^[\p{L}\p{N}_]/u;

/** Les membres mentionnés dans le texte, sans doublon, dans l'ordre de la liste donnée. */
export function findMentions(body, users) {
  const b = fold(body);
  const people = users.map((u) => {
    const full = fold(u.name).trim();
    return { id: u.id, full, first: full.split(' ')[0] };
  }).filter((p) => p.first);
  const found = new Set();
  for (const m of b.matchAll(AT)) {
    const rest = b.slice(m.index + m[0].length);
    const names = (key) => people.filter((p) => rest.startsWith(p[key]) && !WORD.test(rest.slice(p[key].length)));
    const full = names('full');
    for (const p of full.length ? full : names('first')) found.add(p.id);
  }
  return users.filter((u) => found.has(u.id));
}
