import 'package:material_ui/material_ui.dart';

import 'models.dart';
import 'quick_add.dart' show fold;
import 'theme.dart';
import 'widgets.dart';

// Étiquettes (Réseau, ERP…) et « bloquée par… » : regrouper les tâches, et dire laquelle en attend une autre.

/// Proposées tant que l'équipe n'en a pas encore utilisé d'autres.
const defaultLabels = ['Réseau', 'ERP', 'Support', 'Matériel', 'Sécurité'];

/// Les étiquettes à proposer : celles de la tâche, celles déjà utilisées, puis les habituelles, sans doublon.
List<String> labelChoices(List<String> used, List<String> current) {
  final seen = <String>{}, out = <String>[];
  for (final l in [...current, ...used, ...defaultLabels]) {
    if (seen.add(fold(l))) out.add(l);
  }
  return out;
}

/// « Cette tâche attend encore « Commander le switch ». » : la réponse quand on commence une tâche qui attend.
String waitingText(List waiting) {
  final n = [for (final w in waiting) '« ${(w as Map)['title']} »'];
  final list = n.length == 1
      ? n.first
      : '${n.sublist(0, n.length - 1).join(', ')} et ${n.last}';
  return 'Cette tâche attend encore $list.';
}

/// Une étiquette sur une carte ou une fiche.
class LabelTag extends StatelessWidget {
  const LabelTag(this.label, {super.key});
  final String label;
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      // À plat : un aplat prune clair plutôt qu'un contour.
      decoration: BoxDecoration(color: cs.accentSoft, borderRadius: BorderRadius.circular(20)),
      child: Text(
        '#$label',
        style: TextStyle(
            fontSize: 12, fontWeight: FontWeight.w600, color: cs.primary),
      ),
    );
  }
}

/// Choisir les étiquettes : les connues en puces, et un champ pour en créer une.
class LabelPicker extends StatefulWidget {
  const LabelPicker({super.key, required this.value, required this.onChanged});
  final List<String> value;
  final ValueChanged<List<String>> onChanged;
  @override
  State<LabelPicker> createState() => _LabelPickerState();
}

class _LabelPickerState extends State<LabelPicker> {
  final _new = TextEditingController();

  @override
  void dispose() {
    _new.dispose();
    super.dispose();
  }

  bool _has(String l) => widget.value.any((x) => fold(x) == fold(l));

  void _toggle(String l) => widget.onChanged(
        _has(l)
            ? [
                for (final x in widget.value)
                  if (fold(x) != fold(l)) x
              ]
            : [...widget.value, l],
      );

  void _add(List<String> choices) {
    final l = _new.text
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim()
        .replaceFirst(RegExp(r'^#+\s*'), '');
    _new.clear();
    if (l.isEmpty || _has(l)) return;
    // Même orthographe que l'étiquette existante : « réseau » devient « Réseau ».
    widget.onChanged([
      ...widget.value,
      choices.firstWhere((c) => fold(c) == fold(l), orElse: () => l)
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final choices = labelChoices(Store.of(context).boot!.labels, widget.value);
    final full = widget.value.length >= 6;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Wrap(spacing: 6, runSpacing: 6, children: [
        for (final l in choices)
          FilterChip(
            label: Text(l),
            selected: _has(l),
            onSelected: full && !_has(l) ? null : (_) => _toggle(l),
          ),
      ]),
      const SizedBox(height: 8),
      TextField(
        controller: _new,
        enabled: !full,
        maxLength: 30,
        textInputAction: TextInputAction.done,
        decoration: InputDecoration(
          labelText: 'Nouvelle étiquette',
          helperText: full ? '6 étiquettes au plus par tâche.' : null,
          suffixIcon: IconButton(
            tooltip: 'Ajouter l’étiquette',
            icon: const Icon(Icons.add),
            onPressed: full ? null : () => _add(choices),
          ),
        ),
        onSubmitted: (_) => _add(choices),
      ),
    ]);
  }
}

/// Fenêtre « Étiquettes » de la fiche d'une tâche. Renvoie la nouvelle liste, ou null si on annule.
Future<List<String>?> editLabels(BuildContext context, List<String> current) {
  var value = [...current];
  return showDialog<List<String>>(
    context: context,
    builder: (c) => StatefulBuilder(
      builder: (c, set) => AlertDialog(
        title: const Text('Étiquettes'),
        content: SizedBox(
          width: 420,
          child: SingleChildScrollView(
              child: LabelPicker(
                  value: value, onChanged: (v) => set(() => value = v))),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(c), child: const Text('Annuler')),
          FilledButton(
              onPressed: () => Navigator.pop(c, value),
              child: const Text('Enregistrer')),
        ],
      ),
    ),
  );
}

/// Choisir la tâche qu'une tâche attend, parmi celles pas encore terminées.
Future<Task?> pickBlocker(BuildContext context, Task t, Set<int> already) {
  final s = Store.read(context);
  final open = s.boot!.tasks
      .where((x) => !x.isDone && x.id != t.id && !already.contains(x.id))
      .toList();
  var q = '';
  return showDialog<Task>(
    context: context,
    builder: (c) => StatefulBuilder(builder: (c, set) {
      final cs = Theme.of(c).colorScheme;
      final found = open
          .where((x) =>
              q.isEmpty ||
              fold('${x.title} ${x.labels.join(' ')}').contains(fold(q)))
          .take(30)
          .toList();
      return AlertDialog(
        title: const Text('Attendre une tâche'),
        content: SizedBox(
          width: 480,
          height: 420,
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text(
                '« ${t.title} » ne pourra avancer qu’une fois cette tâche terminée.',
                style: TextStyle(color: cs.onSurfaceVariant)),
            const SizedBox(height: 10),
            TextField(
              autofocus: true,
              decoration: const InputDecoration(
                  prefixIcon: Icon(Icons.search),
                  hintText: 'Rechercher une tâche'),
              onChanged: (v) => set(() => q = v),
            ),
            const SizedBox(height: 8),
            Expanded(
              child: found.isEmpty
                  ? const EmptyBox('Aucune tâche en cours ne correspond.')
                  : ListView(children: [
                      for (final x in found)
                        ListTile(
                          leading: Container(
                            width: 10,
                            height: 10,
                            decoration: BoxDecoration(
                                color: prioColor(x.priority),
                                shape: BoxShape.circle),
                          ),
                          title: Text(x.title),
                          subtitle: Text(s.user(x.assigneeId).name),
                          onTap: () => Navigator.pop(c, x),
                        ),
                    ]),
            ),
          ]),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(c), child: const Text('Annuler'))
        ],
      );
    }),
  );
}
