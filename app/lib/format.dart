import 'package:intl/intl.dart';
import 'models.dart';

const statusLabels = {
  'todo': 'À faire',
  'doing': 'En cours',
  'blocked': 'Bloquée',
  'done': 'Terminée'
};
const prioLabels = {1: 'Basse', 2: 'Normale', 3: 'Haute', 4: 'Urgente'};
const helpLabels = {
  'open': 'En attente de réponse',
  'accepted': 'Aide en cours',
  'declined': 'Ne peut pas aider',
  'resolved': 'Close',
};
const weekDays = [
  (1, 'Lun'),
  (2, 'Mar'),
  (3, 'Mer'),
  (4, 'Jeu'),
  (5, 'Ven'),
  (6, 'Sam'),
  (0, 'Dim')
];

String dur(int m) {
  if (m <= 0) return '';
  final h = m ~/ 60, r = m % 60;
  if (h == 0) return '$r min';
  return r == 0 ? '$h h' : '$h h ${r.toString().padLeft(2, '0')}';
}

DateTime localDay(String ymd) => DateTime.parse('${ymd}T00:00:00');

int dayDiff(String ymd, String today) =>
    localDay(ymd).difference(localDay(today)).inHours ~/ 24;

String shortDate(String ymd) =>
    DateFormat('d MMM', 'fr_FR').format(localDay(ymd));
String longDate(String ymd) =>
    DateFormat('d MMMM y', 'fr_FR').format(localDay(ymd));
String ymd(DateTime d) => DateFormat('yyyy-MM-dd').format(d);

/// « le 5 de chaque mois » ; au-delà du 28, les mois plus courts prennent leur dernier jour.
String monthdayLabel(int n) =>
    'le ${n == 1 ? '1er' : n} de chaque mois${n > 28 ? ' (ou le dernier jour)' : ''}';

/// Après la création d'une tâche répétée : quand arrive la première.
String firstRunText(String next, String today) => next == today
    ? 'Tâche répétée créée : la première est pour aujourd’hui.'
    : 'Tâche répétée créée : la première arrivera le ${DateFormat('EEEE d MMMM', 'fr_FR').format(localDay(next))}.';

String when(String iso) {
  final d = DateTime.tryParse(iso)?.toLocal();
  return d == null ? '' : DateFormat("d MMM 'à' HH:mm", 'fr_FR').format(d);
}

String fileSize(int n) => n > 1048576
    ? '${(n / 1048576).toStringAsFixed(1).replaceAll('.', ',')} Mo'
    : '${(n / 1024).round().clamp(1, 1024)} Ko';

/// Texte d'échéance, et s'il faut l'afficher en rouge.
(String, bool)? dueText(String? due, String today, {bool done = false}) {
  if (due == null) return null;
  if (done) return (shortDate(due), false);
  final n = dayDiff(due, today);
  if (n < 0) return ('En retard de ${-n} j', true);
  if (n == 0) return ('Aujourd’hui', false);
  if (n == 1) return ('Demain', false);
  return (shortDate(due), false);
}

String plural(int n, String one, [String? many]) =>
    n > 1 ? (many ?? '${one}s') : one;

/// « il y a 12 min », « il y a 3 h », sinon la date.
String ago(String iso) {
  final d = DateTime.tryParse(iso)?.toLocal();
  if (d == null) return '';
  final m = DateTime.now().difference(d).inMinutes;
  if (m < 1) return 'à l’instant';
  if (m < 60) return 'il y a $m min';
  if (m < 24 * 60) return 'il y a ${m ~/ 60} h';
  return 'le ${when(iso)}';
}

/// Heure prévue, arrondie au quart d'heure suivant : « aujourd'hui vers 15 h 30 ».
String etaText(String iso) {
  final raw = DateTime.tryParse(iso)?.toLocal();
  if (raw == null) return '';
  const q = 15 * 60 * 1000;
  final d = DateTime.fromMillisecondsSinceEpoch(
      (raw.millisecondsSinceEpoch / q).ceil() * q);
  final now = DateTime.now();
  final days = DateTime(d.year, d.month, d.day)
          .difference(DateTime(now.year, now.month, now.day))
          .inHours ~/
      24;
  final day = switch (days) {
    0 => 'aujourd’hui',
    1 => 'demain',
    _ when days > 1 && days < 7 => DateFormat('EEEE', 'fr_FR').format(d),
    _ => 'le ${DateFormat('d MMM', 'fr_FR').format(d)}',
  };
  final h = d.minute == 0
      ? '${d.hour} h'
      : '${d.hour} h ${d.minute.toString().padLeft(2, '0')}';
  return '$day vers $h';
}

/// « 14 h », « demain 9 h 30 », « lundi 10 h » : une échéance précise (sans arrondi).
String deadline(String iso) {
  final d = DateTime.tryParse(iso)?.toLocal();
  if (d == null) return '';
  final now = DateTime.now();
  final days = DateTime(d.year, d.month, d.day)
          .difference(DateTime(now.year, now.month, now.day))
          .inHours ~/
      24;
  final h = d.minute == 0
      ? '${d.hour} h'
      : '${d.hour} h ${d.minute.toString().padLeft(2, '0')}';
  return switch (days) {
    0 => h,
    1 => 'demain $h',
    -1 => 'hier $h',
    _ when days > 1 && days < 7 =>
      '${DateFormat('EEEE', 'fr_FR').format(d)} $h',
    _ => 'le ${DateFormat('d MMM', 'fr_FR').format(d)} $h',
  };
}

/// « jusqu’à 17 h », « jusqu’à demain 8 h », « jusqu’à lundi 8 h », « jusqu’au 5 janv. 8 h ».
String untilText(String iso) {
  final d = deadline(iso);
  return d.startsWith('le ') ? 'jusqu’au ${d.substring(3)}' : 'jusqu’à $d';
}

/// Badge du délai qui compte maintenant : texte et ton (neutre, bientôt, dépassé, tenu).
(String, String) slaBadge(Sla s) {
  final by = deadline(s.currentBy);
  return switch (s.current) {
    'late' => ('Délai dépassé', 'late'),
    'soon' || 'pending' => (
        s.waitingTake ? 'À prendre avant $by' : 'À régler avant $by',
        s.current
      ),
    'met' => ('Réglée dans les délais', 'met'),
    _ => ('Réglée hors délai', 'missed'),
  };
}

const faces = ['😞', '😕', '😐', '🙂', '😄'];
const faceLabels = ['Très mauvais', 'Mauvais', 'Correct', 'Bien', 'Excellent'];
const urgencyLabels = {
  1: 'Peut attendre',
  2: 'Gêne le travail',
  3: 'Personne bloquée',
  4: 'Plusieurs bloqués'
};

/// Note sur 5 avec une décimale, à la française.
String rating(double v) => v.toStringAsFixed(1).replaceAll('.', ',');
