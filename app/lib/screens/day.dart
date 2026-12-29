import 'package:material_ui/material_ui.dart';
import 'package:intl/intl.dart';

import '../format.dart';
import '../models.dart';
import '../quick_add.dart';
import '../store.dart';
import '../theme.dart';
import '../widgets.dart';
import 'astreinte.dart';
import 'forms.dart';

class DayView extends StatefulWidget {
  const DayView({super.key});
  @override
  State<DayView> createState() => _DayViewState();
}

class _DayViewState extends State<DayView> {
  String _filter = 'all'; // all, late, help

  @override
  Widget build(BuildContext context) {
    final s = Store.of(context);
    final b = s.boot!;
    final now = DateTime.now();
    final (:today, :next, :doneToday) = myDay(s, now);
    final open = [...today, ...next];
    bool late(Task t) => t.due != null && dayDiff(t.due!, b.today) < 0;
    final asks = b.help.where((h) => h.toId == s.me.id && h.isLive).toList();
    final load = today.fold<int>(0, (n, t) => n + t.left);
    final lateCount = open.where(late).length;
    final helpCount = open.where((t) => t.help > 0).length;

    List<Task> pick(List<Task> l) => switch (_filter) {
          'late' => l.where(late).toList(),
          'help' => l.where((t) => t.help > 0).toList(),
          _ => l,
        };

    Widget chip(String key, String label, int n) => ChoiceChip(
          label: Text(n > 0 || key == 'all' ? '$label $n' : label),
          selected: _filter == key,
          onSelected: (_) => setState(() => _filter = _filter == key && key != 'all' ? 'all' : key),
        );

    final cs = Theme.of(context).colorScheme;
    final header = Row(children: [
      Expanded(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(_capitalize(DateFormat('EEEE d MMMM', 'fr_FR').format(now)),
              style: TextStyle(color: cs.onSurfaceVariant)),
          Text('${now.hour < 18 ? 'Bonjour' : 'Bonsoir'} ${s.me.first}',
              style: Theme.of(context).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w700)),
        ]),
      ),
      LoadRing(minutes: load),
    ]);

    final children = <Widget>[
      header,
      // La personne de garde le voit d'abord.
      if (b.oncall case final c? when c.userId == s.me.id) ...[const SizedBox(height: 12), OnCallBanner(c)],
      const SizedBox(height: 16),
      const QuickAddField(),
      const SizedBox(height: 12),
      // Une seule ligne, qui défile sur un petit écran.
      SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(spacing: 8, children: [
          chip('all', 'Aujourd’hui', pick(today).length),
          chip('late', 'En retard', lateCount),
          chip('help', 'Aide demandée', helpCount),
        ]),
      ),
      const SizedBox(height: 20),
      if (asks.isNotEmpty)
        Section(
          'On vous demande de l’aide',
          child: Column(children: [for (final h in asks) _AskCard(h)]),
        ),
      Section(
        _filter == 'all' ? 'À traiter aujourd’hui' : (_filter == 'late' ? 'En retard' : 'Aide demandée'),
        child: pick(today).isEmpty
            ? EmptyBox(
                _filter == 'all' ? 'Rien de prévu pour aujourd’hui. Ajoutez une tâche ci-dessus.' : 'Aucune tâche ici.',
                action: _filter == 'all' ? null : TextButton(onPressed: () => setState(() => _filter = 'all'), child: const Text('Tout afficher')),
              )
            : CardList(children: [for (final t in pick(today)) TaskTile(t, swipe: true)]),
      ),
      if (pick(next).isNotEmpty) Section('Ensuite', child: CardList(children: [for (final t in pick(next)) TaskTile(t, swipe: true)])),
      if (_filter == 'all' && doneToday.isNotEmpty)
        Section('Terminées aujourd’hui', child: CardList(children: [for (final t in doneToday) TaskTile(t, swipe: true)])),
      Center(
        child: Text('Glisser vers la droite : terminer · vers la gauche : reporter à demain',
            textAlign: TextAlign.center, style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant)),
      ),
    ];

    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 96),
      children: [
        Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 820),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: children),
          ),
        ),
      ],
    );
  }
}

/// Mes tâches : celles du jour (en retard, prévues aujourd'hui ou déjà commencées), les suivantes,
/// et celles terminées aujourd'hui. Ma journée et l'accueil comptent de la même façon.
({List<Task> today, List<Task> next, List<Task> doneToday}) myDay(AppState s, DateTime now) {
  final b = s.boot!;
  final mine = b.tasks.where((t) => t.assigneeId == s.me.id).toList();
  final doneToday = mine.where((t) {
    final d = t.doneAt == null ? null : DateTime.tryParse(t.doneAt!)?.toLocal();
    return t.isDone && d != null && d.year == now.year && d.month == now.month && d.day == now.day;
  }).toList();
  final open = mine.where((t) => !t.isDone).toList();
  final today = open.where((t) => (t.due != null && dayDiff(t.due!, b.today) <= 0) || t.status != 'todo').toList();
  return (today: today, next: open.where((t) => !today.contains(t)).toList(), doneToday: doneToday);
}

String _capitalize(String s) => s.isEmpty ? s : '${s[0].toUpperCase()}${s.substring(1)}';

/// Anneau de charge : temps restant estimé sur une journée de 8 h.
class LoadRing extends StatelessWidget {
  const LoadRing({super.key, required this.minutes});
  final int minutes;
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final over = minutes > 480;
    final label = dur(minutes).isEmpty ? '0 h' : dur(minutes);
    return Tooltip(
      message: over
          ? 'Charge du jour : $label, soit ${dur(minutes - 480)} de plus qu’une journée de 8 h. Reportez une tâche ou demandez de l’aide.'
          : 'Charge du jour : $label restant sur 8 h',
      child: SizedBox(
        width: 72,
        height: 72,
        child: Stack(alignment: Alignment.center, children: [
          SizedBox.expand(
            child: CircularProgressIndicator(
              value: (minutes / 480).clamp(0, 1).toDouble(),
              strokeWidth: 7,
              strokeCap: StrokeCap.round,
              backgroundColor: cs.surfaceContainerHighest,
              color: over ? cs.hot : cs.primary,
            ),
          ),
          Column(mainAxisSize: MainAxisSize.min, children: [
            Text(label, style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13, color: over ? cs.hot : null)),
            Text('sur 8 h', style: TextStyle(fontSize: 10, color: cs.onSurfaceVariant)),
          ]),
        ]),
      ),
    );
  }
}

class _AskCard extends StatelessWidget {
  const _AskCard(this.h);
  final HelpRequest h;
  @override
  Widget build(BuildContext context) {
    final s = Store.of(context);
    final cs = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Card(
        color: cs.hotBg,
        child: InkWell(
          borderRadius: BorderRadius.circular(10),
          onTap: () => openTask(context, h.taskId),
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                Icon(Icons.support_agent, size: 18, color: cs.hot),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                      h.status == 'accepted' ? 'Vous aidez ${s.user(h.fromId).first}' : '${s.user(h.fromId).first} a besoin de vous',
                      style: TextStyle(color: cs.hot, fontWeight: FontWeight.w700)),
                ),
              ]),
              const SizedBox(height: 4),
              Text(s.task(h.taskId)?.title ?? 'une tâche', style: const TextStyle(fontWeight: FontWeight.w600)),
              const SizedBox(height: 4),
              Text('« ${h.message} »', style: const TextStyle(fontStyle: FontStyle.italic)),
              const SizedBox(height: 10),
              Wrap(spacing: 8, runSpacing: 8, children: helpButtons(context, h)),
            ]),
          ),
        ),
      ),
    );
  }
}

/// Champ d'ajout rapide : « Vérifier le switch demain 2h !haute #projet @prénom ».
class QuickAddField extends StatefulWidget {
  const QuickAddField({super.key});
  @override
  State<QuickAddField> createState() => _QuickAddFieldState();
}

class _QuickAddFieldState extends State<QuickAddField> {
  final _c = TextEditingController();
  final _focus = FocusNode();
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _focus.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _c.dispose();
    _focus.dispose();
    super.dispose();
  }

  QuickTask _parse() {
    final s = Store.read(context);
    return parseQuick(_c.text, today: DateTime.now(), projects: s.boot!.projects, users: s.boot!.users, canAssign: s.isAdmin);
  }

  Future<void> _submit() async {
    final q = _parse();
    if (q.title.trim().isEmpty) {
      toast(context, 'Écrivez d’abord le titre de la tâche.');
      return;
    }
    setState(() => _busy = true);
    final ok = await run(
      context,
      (a) => a.post('/api/tasks', {
        'title': q.title,
        if (q.priority != null) 'priority': q.priority,
        if (q.minutes != null) 'minutes': q.minutes,
        if (q.due != null) 'due': q.due,
        if (q.projectId != null) 'project_id': q.projectId,
        if (q.assigneeId != null) 'assignee_id': q.assigneeId,
      }),
      ok: 'Tâche ajoutée.',
    );
    if (!mounted) return;
    setState(() => _busy = false);
    if (ok) _c.clear();
    _focus.requestFocus();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final q = _parse();
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      TextField(
        controller: _c,
        focusNode: _focus,
        textInputAction: TextInputAction.done,
        onChanged: (_) => setState(() {}),
        onSubmitted: (_) => _submit(),
        decoration: InputDecoration(
          prefixIcon: const Icon(Icons.add),
          hintText: 'Ajouter : « Vérifier le switch demain 2h !haute »',
          suffixIcon: Row(mainAxisSize: MainAxisSize.min, children: [
            IconButton(
              tooltip: 'Formulaire complet',
              icon: const Icon(Icons.tune),
              onPressed: () => newTask(context),
            ),
            if (_c.text.trim().isNotEmpty)
              IconButton(
                tooltip: 'Ajouter la tâche',
                icon: _busy ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.arrow_upward),
                onPressed: _busy ? null : _submit,
              ),
          ]),
        ),
      ),
      if (q.chips.isNotEmpty || q.warnings.isNotEmpty) ...[
        const SizedBox(height: 8),
        Wrap(spacing: 6, runSpacing: 6, children: [
          for (final c in q.chips) Tag(c),
          for (final w in q.warnings) Text(w, style: TextStyle(fontSize: 12, color: cs.hot)),
        ]),
      ] else if (_focus.hasFocus)
        Padding(
          padding: const EdgeInsets.only(top: 6),
          child: Text('Astuces : demain, vendredi, 15/01 · 2h, 45min · !urgente, !haute, !basse · #projet · @prénom',
              style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant)),
        ),
    ]);
  }
}
