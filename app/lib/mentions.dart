import 'package:material_ui/material_ui.dart';

import 'models.dart';
import 'widgets.dart';

// Mentions @Prénom dans la discussion, avec la même règle que le serveur (server/mentions.js) :
// « @Lova » vise le prénom, « @Lova Andria » le nom complet, qui l'emporte ; ni majuscules ni accents
// ne comptent, et un @ collé à un mot (une adresse e-mail) n'est pas une mention.

const _plain = {
  'à': 'a', 'á': 'a', 'â': 'a', 'ã': 'a', 'ä': 'a', 'å': 'a', 'ç': 'c', //
  'è': 'e', 'é': 'e', 'ê': 'e', 'ë': 'e', 'ì': 'i', 'í': 'i', 'î': 'i',
  'ï': 'i', 'ñ': 'n', //
  'ò': 'o', 'ó': 'o', 'ô': 'o', 'õ': 'o', 'ö': 'o', 'ù': 'u', 'ú': 'u',
  'û': 'u', 'ü': 'u', 'ý': 'y', 'ÿ': 'y',
};

/// Sans majuscules ni accents, lettre pour lettre : les positions restent celles du texte d'origine.
String foldName(String s) => s.split('').map((c) {
      final l = c.toLowerCase();
      final p = _plain[l] ?? (l.length == 1 ? l : c);
      return RegExp(r'\s').hasMatch(p) ? ' ' : p;
    }).join();

final _at = RegExp(r'(?:^|[^\p{L}\p{N}_.@])@', unicode: true);
final _word = RegExp(r'^[\p{L}\p{N}_]', unicode: true);

String _full(User u) => foldName(u.name).trim().replaceAll(RegExp(r' +'), ' ');
String _first(User u) => _full(u).split(' ').first;

/// Les mentions du texte : où elles sont, et qui elles visent.
List<({int start, int end, List<User> users})> mentionsIn(
    String body, List<User> users) {
  final b = foldName(body);
  final out = <({int start, int end, List<User> users})>[];
  for (final m in _at.allMatches(b)) {
    final rest = b.substring(m.end);
    bool ends(String name) =>
        name.isNotEmpty &&
        rest.startsWith(name) &&
        !_word.hasMatch(rest.substring(name.length));
    final full = users.where((u) => ends(_full(u))).toList();
    final hit =
        full.isNotEmpty ? full : users.where((u) => ends(_first(u))).toList();
    if (hit.isEmpty) continue;
    final len =
        full.isNotEmpty ? _full(hit.first).length : _first(hit.first).length;
    out.add((start: m.end - 1, end: m.end + len, users: hit));
  }
  return out;
}

/// « Lova recevra une alerte. » : la réponse du serveur après un message qui mentionne quelqu'un.
String mentionedText(List named) {
  final n = [for (final x in named) '${(x as Map)['name']}'.split(' ').first];
  final who = n.length == 1
      ? n.first
      : '${n.sublist(0, n.length - 1).join(', ')} et ${n.last}';
  return '$who ${n.length == 1 ? 'recevra' : 'recevront'} une alerte.';
}

/// Le message, avec les mentions en couleur ; celles qui vous visent ressortent davantage.
class MentionText extends StatelessWidget {
  const MentionText(this.body, {super.key});
  final String body;

  @override
  Widget build(BuildContext context) {
    final s = Store.of(context);
    final cs = Theme.of(context).colorScheme;
    final spans = <InlineSpan>[];
    var i = 0;
    for (final m in mentionsIn(body, s.activeUsers)) {
      if (m.start > i) spans.add(TextSpan(text: body.substring(i, m.start)));
      final me = m.users.any((u) => u.id == s.me.id);
      spans.add(TextSpan(
        text: body.substring(m.start, m.end),
        style: TextStyle(
          color: cs.primary,
          fontWeight: FontWeight.w700,
          backgroundColor: me ? cs.primaryContainer : null,
        ),
      ));
      i = m.end;
    }
    if (i < body.length) spans.add(TextSpan(text: body.substring(i)));
    return SelectableText.rich(TextSpan(children: spans));
  }
}

/// Le @ en cours de saisie juste avant le curseur, et les lettres tapées après lui.
({int at, String query})? _typing(TextEditingValue v, List<User> users) {
  final sel = v.selection;
  if (!sel.isValid || !sel.isCollapsed) return null;
  final before = v.text.substring(0, sel.baseOffset);
  final m = RegExp(
          r'(?:^|[^\p{L}\p{N}_.@])@([\p{L}\p{N}_\-]*)(?: ([\p{L}\p{N}_\-]*))?$',
          unicode: true)
      .firstMatch(before);
  if (m == null) return null;
  final first = foldName(m.group(1)!), last = m.group(2);
  final at = before.length -
      m.group(1)!.length -
      (last == null ? 0 : last.length + 1) -
      1;
  // Une espace termine la mention, sauf après un prénom que deux membres portent : il faut alors le nom.
  if (last == null) return (at: at, query: first);
  if (users.where((u) => _first(u) == first).length < 2) return null;
  return (at: at, query: '$first ${foldName(last)}');
}

/// Les membres que l'on peut mentionner pour ce début de nom.
List<User> mentionChoices(String query, List<User> users, int meId) => users
    .where((u) => u.id != meId)
    .where((u) => query.contains(' ')
        ? _full(u).startsWith(query)
        : _full(u).split(' ').any((w) => w.startsWith(query)))
    .take(6)
    .toList();

/// Ajoute « @ » au curseur, avec une espace devant s'il le faut, pour ouvrir les suggestions.
void insertAt(TextEditingController c) {
  final v = c.value;
  final sel = v.selection.isValid
      ? v.selection
      : TextSelection.collapsed(offset: v.text.length);
  final before = v.text.substring(0, sel.start),
      after = v.text.substring(sel.end);
  final pad = before.isEmpty || RegExp(r'\s$').hasMatch(before) ? '' : ' ';
  c.value = TextEditingValue(
      text: '$before$pad@$after',
      selection:
          TextSelection.collapsed(offset: before.length + pad.length + 1));
}

/// Au-dessus du champ de message : les membres qui correspondent au @ en cours de saisie.
class MentionSuggestions extends StatelessWidget {
  const MentionSuggestions({super.key, required this.controller, this.focus});
  final TextEditingController controller;
  final FocusNode? focus;

  @override
  Widget build(BuildContext context) {
    final s = Store.of(context);
    return ValueListenableBuilder<TextEditingValue>(
      valueListenable: controller,
      builder: (context, v, _) {
        final users = s.activeUsers;
        final q = _typing(v, users);
        final choices = q == null
            ? const <User>[]
            : mentionChoices(q.query, users, s.me.id);
        if (q == null || choices.isEmpty) return const SizedBox.shrink();
        return Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Wrap(spacing: 8, runSpacing: 8, children: [
            for (final u in choices)
              ActionChip(
                avatar: Avatar(u, size: 22),
                label: Text(u.name),
                tooltip: 'Mentionner ${u.name}',
                onPressed: () {
                  // Le prénom suffit s'il est unique, sinon le nom complet.
                  final label =
                      users.where((x) => _first(x) == _first(u)).length > 1
                          ? u.name
                          : u.first;
                  final cur = v.selection.baseOffset;
                  final text =
                      '${v.text.substring(0, q.at)}@$label ${v.text.substring(cur)}';
                  controller.value = TextEditingValue(
                      text: text,
                      selection: TextSelection.collapsed(
                          offset: q.at + label.length + 2));
                  focus?.requestFocus();
                },
              ),
          ]),
        );
      },
    );
  }
}
