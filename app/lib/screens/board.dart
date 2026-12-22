import 'package:material_ui/material_ui.dart';

import '../format.dart';
import '../models.dart';
import '../theme.dart';
import '../widgets.dart';
import 'shell.dart';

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
      s.setFilter('who', p.$1 ?? '');
      s.setFilter('type', p.$2 ?? '');
      s.setFilter('prio', '');
    }
  }

  List<Task> _filtered() {
    final s = Store.of(context);
    final q = _search.text.toLowerCase();
    final who = s.filterWho, prio = s.filterPrio, type = s.filterType;
    return s.boot!.tasks.where((t) {
      if (who.isNotEmpty && t.assigneeId != int.tryParse(who)) return false;
      if (prio.isNotEmpty && t.priority != int.tryParse(prio)) return false;
      if (type == 'q' && t.routineId == null) return false;
      if (type == 's' && (t.routineId != null || t.projectId != null)) return false;
      if (type.isNotEmpty && type != 'q' && type != 's' && t.projectId != int.tryParse(type)) return false;
      return q.isEmpty || '${t.title} ${t.description}'.toLowerCase().contains(q);
    }).toList();
  }

  Widget _drop(String label, String value, List<(String, String)> items, void Function(String) on) {
    final ok = items.any((e) => e.$1 == value);
    return SizedBox(
      width: 200,
      child: DropdownButtonFormField<String>(
        key: ValueKey('$label-${ok ? value : ''}'),
        initialValue: ok ? value : '',
        isExpanded: true,
        decoration: InputDecoration(labelText: label),
        items: [for (final (v, l) in items) DropdownMenuItem(value: v, child: Text(l, overflow: TextOverflow.ellipsis))],
        onChanged: (v) => on(v ?? ''),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final s = Store.of(context);
    final all = _filtered();
    final filters = Wrap(spacing: 10, runSpacing: 10, children: [
      SizedBox(
        width: 240,
        child: TextField(
          controller: _search,
          decoration: const InputDecoration(prefixIcon: Icon(Icons.search), hintText: 'Rechercher une tâche'),
          onChanged: (_) => setState(() {}),
        ),
      ),
      _drop('Membre', s.filterWho, [('', 'Tous les membres'), for (final u in s.activeUsers) ('${u.id}', u.name)],
          (v) => s.setFilter('who', v)),
      _drop('Priorité', s.filterPrio, [('', 'Toutes les priorités'), for (final p in [4, 3, 2, 1]) ('$p', prioLabels[p]!)],
          (v) => s.setFilter('prio', v)),
      _drop('Type', s.filterType, [
        ('', 'Tous les types'),
        ('q', 'Quotidiennes'),
        ('s', 'Ponctuelles'),
        for (final p in s.boot!.projects.where((p) => !p.archived)) ('${p.id}', 'Projet : ${p.name}'),
      ], (v) => s.setFilter('type', v)),
    ]);

    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Padding(padding: const EdgeInsets.fromLTRB(16, 16, 16, 12), child: filters),
      Expanded(
        child: LayoutBuilder(builder: (context, c) {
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
                          feedback: SizedBox(width: 260, child: Material(elevation: 6, borderRadius: BorderRadius.circular(10), child: _Card(t))),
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
