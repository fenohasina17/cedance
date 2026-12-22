import 'format.dart';
import 'models.dart';

/// Résultat de l'analyse d'une saisie rapide, par exemple :
/// « Vérifier le switch demain 2h !haute #Alasora @Rado ».
class QuickTask {
  String title = '';
  int? priority, minutes, projectId, assigneeId;
  String? due;
  final List<String> chips = [];
  final List<String> warnings = [];
}

const _prio = {
  'urgent': 4, 'urgente': 4, 'u': 4,
  'haute': 3, 'haut': 3, 'h': 3,
  'normale': 2, 'normal': 2, 'n': 2,
  'basse': 1, 'bas': 1, 'b': 1,
};
const _days = {'lundi': 1, 'mardi': 2, 'mercredi': 3, 'jeudi': 4, 'vendredi': 5, 'samedi': 6, 'dimanche': 7};

String fold(String s) => s
    .toLowerCase()
    .replaceAll(RegExp('[àâä]'), 'a')
    .replaceAll(RegExp('[éèêë]'), 'e')
    .replaceAll(RegExp('[îï]'), 'i')
    .replaceAll(RegExp('[ôö]'), 'o')
    .replaceAll(RegExp('[ùûü]'), 'u')
    .replaceAll('ç', 'c')
    .replaceAll('’', "'");

QuickTask parseQuick(String input, {required DateTime today, List<Project> projects = const [], List<User> users = const [], bool canAssign = false}) {
  final q = QuickTask();
  final words = <String>[];
  final day = DateTime(today.year, today.month, today.day);
  void setDue(DateTime d, String label) {
    q.due = ymd(d);
    q.chips.add(label);
  }

  final tokens = input.trim().split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();
  for (var i = 0; i < tokens.length; i++) {
    final raw = tokens[i];
    final w = fold(raw);

    // Priorité : !haute, !u…
    if (w.startsWith('!') && _prio.containsKey(w.substring(1))) {
      q.priority = _prio[w.substring(1)];
      q.chips.add('Priorité ${prioLabels[q.priority]!.toLowerCase()}');
      continue;
    }
    // Durée : 2h, 2h30, 1,5h, 45min, 45m, 1j
    final dm = RegExp(r'^(\d+(?:[.,]\d+)?)(h|min|m|j)(\d{1,2})?$').firstMatch(w);
    if (dm != null) {
      final n = double.parse(dm.group(1)!.replaceAll(',', '.'));
      final unit = dm.group(2)!;
      var m = (n * (unit == 'h' ? 60 : unit == 'j' ? 480 : 1)).round();
      if (unit == 'h' && dm.group(3) != null) m += int.parse(dm.group(3)!);
      if (m > 0) {
        q.minutes = m;
        q.chips.add(dur(m));
        continue;
      }
    }
    // Dates
    if (w == 'demain') {
      setDue(day.add(const Duration(days: 1)), 'Demain');
      continue;
    }
    if (w == "aujourd'hui" || w == 'auj') {
      setDue(day, 'Aujourd’hui');
      continue;
    }
    if (w == 'apres-demain') {
      setDue(day.add(const Duration(days: 2)), 'Après-demain');
      continue;
    }
    if (_days.containsKey(w)) {
      var diff = (_days[w]! - day.weekday) % 7;
      if (diff == 0) diff = 7;
      final d = day.add(Duration(days: diff));
      setDue(d, '${raw[0].toUpperCase()}${raw.substring(1).toLowerCase()} ${shortDate(ymd(d))}');
      continue;
    }
    final dd = RegExp(r'^(\d{1,2})/(\d{1,2})(?:/(\d{2,4}))?$').firstMatch(w);
    if (dd != null) {
      final dNum = int.parse(dd.group(1)!), mNum = int.parse(dd.group(2)!);
      var y = dd.group(3) == null ? day.year : int.parse(dd.group(3)!);
      if (y < 100) y += 2000;
      final d = DateTime(y, mNum, dNum);
      if (d.day == dNum && d.month == mNum) {
        final when = dd.group(3) == null && d.isBefore(day) ? DateTime(y + 1, mNum, dNum) : d;
        setDue(when, shortDate(ymd(when)));
        continue;
      }
    }
    // Projet : #nom — le début du nom, ou le début de l'un de ses mots (#alasora → « Câblage Alasora »)
    if (w.startsWith('#') && w.length > 1) {
      final key = w.substring(1);
      final open = projects.where((p) => !p.archived).toList();
      final p = open.where((p) => fold(p.name).replaceAll(' ', '').startsWith(key)).firstOrNull ??
          open.where((p) => fold(p.name).split(RegExp(r'[\s\-_/]+')).any((m) => m.startsWith(key))).firstOrNull;
      if (p != null) {
        q.projectId = p.id;
        q.chips.add('Projet ${p.name}');
      } else {
        q.warnings.add('Aucun projet ne correspond à « ${raw.substring(1)} ».');
      }
      continue;
    }
    // Membre : @prénom
    if (w.startsWith('@') && w.length > 1) {
      final key = w.substring(1);
      final u = users.where((u) => u.active && fold(u.name).replaceAll(' ', '').startsWith(key)).firstOrNull;
      if (u == null) {
        q.warnings.add('Aucun membre ne s’appelle « ${raw.substring(1)} ».');
      } else if (!canAssign) {
        q.warnings.add('Seul le responsable peut assigner une tâche à ${u.first}.');
      } else {
        q.assigneeId = u.id;
        q.chips.add('Pour ${u.first}');
      }
      continue;
    }
    words.add(raw);
  }
  q.title = words.join(' ');
  return q;
}
