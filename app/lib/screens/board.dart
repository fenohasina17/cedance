import 'package:material_ui/material_ui.dart';

import '../format.dart';
import '../models.dart';
import '../quick_add.dart' show fold;
import '../store.dart';
import '../theme.dart';
import '../widgets.dart';
import 'shell.dart';

/// Tâches du tableau après la recherche et les filtres (membre, priorité, type).
List<Task> boardTasks(AppState s, String query) {
  final q = query.trim().toLowerCase();
  final who = s.filterWho, prio = s.filterPrio, type = s.filterType, label = fold(s.filterLabel);
  return s.boot!.tasks.where((t) {
    if (who.isNotEmpty && t.assigneeId != int.tryParse(who)) return false;
    if (prio.isNotEmpty && t.priority != int.tryParse(prio)) return false;
    if (type == 'q' && t.routineId == null) return false;
    if (type == 's' && (t.routineId != null || t.projectId != null)) return false;
    if (type.isNotEmpty && type != 'q' && type != 's' && t.projectId != int.tryParse(type)) return false;
    if (label.isNotEmpty && !t.labels.any((l) => fold(l) == label)) return false;
    return q.isEmpty || '${t.title} ${t.description} ${t.labels.join(' ')}'.toLowerCase().contains(q);
  }).toList();
}

/// Un filtre du tableau : sa clé (gardée par le store), son titre, sa valeur et ses choix ('' = pas de filtre).
typedef _Filter = ({String key, String label, String value, List<(String, String)> items});

List<_Filter> _filters(AppState s) {
  final users = [...s.activeUsers.where((u) => u.id == s.me.id), ...s.activeUsers.where((u) => u.id != s.me.id)];
  return [
    (key: 'who', label: 'Membre', value: s.filterWho, items: [('', 'Tous'), for (final u in users) ('${u.id}', u.id == s.me.id ? 'Moi' : u.name)]),
    (key: 'prio', label: 'Priorité', value: s.filterPrio, items: [('', 'Toutes'), for (final p in [4, 3, 2, 1]) ('$p', prioLabels[p]!)]),
    (key: 'type', label: 'Type', value: s.filterType, items: [
      ('', 'Tous'),
      ('q', 'Répétées'),
      ('s', 'Ponctuelles'),
      for (final p in s.boot!.projects.where((p) => !p.archived)) ('${p.id}', 'Projet : ${p.name}'),
    ]),
    // Étiquette : seulement quand l'équipe en utilise.
    if (s.boot!.labels.isNotEmpty)
      (key: 'label', label: 'Étiquette', value: s.filterLabel, items: [('', 'Toutes'), for (final l in s.boot!.labels) (l, '#$l')]),
  ];
}

/// Libellé du choix actif, ou null si le filtre est sur « tous » (ou sur un choix qui n'existe plus).
String? _active(_Filter f) {
  if (f.value.isEmpty) return null;
  for (final (v, l) in f.items) {
    if (v == f.value) return l;
  }
  return null;
}

void _resetFilters(AppState s) {
  for (final k in ['who', 'prio', 'type', 'label']) {
    s.setFilter(k, '');
  }
}

class BoardView extends StatefulWidget {
  const BoardView({super.key});
  @override
  State<BoardView> createState() => _BoardViewState();
}

class _BoardViewState extends State<BoardView> {
  final _search = TextEditingController();

  @override
  void initState() {
    super.initState();
    final p = Shell.takePendingFilter();
    if (p != null) {
      final s = Store.read(context);
      // Pendant la construction : on enregistre les filtres sans prévenir les autres écrans.
      s.setFilter('who', p.$1 ?? '', notify: false);
      s.setFilter('type', p.$2 ?? '', notify: false);
      s.setFilter('prio', '', notify: false);
      s.setFilter('label', '', notify: false);
    }
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Widget _searchField({required bool compact}) => TextField(
        controller: _search,
        textInputAction: TextInputAction.search,
        onTapOutside: (_) => FocusManager.instance.primaryFocus?.unfocus(),
        decoration: InputDecoration(
          prefixIcon: const Icon(Icons.search),
          hintText: compact ? 'Rechercher' : 'Rechercher une tâche',
          suffixIcon: _search.text.isEmpty
              ? null
              : IconButton(tooltip: 'Effacer la recherche', icon: const Icon(Icons.close), onPressed: () => setState(_search.clear)),
        ),
        onChanged: (_) => setState(() {}),
      );

  Widget _drop(AppState s, _Filter f) {
    final value = _active(f) == null ? '' : f.value;
    return DropdownButtonFormField<String>(
      key: ValueKey('${f.key}-$value'),
      initialValue: value,
      isExpanded: true,
      decoration: InputDecoration(labelText: f.label),
      items: [for (final (v, l) in f.items) DropdownMenuItem(value: v, child: Text(l, overflow: TextOverflow.ellipsis))],
      onChanged: (v) => s.setFilter(f.key, v ?? ''),
    );
  }

  void _openFilters() => showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        showDragHandle: true,
        useSafeArea: true,
        builder: (_) => _FilterSheet(query: _search.text),
      );

  @override
  Widget build(BuildContext context) {
    final s = Store.of(context);
    final cs = Theme.of(context).colorScheme;
    final filters = _filters(s);
    // Un filtre sur un membre désactivé ou un projet archivé ne se voit plus : on le retire.
    for (final f in filters) {
      if (f.value.isNotEmpty && _active(f) == null) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) s.setFilter(f.key, '');
        });
      }
    }
    final active = [for (final f in filters) if (_active(f) != null) f];
    final all = boardTasks(s, _search.text);
    final searching = active.isNotEmpty || _search.text.trim().isNotEmpty;
    final count = Text('${all.length} ${plural(all.length, 'tâche')} sur ${s.boot!.tasks.length}',
        style: TextStyle(fontSize: 13, color: cs.onSurfaceVariant));

    final bar = LayoutBuilder(builder: (context, c) {
      // Téléphone : la recherche et un bouton « Filtres » qui ouvre un panneau ; les filtres actifs en puces.
      if (c.maxWidth < 640) {
        final label = Text(active.isEmpty ? 'Filtres' : 'Filtres · ${active.length}');
        const size = WidgetStatePropertyAll(Size(0, 48));
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            Expanded(child: _searchField(compact: true)),
            const SizedBox(width: 8),
            active.isEmpty
                ? OutlinedButton.icon(
                    style: const ButtonStyle(minimumSize: size), onPressed: _openFilters, icon: const Icon(Icons.tune), label: label)
                : FilledButton.tonalIcon(
                    style: const ButtonStyle(minimumSize: size), onPressed: _openFilters, icon: const Icon(Icons.tune), label: label),
          ]),
          if (searching)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(children: [
                  count,
                  for (final f in active)
                    Padding(
                      padding: const EdgeInsets.only(left: 8),
                      child: InputChip(
                        label: Text(_active(f)!),
                        deleteButtonTooltipMessage: 'Retirer le filtre ${f.label.toLowerCase()}',
                        onDeleted: () => s.setFilter(f.key, ''),
                      ),
                    ),
                ]),
              ),
            ),
        ]);
      }
      // Tablette et ordinateur : tout sur une ligne. Sur tablette en portrait, la recherche a la largeur d'un filtre.
      final narrow = c.maxWidth < 900;
      return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1040),
          child: Row(children: [
            Expanded(flex: narrow ? 2 : 3, child: _searchField(compact: narrow)),
            for (final f in filters) ...[const SizedBox(width: 10), Expanded(flex: 2, child: _drop(s, f))],
            if (active.isNotEmpty) ...[
              const SizedBox(width: 4),
              !narrow
                  ? TextButton.icon(
                      onPressed: () => _resetFilters(s), icon: const Icon(Icons.filter_alt_off_outlined), label: const Text('Effacer'))
                  : IconButton(
                      tooltip: 'Effacer les filtres', onPressed: () => _resetFilters(s), icon: const Icon(Icons.filter_alt_off_outlined)),
            ],
          ]),
        ),
        if (searching) Padding(padding: const EdgeInsets.only(top: 8, left: 2), child: count),
      ]);
    });

    final over = s.overLimit;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Padding(padding: const EdgeInsets.fromLTRB(16, 16, 16, 12), child: bar),
      if (over.isNotEmpty) Padding(padding: const EdgeInsets.fromLTRB(16, 0, 16, 12), child: _WipAlert(over, s.boot!.wip)),
      Expanded(
        child: all.isEmpty && searching
            ? Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                child: EmptyBox(
                  'Aucune tâche ne correspond à cette recherche.',
                  action: TextButton(
                    onPressed: () {
                      _resetFilters(s);
                      setState(_search.clear);
                    },
                    child: const Text('Tout afficher'),
                  ),
                ),
              )
            : LayoutBuilder(builder: (context, c) {
                final colW = c.maxWidth >= 1200 ? (c.maxWidth - 32 - 36) / 4 : 290.0;
                return ListView(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                  children: [
                    for (final st in statusLabels.keys)
                      Padding(
                        padding: const EdgeInsets.only(right: 12),
                        child: SizedBox(width: colW, child: _Column(status: st, tasks: all.where((t) => t.status == st).toList())),
                      ),
                  ],
                );
              }),
      ),
    ]);
  }
}

/// Alerte : des membres ont plus de tâches « En cours » que la limite. Toucher un nom filtre le tableau sur lui.
class _WipAlert extends StatelessWidget {
  const _WipAlert(this.over, this.limit);
  final List<(User, int)> over;
  final int limit;

  @override
  Widget build(BuildContext context) {
    final s = Store.of(context);
    final cs = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
      decoration: BoxDecoration(color: cs.hotBg, border: Border.all(color: cs.hot.withValues(alpha: .35)), borderRadius: BorderRadius.circular(12)),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Padding(padding: const EdgeInsets.only(top: 2), child: Icon(Icons.speed, color: cs.hot)),
        const SizedBox(width: 12),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('Trop de tâches en cours', style: TextStyle(fontWeight: FontWeight.w700, color: cs.onSurface)),
            const SizedBox(height: 2),
            Text(
                MediaQuery.sizeOf(context).width < 640
                    ? 'Limite : $limit par personne. Finir avant de commencer.'
                    : 'Limite : $limit par personne. Finir avant de commencer : terminez une tâche, ou remettez « À faire » ce qui attend.',
                style: TextStyle(fontSize: 13, color: cs.onSurfaceVariant)),
            const SizedBox(height: 8),
            Wrap(spacing: 8, runSpacing: 6, children: [
              for (final (u, n) in over)
                ActionChip(
                  avatar: Avatar(u, size: 22),
                  label: Text('${u.id == s.me.id ? 'Vous' : u.first} · $n en cours'),
                  tooltip: u.id == s.me.id ? 'Voir mes tâches' : 'Voir les tâches de ${u.first}',
                  onPressed: () => s.setFilter('who', '${u.id}'),
                ),
            ]),
          ]),
        ),
      ]),
    );
  }
}

/// Panneau des filtres sur téléphone : les choix en puces, appliqués tout de suite.
class _FilterSheet extends StatelessWidget {
  const _FilterSheet({required this.query});
  final String query;

  @override
  Widget build(BuildContext context) {
    final s = Store.of(context);
    final cs = Theme.of(context).colorScheme;
    final filters = _filters(s);
    final n = boardTasks(s, query).length;
    final any = filters.any((f) => _active(f) != null);
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Expanded(child: Text('Filtres', style: Theme.of(context).textTheme.titleLarge)),
          TextButton(onPressed: any ? () => _resetFilters(s) : null, child: const Text('Réinitialiser')),
        ]),
        Flexible(
          child: SingleChildScrollView(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              for (final f in filters) ...[
                const SizedBox(height: 12),
                Text(f.label, style: TextStyle(fontWeight: FontWeight.w600, color: cs.onSurfaceVariant)),
                const SizedBox(height: 8),
                Wrap(spacing: 8, runSpacing: 8, children: [
                  for (final (v, l) in f.items)
                    ChoiceChip(
                      label: Text(l),
                      selected: v.isEmpty ? _active(f) == null : f.value == v,
                      onSelected: (_) => s.setFilter(f.key, v),
                    ),
                ]),
              ],
            ]),
          ),
        ),
        const SizedBox(height: 20),
        FilledButton(
          onPressed: () => Navigator.pop(context),
          child: Text(n == 0 ? 'Aucune tâche ne correspond' : 'Voir $n ${plural(n, 'tâche')}'),
        ),
      ]),
    );
  }
}

class _Column extends StatelessWidget {
  const _Column({required this.status, required this.tasks});
  final String status;
  final List<Task> tasks;

  @override
  Widget build(BuildContext context) {
    final s = Store.of(context);
    final cs = Theme.of(context).colorScheme;
    if (status == 'done') tasks.sort((a, b) => (b.doneAt ?? '').compareTo(a.doneAt ?? ''));
    return DragTarget<Task>(
      onWillAcceptWithDetails: (d) => d.data.status != status,
      onAcceptWithDetails: (d) => run(context, (a) => a.patch('/api/tasks/${d.data.id}', {'status': status}),
          ok: '« ${d.data.title} » : ${statusLabels[status]!.toLowerCase()}.'),
      builder: (context, cand, _) => Container(
        decoration: BoxDecoration(
          color: cand.isNotEmpty ? cs.primaryContainer.withValues(alpha: .5) : cs.surfaceContainerLow,
          borderRadius: BorderRadius.circular(12),
        ),
        padding: const EdgeInsets.all(10),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 2, 4, 10),
            child: Row(children: [
              // Pastille de couleur du statut : on reconnaît la colonne d'un coup d'œil.
              Container(
                width: 10,
                height: 10,
                margin: const EdgeInsets.only(right: 8),
                decoration: BoxDecoration(
                  color: switch (status) { 'doing' => cs.primary, 'blocked' => cs.hot, 'done' => cs.ok, _ => cs.onSurfaceVariant },
                  borderRadius: BorderRadius.circular(3),
                ),
              ),
              Text(statusLabels[status]!, style: const TextStyle(fontWeight: FontWeight.w700)),
              const SizedBox(width: 8),
              Text('${tasks.length}', style: TextStyle(color: cs.onSurfaceVariant)),
            ]),
          ),
          Expanded(
            child: ListView(children: [
              for (final t in tasks)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: s.canWork(t)
                      ? LongPressDraggable<Task>(
                          data: t,
                          feedback: SizedBox(width: 260, child: Material(shape: RoundedRectangleBorder(borderRadius: Flat.r, side: BorderSide(color: cs.primary, width: 2)), clipBehavior: Clip.antiAlias, child: _Card(t))),
                          childWhenDragging: Opacity(opacity: .4, child: _Card(t)),
                          child: _Card(t),
                        )
                      : _Card(t),
                ),
              if (status == 'done') Text('30 derniers jours', style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant)),
            ]),
          ),
        ]),
      ),
    );
  }
}

class _Card extends StatelessWidget {
  const _Card(this.t);
  final Task t;
  @override
  Widget build(BuildContext context) {
    final s = Store.of(context);
    final cs = Theme.of(context).colorScheme;
    return Card(
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => openTask(context, t.id),
        child: IntrinsicHeight(
          child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Container(width: 4, color: prioColor(t.priority)),
          Expanded(child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(t.title, style: const TextStyle(fontWeight: FontWeight.w600)),
            if (t.progress > 0 && !t.isDone) ...[
              const SizedBox(height: 8),
              Row(children: [
                Expanded(child: Progress(t.progress, width: double.infinity)),
                const SizedBox(width: 8),
                Text('${t.progress} %', style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant)),
              ]),
            ],
            const SizedBox(height: 8),
            Row(children: [
              Expanded(
                child: Wrap(spacing: 8, runSpacing: 4, crossAxisAlignment: WrapCrossAlignment.center, children: taskInfo(context, t, counts: true)),
              ),
              if (s.me.timerTaskId == t.id) Padding(padding: const EdgeInsets.only(right: 6), child: Icon(Icons.timer_outlined, size: 18, color: cs.primary)),
              Avatar(s.user(t.assigneeId), size: 26),
            ]),
          ]),
          )),
          ]),
        ),
      ),
    );
  }
}
