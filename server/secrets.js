// Garde-fou : repère ce qui ressemble à un mot de passe, une clé ou un jeton dans un texte ou un fichier.
// Pas de base de données. On vise juste : un libellé (« mot de passe : », « mdp = », « clé wifi : »…) suivi
// d'une valeur qui a l'air d'un secret, les formats de clés connus et les adresses avec identifiants.

export const SECRET_LABELS = {
  password: 'un mot de passe',
  wifi: 'une clé Wi-Fi',
  pin: 'un code secret',
  key: 'une clé secrète',
  token: 'un jeton d’accès',
  private: 'une clé privée',
  url: 'un mot de passe dans une adresse',
  vault: 'une base de mots de passe',
  list: 'une liste de mots de passe',
};
export const MASK = '••••••';

// Mots de passe si courants qu'ils sont un secret même sans chiffre (« mot de passe : admin »).
const COMMON = new Set(['admin', 'root', 'password', 'motdepasse', 'azerty', 'azertyuiop', 'qwerty', 'letmein', 'changeme',
  'welcome', 'bienvenue', 'toor', 'guest', 'user', 'secret', 'default', 'administrateur', 'administrator', 'bonjour', 'soleil']);
const MASKED = /^[*•·∙●x#._-]+$/i;

/** La valeur après « mot de passe : » a-t-elle l'air d'un mot de passe ? « oublié », « expiré », « 12/03 », non. */
function passwordLike(v) {
  if (v.length < 4 || v.length > 128 || MASKED.test(v) || /^[<[{(]/.test(v)) return false;
  if (/^(https?:\/\/|www\.)/i.test(v) || /^[^\s@]+@[^\s@]+\.[a-z]{2,}$/i.test(v)) return false;
  if (/^\d{1,2}[/.-]\d{1,2}([/.-]\d{2,4})?$/.test(v) || /^\d{1,2}[:h]\d{2}$/i.test(v)) return false; // une date, une heure
  if (COMMON.has(v.toLowerCase())) return true;
  const digit = /\d/.test(v), sym = /[^\p{L}\d]/u.test(v);
  if (digit || sym) return !/^[\p{L}]+[.,;:!?]$/u.test(v);
  // Que des lettres : un secret seulement si majuscules et minuscules se mêlent (« MonChatGris »).
  return /\p{Lu}/u.test(v.slice(1)) && /\p{Ll}/u.test(v) && !/[à-ÿ]/i.test(v);
}
const tokenLike = (v) => v.length >= 12 && /[A-Za-z]/.test(v) && /\d/.test(v) && !MASKED.test(v) && !/^https?:/i.test(v);
const pinLike = (v) => /^\d{4,12}$/.test(v) || passwordLike(v);

// Après le libellé : quelques mots (« du compte admin », « wifi magasin 2 »), puis « : », « = », « est »…
const QUAL = String.raw`(?:[ \t]+[^\s:=,.;!?«»"]{1,30}){0,6}?`;
const SEP = String.raw`(?:[ \t]*(?::|=|->|→|\best\b[ \t]*:?|c['’]est|\bis\b)[ \t]*|[ \t]+(?=[«"'\x60]))`;
const VALUE = String.raw`(?:«[ \t]*([^»\n]{1,80}?)[ \t]*»|"([^"\n]{1,80})"|'([^'\n]{1,80})'|\x60([^\x60\n]{1,80})\x60|(\S{1,128}))`;
const B = String.raw`(?<![\p{L}\d_])`, E = String.raw`(?![\p{L}\d_])`;
const LABELLED = [
  ['wifi', String.raw`(?:cl[ée]s?[ \t]+(?:wi-?fi|wpa[23]?|wep|r[ée]seau|de[ \t]+s[ée]curit[ée])|code[ \t]+wi-?fi|wi-?fi[ \t]+(?:key|password|pass|code))`, passwordLike],
  ['password', String.raw`(?:mots?[ \t]+de[ \t]+passe|mdp|passwords?|passwd|passwort|pwd|pass|passphrase)`, passwordLike],
  ['pin', String.raw`(?:code[ \t]+(?:pin|puk|d['’]acc[eè]s|secret|de[ \t]+d[ée]verrouillage|(?:de[ \t]+l['’])?alarme|porte|du[ \t]+coffre)|pin|puk|digicode)`, pinLike],
  ['key', String.raw`(?:api[ \t_-]?key|apikey|api[ \t_-]?secret|client[ \t_-]?secret|secret[ \t_-]?key|access[ \t_-]?key|private[ \t_-]?key|auth[ \t_-]?token|access[ \t_-]?token|token|jeton(?:[ \t]+d['’]acc[eè]s)?|cl[ée][ \t]+(?:api|d['’]api|secr[eè]te|priv[ée]e)|secret)`, tokenLike],
].map(([kind, label, ok]) => ({ kind, ok, re: new RegExp(`${B}${label}${E}${QUAL}${SEP}${VALUE}`, 'giud') }));

// Formats reconnaissables sans libellé : on masque tout le motif, ou seulement le groupe 1.
const FORMATS = [
  ['private', /-----BEGIN (?:[A-Z0-9]+ )*PRIVATE KEY(?: BLOCK)?-----[\s\S]*?(?:-----END (?:[A-Z0-9]+ )*PRIVATE KEY(?: BLOCK)?-----|$)/gd],
  ['token', /\b(?:AKIA|ASIA)[0-9A-Z]{16}\b/gd],
  ['token', /\b(?:gh[pousr]_[A-Za-z0-9]{36,}|github_pat_[A-Za-z0-9_]{50,})\b/gd],
  ['token', /\bxox[abprs]-[A-Za-z0-9-]{10,}\b/gd],
  ['token', /\bAIza[0-9A-Za-z_-]{35}\b/gd],
  ['token', /\b[sr]k_live_[0-9A-Za-z]{16,}\b/gd],
  ['token', /\bsk-(?:ant-|proj-)?[A-Za-z0-9_-]{24,}\b/gd],
  ['token', /\beyJ[A-Za-z0-9_-]{8,}\.eyJ[A-Za-z0-9_-]{8,}\.[A-Za-z0-9_-]{8,}/gd],
  ['token', /\bbearer[ \t]+([A-Za-z0-9._~+/-]{16,}=*)/gid],
  ['url', /\b[a-z][a-z0-9+.-]{1,15}:\/\/[^\s/:@]+:([^\s/@]+)@[^\s]+/gid],
  ['password', /\b(?:mysql|mysqldump|mariadb)\b[^\n]*?[ \t]-p([^\s-]\S{2,})/gd],
  ['password', /\bsshpass[ \t]+-p[ \t]*(\S{3,})/gd],
];

/** Les secrets trouvés : [{ kind, start, end }], la partie à masquer, dans l'ordre et sans chevauchement. */
export function findSecrets(text) {
  if (typeof text !== 'string' || !text) return [];
  const hits = [];
  for (const { kind, ok, re } of LABELLED) {
    for (const m of text.matchAll(re)) {
      const i = [1, 2, 3, 4, 5].find((k) => m[k] !== undefined);
      let v = m[i];
      if (i === 5) v = v.replace(/[.,;)»"'’]+$/u, '');
      if (!v || !ok(v)) continue;
      const start = m.indices[i][0];
      hits.push({ kind, start, end: start + v.length });
    }
  }
  for (const [kind, re] of FORMATS) {
    for (const m of text.matchAll(re)) {
      const [start, end] = m[1] === undefined ? m.indices[0] : m.indices[1];
      if (MASKED.test(text.slice(start, end))) continue;
      hits.push({ kind, start, end });
    }
  }
  hits.sort((a, b) => a.start - b.start || b.end - a.end);
  const out = [];
  for (const h of hits) if (!out.length || h.start >= out.at(-1).end) out.push(h);
  return out;
}

/** Le texte avec chaque secret remplacé par ••••••. */
export function maskSecrets(text, hits = findSecrets(text)) {
  let out = '', at = 0;
  for (const h of hits) { out += text.slice(at, h.start) + MASK; at = h.end; }
  return out + text.slice(at);
}

/** Un extrait masqué autour du premier secret, sur une ligne : ce que l'auteur verra dans l'avertissement. */
export function secretPreview(text, hits = findSecrets(text)) {
  if (!hits.length) return '';
  const masked = maskSecrets(text, hits), at = hits[0].start;
  // Environ 40 caractères de chaque côté, coupés entre deux mots.
  let a = Math.max(0, at - 40), b = Math.min(masked.length, at + MASK.length + 40);
  if (a > 0) { const sp = masked.slice(a, at).search(/\s/); a = sp < 0 ? a : a + sp + 1; }
  if (b < masked.length) { const sp = masked.slice(at + MASK.length, b).search(/\s\S*$/); b = sp < 0 ? b : at + MASK.length + sp; }
  const part = masked.slice(a, b).replace(/\s+/g, ' ').trim();
  return `${a > 0 ? '…' : ''}${a > 0 ? part.replace(/^[^\p{L}\d•]+/u, '') : part}${b < masked.length ? '…' : ''}`;
}

// Fichiers : bases de mots de passe et clés privées d'après le nom ; listes et fichiers texte d'après le contenu.
const VAULT = /\.(kdbx|kdb|1pif|psafe3|opvault|agilekeychain|bitwarden)$/i;
const PRIVATE = /(^|[\\/])(id_(rsa|dsa|ecdsa|ed25519)|[^\\/]*\.(pem|key|ppk|pfx|p12|jks|keystore))$/i;
const LIST = /^(?:(?:liste|fichier|tableau)[ _-]+(?:des?|du)[ _-]+)?(?:mots?[ _-]*de[ _-]*passe|mdp|passwords?|identifiants|credentials|secrets|codes?[ _-]+(?:wi-?fi|d.acc[eè]s))(?![\p{L}])|^\.env(\.|$)|^credentials\.(json|csv|txt)$/iu;
const TEXT = /\.(txt|csv|log|ini|conf|cfg|config|env|json|xml|ya?ml|toml|properties|ps1|psm1|sh|bash|bat|cmd|sql|md|rdp|ovpn|reg|vbs|py|js|php)$/i;
export const textLike = (name) => TEXT.test(name) || !/\.[^.]+$/.test(name);

/** Le fichier semble-t-il contenir des secrets ? { kind, preview } ou null. `content` : le contenu d'un fichier texte. */
export function secretFile(name, content) {
  if (VAULT.test(name)) return { kind: 'vault', preview: '' };
  if (PRIVATE.test(name) && !/\.pub$/i.test(name)) return { kind: 'private', preview: '' };
  if (content != null) {
    const s = Buffer.isBuffer(content) ? content.toString('utf8') : String(content);
    const hits = findSecrets(s);
    if (hits.length) return { kind: hits[0].kind, preview: secretPreview(s, hits), count: hits.length };
  }
  if (LIST.test(name.replace(/\.[^.]+$/, '').trim()) || LIST.test(name)) return { kind: 'list', preview: '' };
  return null;
}
